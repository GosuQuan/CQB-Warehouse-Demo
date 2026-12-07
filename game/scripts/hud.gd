extends CanvasLayer
## 界面：准星、弹药、生命、命中标记、受击方向、目标计数、提示

var player
var weapon
var enemies_alive := 0
var enemies_total := 0
var fps := 0.0
var show_fps := true
var _loading := false

var _canvas: Control
var _vignette: TextureRect
var _font: Font
var _lbl_ammo: Label
var _lbl_mode: Label
var _lbl_hp: Label
var _lbl_obj: Label
var _lbl_msg: Label
var _lbl_hint: Label
var _lbl_fps: Label
var _lbl_reload: Label
var _hit_t := 0.0
var _hit_kill := false
var _hits: Array = []      # {dir: Vector3, t: float}
var _hurt := 0.0
var _msg_t := 0.0
var _hint_t := 9.0
var _dead := false
var _won := false

func _ready() -> void:
	layer = 10
	process_mode = Node.PROCESS_MODE_ALWAYS
	var sf := SystemFont.new()
	sf.font_names = PackedStringArray(["Microsoft YaHei UI", "Microsoft YaHei", "SimHei", "Segoe UI"])
	_font = sf
	_canvas = Control.new()
	_canvas.set_anchors_preset(Control.PRESET_FULL_RECT)
	_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_canvas)
	_canvas.draw.connect(_on_draw)
	var grad := Gradient.new()
	grad.set_color(0, Color(0.8, 0.02, 0.02, 0.0))
	grad.set_color(1, Color(0.7, 0.0, 0.0, 1.0))
	grad.add_point(0.5, Color(0.8, 0.02, 0.02, 0.0))
	var gt := GradientTexture2D.new()
	gt.gradient = grad
	gt.fill = GradientTexture2D.FILL_RADIAL
	gt.fill_from = Vector2(0.5, 0.5)
	gt.fill_to = Vector2(1.0, 0.5)
	gt.width = 256
	gt.height = 256
	_vignette = TextureRect.new()
	_vignette.texture = gt
	_vignette.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_vignette.stretch_mode = TextureRect.STRETCH_SCALE
	_vignette.set_anchors_preset(Control.PRESET_FULL_RECT)
	_vignette.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_vignette.modulate.a = 0.0
	add_child(_vignette)
	_lbl_ammo = _label(34, Vector2(1, 1), Vector2(-40, -36), HORIZONTAL_ALIGNMENT_RIGHT)
	_lbl_mode = _label(16, Vector2(1, 1), Vector2(-40, -74), HORIZONTAL_ALIGNMENT_RIGHT)
	_lbl_hp = _label(30, Vector2(0, 1), Vector2(40, -36), HORIZONTAL_ALIGNMENT_LEFT)
	_lbl_obj = _label(20, Vector2(0.5, 0), Vector2(0, 22), HORIZONTAL_ALIGNMENT_CENTER)
	_lbl_msg = _label(44, Vector2(0.5, 0.5), Vector2(0, -60), HORIZONTAL_ALIGNMENT_CENTER)
	_lbl_hint = _label(17, Vector2(0.5, 1), Vector2(0, -150), HORIZONTAL_ALIGNMENT_CENTER)
	_lbl_fps = _label(14, Vector2(0, 0), Vector2(14, 10), HORIZONTAL_ALIGNMENT_LEFT)
	_lbl_reload = _label(18, Vector2(0.5, 0.5), Vector2(0, 92), HORIZONTAL_ALIGNMENT_CENTER)
	_lbl_msg.add_theme_color_override("font_color", Color(1, 0.95, 0.85))

## 加载界面：首帧要编译场景着色器，先挡住画面，编译完再进游戏
func set_loading(on: bool) -> void:
	_loading = on
	if not on:
		fps = Engine.get_frames_per_second()
	for l in [_lbl_ammo, _lbl_mode, _lbl_hp, _lbl_obj, _lbl_msg, _lbl_hint, _lbl_fps, _lbl_reload]:
		if l != null:
			l.visible = not on
func _label(size: int, anchor: Vector2, offset: Vector2, align: int) -> Label:
	var l := Label.new()
	l.add_theme_font_override("font", _font)
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.75))
	l.add_theme_constant_override("shadow_offset_x", 2)
	l.add_theme_constant_override("shadow_offset_y", 2)
	l.anchor_left = anchor.x
	l.anchor_right = anchor.x
	l.anchor_top = anchor.y
	l.anchor_bottom = anchor.y
	l.offset_left = offset.x
	l.offset_right = offset.x
	l.offset_top = offset.y
	l.offset_bottom = offset.y
	if anchor.x > 0.75:
		l.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	elif anchor.x > 0.25:
		l.grow_horizontal = Control.GROW_DIRECTION_BOTH
	if anchor.y > 0.75:
		l.grow_vertical = Control.GROW_DIRECTION_BEGIN
	elif anchor.y > 0.25:
		l.grow_vertical = Control.GROW_DIRECTION_BOTH
	l.horizontal_alignment = align
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(l)
	return l

func hit_marker(kill: bool) -> void:
	_hit_t = 0.22 if kill else 0.14
	_hit_kill = kill

func on_damaged(dir: Vector3, amount: float) -> void:
	_hits.append({"dir": dir, "t": 1.2})
	_hurt = clampf(_hurt + amount / 45.0, 0.25, 1.0)

func show_message(text: String, color: Color = Color(1, 0.95, 0.85)) -> void:
	_lbl_msg.text = text
	_lbl_msg.add_theme_color_override("font_color", color)
	_msg_t = 9999.0

func set_dead() -> void:
	_dead = true
	show_message("你已阵亡\n按 R 重新开始", Color(1.0, 0.35, 0.3))

func set_won() -> void:
	_won = true
	show_message("区域已肃清\n按 R 再来一次", Color(0.75, 1.0, 0.7))

func _process(dt: float) -> void:
	fps = lerpf(fps, Engine.get_frames_per_second(), 0.1)
	_hit_t = maxf(_hit_t - dt, 0.0)
	_hurt = maxf(_hurt - dt * 0.6, 0.0)
	_hint_t = maxf(_hint_t - dt, 0.0)
	for h in _hits:
		h["t"] -= dt
	_hits = _hits.filter(func(h): return h["t"] > 0.0)
	if player != null:
		var hp := int(ceil(player.health))
		_lbl_hp.text = "生命  %d" % hp
		var c := Color(0.9, 0.95, 0.9)
		if hp < 35:
			c = Color(1.0, 0.35, 0.3)
		elif hp < 65:
			c = Color(1.0, 0.85, 0.4)
		_lbl_hp.add_theme_color_override("font_color", c)
	if weapon != null:
		_lbl_ammo.text = "%d / %d" % [weapon.ammo, weapon.reserve]
		_lbl_mode.text = "全自动" if weapon.auto_mode else "单发"
		_lbl_reload.text = "换弹中..." if weapon.reloading else ""
		_lbl_ammo.add_theme_color_override("font_color", Color(1.0, 0.4, 0.35) if weapon.ammo <= 6 else Color(0.95, 0.95, 0.95))
	_lbl_obj.text = "清剿仓库内的武装人员    剩余 %d / %d" % [enemies_alive, enemies_total]
	if _loading:
		_lbl_fps.text = ""
		_lbl_hint.text = ""
	else:
		_lbl_fps.text = ("%d FPS" % int(fps)) if show_fps else ""
		_lbl_hint.text = "WASD 移动 · Shift 冲刺 · Ctrl 下蹲 · 空格 跳跃 · 左键 开火 · 右键 机瞄 · R 换弹 · B 切换射击模式 · F 检视武器 · Q/E 歪头 · V 摘装消音器 · Tab 设置 · Esc 释放鼠标" if _hint_t > 0.0 else ""
	_canvas.queue_redraw()

func _on_draw() -> void:
	var size := _canvas.size
	var center := size * 0.5
	if _loading:
		_draw_loading(size)
		return
	# 受伤红晕
	var hp_ratio := 1.0
	if player != null:
		hp_ratio = player.health / 100.0
	var red := clampf(_hurt + (0.35 * (1.0 - hp_ratio) if hp_ratio < 1.0 else 0.0), 0.0, 1.0)
	_vignette.modulate.a = clampf(red * 0.85, 0.0, 0.9)
	# 受击方向
	if player != null:
		for h in _hits:
			var d: Vector3 = h["dir"]
			var local: Vector3 = player.global_transform.basis.inverse() * d
			var ang := atan2(local.x, -local.z)
			var alpha := clampf(h["t"], 0.0, 1.0)
			var r := minf(size.x, size.y) * 0.22
			var a0 := ang - PI * 0.5 - 0.28
			var a1 := ang - PI * 0.5 + 0.28
			_canvas.draw_arc(center, r, a0, a1, 16, Color(1.0, 0.2, 0.15, alpha * 0.9), 6.0, true)
	# 准星
	if weapon != null and player != null and player.alive and not _won:
		var a: float = 1.0 - weapon.ads_t
		if a > 0.02:
			var gap: float = 6.0 + weapon.current_spread * 9.0
			var col := Color(1, 1, 1, 0.85 * a)
			var len := 9.0
			_canvas.draw_line(center + Vector2(-gap - len, 0), center + Vector2(-gap, 0), col, 2.0)
			_canvas.draw_line(center + Vector2(gap, 0), center + Vector2(gap + len, 0), col, 2.0)
			_canvas.draw_line(center + Vector2(0, -gap - len), center + Vector2(0, -gap), col, 2.0)
			_canvas.draw_line(center + Vector2(0, gap), center + Vector2(0, gap + len), col, 2.0)
			_canvas.draw_circle(center, 1.3, col)
	# 命中标记
	if _hit_t > 0.0:
		var k := _hit_t / 0.14
		var col2 := Color(1.0, 0.25, 0.2, minf(k, 1.0)) if _hit_kill else Color(1, 1, 1, minf(k, 1.0))
		var r0 := 7.0
		var r1 := 15.0 if _hit_kill else 12.0
		for d in [Vector2(1, 1), Vector2(-1, 1), Vector2(1, -1), Vector2(-1, -1)]:
			_canvas.draw_line(center + d * r0, center + d * r1, col2, 2.5, true)
	# 换弹进度
	if weapon != null and weapon.reloading:
		var p: float = weapon.reload_progress
		var bw := 160.0
		_canvas.draw_rect(Rect2(center.x - bw * 0.5, center.y + 124.0, bw, 4.0), Color(0, 0, 0, 0.5), true)
		_canvas.draw_rect(Rect2(center.x - bw * 0.5, center.y + 124.0, bw * p, 4.0), Color(1, 1, 1, 0.85), true)
	# 生命条
	if player != null:
		var bw2 := 220.0
		var bx := 40.0
		var by := size.y - 26.0
		_canvas.draw_rect(Rect2(bx, by, bw2, 6.0), Color(0, 0, 0, 0.5), true)
		_canvas.draw_rect(Rect2(bx, by, bw2 * clampf(player.health / 100.0, 0.0, 1.0), 6.0), Color(0.85, 0.9, 0.85, 0.9), true)

func _draw_loading(size: Vector2) -> void:
	var center := size * 0.5
	_canvas.draw_rect(Rect2(Vector2.ZERO, size), Color(0.02, 0.03, 0.04, 0.94))
	_canvas.draw_string(_font, Vector2(center.x - 220, center.y - 6), "正在预热渲染管线…", HORIZONTAL_ALIGNMENT_CENTER, 440, 28, Color(0.95, 0.96, 0.97))
	_canvas.draw_string(_font, Vector2(center.x - 220, center.y + 26), "首次启动要编译场景着色器，大约 1~2 秒", HORIZONTAL_ALIGNMENT_CENTER, 440, 16, Color(0.62, 0.70, 0.75))
	var bw := 320.0
	_canvas.draw_rect(Rect2(center.x - bw * 0.5, center.y + 52, bw, 4.0), Color(1, 1, 1, 0.15), true)
	_canvas.draw_rect(Rect2(center.x - bw * 0.5, center.y + 52, bw * clampf(fps / 144.0, 0.05, 1.0), 4.0), Color(0.85, 0.9, 0.95, 0.9), true)