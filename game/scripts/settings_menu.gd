extends CanvasLayer
## 设置面板：Tab 开合，↑↓ 选行，←→ 调值，Esc 关闭。打开时暂停游戏。

var settings
var sel := 0
var open := false
var _canvas: Control
var _font: Font

func _ready() -> void:
	layer = 20
	process_mode = Node.PROCESS_MODE_ALWAYS
	var sf := SystemFont.new()
	sf.font_names = PackedStringArray(["Microsoft YaHei UI", "Microsoft YaHei", "SimHei", "Segoe UI"])
	_font = sf
	_canvas = Control.new()
	_canvas.set_anchors_preset(Control.PRESET_FULL_RECT)
	_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_canvas.visible = false
	add_child(_canvas)
	_canvas.draw.connect(_on_draw)

func toggle() -> void:
	open = not open
	_canvas.visible = open
	get_tree().paused = open
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if open else Input.MOUSE_MODE_CAPTURED

func _unhandled_input(event: InputEvent) -> void:
	# 面板的 process_mode 是 ALWAYS：暂停时依然收得到按键，Esc/Tab 都能关掉自己
	if event.is_action_pressed("toggle_menu"):
		toggle()
		get_viewport().set_input_as_handled()
		return
	if not open:
		return
	if event.is_action_pressed("ui_release"):
		toggle()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_down"):
		sel = (sel + 1) % settings.ROWS.size()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_up"):
		sel = (sel - 1 + settings.ROWS.size()) % settings.ROWS.size()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_right"):
		settings.cycle(settings.ROWS[sel], 1)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_left"):
		settings.cycle(settings.ROWS[sel], -1)
		get_viewport().set_input_as_handled()

func _process(_dt: float) -> void:
	if open:
		_canvas.queue_redraw()

func _on_draw() -> void:
	var size := _canvas.size
	_canvas.draw_rect(Rect2(Vector2.ZERO, size), Color(0.02, 0.03, 0.04, 0.55))
	var w := 500.0
	var h := 640.0
	var x := size.x * 0.5 - w * 0.5
	var y := size.y * 0.5 - h * 0.5
	_canvas.draw_rect(Rect2(x, y, w, h), Color(0.05, 0.06, 0.07, 0.96))
	_canvas.draw_rect(Rect2(x, y, w, h), Color(0.5, 0.56, 0.58, 0.9), false, 2.0)
	_canvas.draw_string(_font, Vector2(x + 26, y + 46), "设置", HORIZONTAL_ALIGNMENT_LEFT, -1, 26, Color(0.96, 0.96, 0.96))
	_canvas.draw_string(_font, Vector2(x + 26, y + 74), "Tab 或 Esc 关闭 · ↑↓ 选择 · ←→ 调整", HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Color(0.68, 0.74, 0.78))
	var ry := y + 112.0
	for i in range(settings.ROWS.size()):
		var r: Dictionary = settings.ROWS[i]
		var on_row: bool = i == sel
		var col := Color(1.0, 0.84, 0.35) if on_row else Color(0.84, 0.86, 0.88)
		if on_row:
			_canvas.draw_rect(Rect2(x + 14, ry - 21, w - 28, 29), Color(1.0, 0.8, 0.3, 0.13))
		_canvas.draw_string(_font, Vector2(x + 26, ry), str(r["name"]), HORIZONTAL_ALIGNMENT_LEFT, -1, 18, col)
		_canvas.draw_string(_font, Vector2(x + w - 190, ry), settings.row_text(r), HORIZONTAL_ALIGNMENT_LEFT, -1, 18, col)
		ry += 30
	_canvas.draw_string(_font, Vector2(x + 26, y + h - 52), "当前帧率 %d FPS" % Engine.get_frames_per_second(), HORIZONTAL_ALIGNMENT_LEFT, -1, 17, Color(0.6, 0.95, 0.72))
	_canvas.draw_string(_font, Vector2(x + 26, y + h - 26), "3D 渲染分辨率 %d%%（调低可明显提升帧率）" % int(settings.data["render_scale"]), HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(0.62, 0.68, 0.71))
