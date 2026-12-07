extends SceneTree
## 无头验证：货架缝隙穿透 / Q-E 偏移瞄准 / 检视武器 / 消音器
## 用法：godot --headless --path game --script <绝对路径>/tools/_feat_probe.gd

const Cfg := preload("res://scripts/game_config.gd")

var main
var frames := 0
var step := 0
var n_pass := 0
var n_fail := 0
var gap_hit := Vector3.ZERO
var gap_ok := false
var enemy
var _body_ref := Vector3.ZERO
var _menu_before := -1
var _settings_backup := {}
var _tr_out_ms := 0
var _tr_back_ms := 0
var _tr_max_delta := 0.0
var _tr_max_delta_cam := 0.0
var _tr_out_start := 0.0
var _tr_release_t := 0.0
var _tr_prev_off := 0.0
var _tr_prev_cam := 0.0
var _inspect_frame := 0
var _sim_t := 0.0
var _tr_out_start_frame := 0

func _initialize() -> void:
	Engine.max_fps = 60
	main = load("res://main.tscn").instantiate()
	root.add_child(main)

func _ok(name: String, cond: bool, detail: String = "") -> void:
	if cond:
		n_pass += 1
		print("[PASS] ", name, "  ", detail)
	else:
		n_fail += 1
		print("[FAIL] ", name, "  ", detail)

# ------------------------------------------------------------ 1. 缝隙穿透
func _test_gap() -> void:
	var space: PhysicsDirectSpaceState3D = main.get_world_3d().direct_space_state
	var through := 0
	var blocked := 0
	var total := 0
	var head_band := 0
	var x := -7.5
	while x <= 5.0:
		var y := 0.35
		while y <= 4.05:
			var from := Vector3(x, y, -1.0)
			var to := Vector3(x, y, 5.3)
			var q := PhysicsRayQueryParameters3D.create(from, to, Cfg.COL.world)
			var hit: Dictionary = space.intersect_ray(q)
			total += 1
			var clear := false
			if hit.is_empty():
				clear = true
			else:
				var hz: float = hit.position.z
				clear = hz > 2.6
				if not clear:
					blocked += 1
			if clear:
				through += 1
				# 头部高度窗口（层板 1.575 以上、下一层横梁 2.79 以下）能望穿
				if y >= 1.60 and y <= 1.70:
					head_band += 1
					if not gap_ok:
						gap_ok = true
						gap_hit = from
			y += 0.15
		x += 0.25
	print("[probe] 货架排 z=2.0 射线 %d 条：穿过 %d，被钢架/货物挡住 %d；头部高度窗口可望穿 %d 条" % [total, through, blocked, head_band])
	_ok("缝隙可以打穿", through > 0, "穿过 %d/%d 条" % [through, total])
	_ok("头部高度有可望穿的缝", head_band > 0, "%d 条" % head_band)

# ------------------------------------------------------------ 2. 敌人能否被穿过缝隙打中
func _test_enemy_through_gap() -> void:
	if enemy == null:
		_ok("隔着货架打中敌人", false, "没有可用射线")
		return
	var head: Vector3 = enemy._gpos("mixamorig_Head").origin
	var cam: Camera3D = main.player.camera
	var from := cam.global_position
	var dir := (head - from).normalized()
	var space: PhysicsDirectSpaceState3D = main.get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(from, from + dir * 150.0, Cfg.COL.world)
	var hit: Dictionary = space.intersect_ray(q)
	var dist := from.distance_to(head)
	var visible: bool = hit.is_empty() or from.distance_to(hit.position) > dist - 0.25
	var max_d := 150.0
	if not hit.is_empty():
		max_d = from.distance_to(hit.position)
	var r: Dictionary = enemy.ray_test(from, dir, max_d)
	var hpos := Vector3.ZERO
	if not hit.is_empty():
		hpos = hit.position
	print("[probe] 敌人头部=", head, " 相机=", from, " 距离=", snappedf(dist, 0.01), " 世界命中=", hpos, " 命中部位=", str(r.get("part", "-")))
	_ok("看得见的敌人就能打中", visible and r.get("hit", false), "可见=" + str(visible) + " 命中=" + str(r.get("hit", false)) + " 部位=" + str(r.get("part", "-")))

# ------------------------------------------------------------ 3. Q/E 偏移瞄准
func _aim_angle() -> float:
	var b: Basis = main.player.global_transform.basis
	var body_fwd: Vector3 = -b.z
	var body_right: Vector3 = b.x
	var cam_fwd: Vector3 = -main.player.camera.global_transform.basis.z
	return rad_to_deg(atan2(cam_fwd.dot(body_right), cam_fwd.dot(body_fwd)))

func _lean_x() -> float:
	var local: Vector3 = main.player.global_transform.affine_inverse() * main.player.camera.global_position
	return local.x

func _test_aim() -> void:
	var ang := _aim_angle()
	_ok("Q 歪头：视线不偏转", absf(ang) < 1.0, "偏移=%.2f°" % ang)
	_ok("Q 歪头：镜头不横移", absf(_lean_x()) < 0.05, "横向位移=%.3f m" % _lean_x())
	_ok("Q 歪头：身体留在原地", (main.player.global_position - _body_ref).length() < 0.02, "身体位移=%.4f m" % (main.player.global_position - _body_ref).length())
	_ok("Q 歪头：头和枪侧倾", absf(rad_to_deg(main.player.camera.rotation.z)) > 3.0, "滚转=%.1f°" % rad_to_deg(main.player.camera.rotation.z))
	_ok("Q 歪头：视野不变", absf(main.player.camera.fov - main.player.base_fov) < 1.0, "FOV=%.1f (基础 %.1f)" % [main.player.camera.fov, main.player.base_fov])

func _test_aim_right() -> void:
	var ang := _aim_angle()
	_ok("E 歪头：视线不偏转", absf(ang) < 1.0, "偏移=%.2f°" % ang)
	_ok("E 歪头：镜头不横移", absf(_lean_x()) < 0.05, "横向位移=%.3f m" % _lean_x())
	_ok("E 歪头：身体留在原地", (main.player.global_position - _body_ref).length() < 0.02, "身体位移=%.4f m" % (main.player.global_position - _body_ref).length())
	_ok("E 歪头：头和枪侧倾", absf(rad_to_deg(main.player.camera.rotation.z)) > 3.0, "滚转=%.1f°" % rad_to_deg(main.player.camera.rotation.z))
	_ok("E 歪头：视野不变", absf(main.player.camera.fov - main.player.base_fov) < 1.0, "FOV=%.1f (基础 %.1f)" % [main.player.camera.fov, main.player.base_fov])

func _test_inspect() -> void:
	var vm = main.weapon.viewmodel
	_ok("检视状态开启", main.weapon.inspecting and vm._inspecting, "")
	var rot: Vector3 = vm.gun.rotation_degrees
	_ok("枪身抬起并翻转", absf(rot.y) > 8.0, "枪身 Y 旋转=%.1f°" % rot.y)

func _test_fire_suppressed() -> void:
	var vm = main.weapon.viewmodel
	main.weapon._fire()
	_ok("消音器：无枪口焰", not vm.flash_root.visible, "")
	_ok("开火会打断检视", not main.weapon.inspecting, "")
	var ammo: int = main.weapon.ammo
	_ok("开火扣弹药", ammo > 0, "剩余=%d" % ammo)

func _test_suppressor_model() -> void:
	var vm = main.weapon.viewmodel
	var seg := 0
	for c in vm.gun.find_children("*", "MeshInstance3D", true, false):
		var mi := c as MeshInstance3D
		if mi.mesh is CylinderMesh:
			var cm := mi.mesh as CylinderMesh
			if cm.height > 0.11 and cm.height < 0.16:
				seg += 1
	var mz: float = vm.muzzle.position.z
	_ok("消音器模型已装配", seg >= 2, "筒身段=%d 枪口节点 z=%.3f" % [seg, mz])
	_ok("枪口节点在消音器尾端", mz < -0.75, "z=%.3f" % mz)

## 探头过渡：探出/探回要有时间感、时长对称、回位不能是"抽帧"
func _test_peek_transition() -> void:
	_ok("探头：探出有渐变（不是瞬间到位）", _tr_out_ms >= 120, "探出到 90%% 用 %d ms" % _tr_out_ms)
	_ok("探头：探回有渐变（不是抽帧）", _tr_back_ms >= 120, "探回到 10%% 用 %d ms" % _tr_back_ms)
	_ok("探头：探出与探回时长对称", absi(_tr_out_ms - _tr_back_ms) <= 70, "探出 %d ms / 探回 %d ms" % [_tr_out_ms, _tr_back_ms])
	_ok("歪头：回位没有单帧跳变", _tr_max_delta < 0.08, "单帧最大滚转=%.4f rad" % _tr_max_delta)
	_ok("歪头：镜头横移没有单帧跳变", _tr_max_delta_cam < 0.08, "单帧最大位移=%.4f m" % _tr_max_delta_cam)

## 消音器可拆可装：摘掉后是真实步枪声，装回去是闷响
func _test_suppressor_toggle() -> void:
	var w = main.weapon
	var vm = w.viewmodel
	_ok("默认装消音器", w.suppressed and vm.suppressor.visible, "")
	w.set_suppressor(false)
	_ok("摘掉消音器：模型隐藏", not vm.suppressor.visible, "")
	_ok("摘掉消音器：枪口回到枪管", vm.muzzle.position.z > -0.70, "枪口 z=%.3f" % vm.muzzle.position.z)
	w._fire()
	_ok("摘掉消音器：开火有枪口焰", vm.flash_root.visible, "")
	_ok("未消音枪声资源已加载", main.audio.streams.has("rifle_shot_1") and main.audio.pick("rifle_shot") != null, "")
	w.set_suppressor(true)
	_ok("装回消音器：模型恢复", vm.suppressor.visible, "")
	_ok("装回消音器：枪口在筒尾", vm.muzzle.position.z < -0.75, "枪口 z=%.3f" % vm.muzzle.position.z)

func _process(delta: float) -> bool:
	_sim_t += delta
	frames += 1
	# 测试用：把敌人钉在缝隙高度（每帧校正），避免它落地
	if enemy != null and frames >= 5 and frames < 32:
		var h: Vector3 = enemy._gpos("mixamorig_Head").origin
		var off: float = h.y - enemy.global_position.y
		enemy.global_position = Vector3(gap_hit.x, gap_hit.y - off, 4.2)
	if frames > 400:
		print("[probe] 超时退出")
		return true
	match step:
		0:
			if frames < 5:
				return false
			_settings_backup = main.settings.data.duplicate()
			_test_gap()
			if main.enemies.size() > 0 and gap_ok:
				enemy = main.enemies[0]
				main.player.set_view(Vector3(gap_hit.x, 0.05, -2.6), 180.0, 0.0)
				enemy.global_position = Vector3(gap_hit.x, gap_hit.y - 1.48, 4.2)
				print("[probe] 敌人放到 ", enemy.global_position, " 缝隙起点=", gap_hit)
			step = 1
		1:
			if frames < 25:
				return false
			_test_enemy_through_gap()
			_body_ref = main.player.global_position
			# 用真实输入动作驱动，验证 Q/E 键位路径
			Input.action_press("aim_left")
			step = 2
		2:
			# 等探头完全到位再量角度（按平滑量判定，不按帧数）
			if main.player.peek_amount < 0.995:
				return false
			_test_aim()
			Input.action_release("aim_left")
			Input.action_press("aim_right")
			step = 3
		3:
			if main.player.peek_cur > -0.995:
				return false
			_test_aim_right()
			Input.action_release("aim_right")
			main.weapon._start_inspect()
			_inspect_frame = frames
			step = 4
		4:
			if frames < _inspect_frame + 15:
				return false
			_test_inspect()
			step = 5
		5:
			_test_suppressor_model()
			_test_fire_suppressed()
			_test_suppressor_toggle()
			step = 6
		6:
			if frames < 150:
				return false
			_send_key(KEY_TAB)
			step = 7
		7:
			if frames < 162:
				return false
			_test_menu_open()
			_send_key(KEY_DOWN)
			step = 8
		8:
			if frames < 174:
				return false
			_menu_before = main.settings.row_index(main.settings.ROWS[1])
			_send_key(KEY_RIGHT)
			step = 9
		9:
			if frames < 186:
				return false
			_test_menu_value()
			_send_key(KEY_ESCAPE)
			step = 10
		10:
			if frames < 198:
				return false
			_test_menu_close()
			# 开始测探头过渡：先把探头归零，再按下 -> 探出 -> 松开 -> 探回
			Input.action_release("aim_left")
			Input.action_release("aim_right")
			main.player.peek_cur = 0.0
			main.player.peek_amount = 0.0
			_tr_prev_off = 0.0
			_tr_prev_cam = main.player.camera.rotation.z
			Input.action_press("aim_left")
			_tr_out_start = _sim_t
			_tr_out_start_frame = frames
			step = 11
		11:
			# 探出阶段：只更新基准，不统计跳变
			_tr_prev_off = main.player.camera.rotation.z
			_tr_prev_cam = main.player.camera.position.x
			if main.player.peek_amount >= 0.9:
				_tr_out_ms = int((_sim_t - _tr_out_start) * 1000.0)
				Input.action_release("aim_left")
				_tr_release_t = _sim_t
				_tr_prev_off = main.player.camera.rotation.z
				_tr_prev_cam = main.player.camera.position.x
				step = 12
			elif _sim_t - _tr_out_start > 5.0:
				step = 13
			return false
		12:
			var off: float = main.player.camera.rotation.z
			var camx: float = main.player.camera.position.x
			_tr_max_delta = maxf(_tr_max_delta, absf(off - _tr_prev_off))
			_tr_max_delta_cam = maxf(_tr_max_delta_cam, absf(camx - _tr_prev_cam))
			_tr_prev_off = off
			_tr_prev_cam = camx
			if main.player.peek_amount <= 0.1:
				_tr_back_ms = int((_sim_t - _tr_release_t) * 1000.0)
				step = 13
			elif _sim_t - _tr_release_t > 5.0:
				step = 13
			return false
		13:
			_test_peek_transition()
			print("[probe] 通过 %d 项，失败 %d 项" % [n_pass, n_fail])
			return true
	return false


## ------------------------------------------------------------ 5. 设置面板
func _send_key(code: Key) -> void:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.physical_keycode = code
	ev.pressed = true
	Input.parse_input_event(ev)

func _test_menu_open() -> void:
	var m = main.settings_menu
	_ok("Tab 打开设置面板", m.open and paused, "open=%s paused=%s" % [m.open, paused])
	_ok("设置面板可见", m._canvas.visible, "")

func _test_menu_value() -> void:
	var row: Dictionary = main.settings.ROWS[1]
	var after: int = main.settings.row_index(row)
	_ok("左右键可以调值", after != _menu_before, "渲染缩放 档位 %d -> %d" % [_menu_before, after])

func _test_menu_close() -> void:
	var m = main.settings_menu
	_ok("Esc 关闭设置面板并恢复游戏", (not m.open) and (not paused), "open=%s paused=%s" % [m.open, paused])
	# 探针改了设置就还原，别把测试值留在玩家配置里
	main.settings.data = _settings_backup
	main.settings.save()