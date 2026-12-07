extends Node3D
## 入口：组装世界、玩家、武器、敌人、HUD
## 运行参数（写在 -- 之后）：--tour 场景巡览截图 | --autotest 自动试玩 | --enemyshot 敌人姿态调试
## --soak 清剿后浸泡 | --iksoak 敌人长时间存活的 IK 压力测试

const Cfg := preload("res://scripts/game_config.gd")
const Materials := preload("res://scripts/materials.gd")
const NavGrid := preload("res://scripts/nav_grid.gd")
const WorldBuilder := preload("res://scripts/world_builder.gd")
const PlayerScript := preload("res://scripts/player.gd")
const AudioBank := preload("res://scripts/audio_bank.gd")
const HudScript := preload("res://scripts/hud.gd")
const FxScript := preload("res://scripts/fx.gd")
const WeaponScript := preload("res://scripts/weapon.gd")
const EnemyScript := preload("res://scripts/enemy.gd")
const AutotestScript := preload("res://scripts/autotest.gd")
const WatchdogScript := preload("res://scripts/watchdog.gd")
const SettingsScript := preload("res://scripts/settings.gd")
const SettingsMenuScript := preload("res://scripts/settings_menu.gd")

var mats
var nav
var world
var player
var audio
var hud
var weapon
var fx
var enemies: Array = []
var enemies_alive := 0
var mode := "play"
var shot_dir := ""
var time := 0.0
var tour_i := 0
var tour_wait := 0.0
var dbg_t := 0.0
var dbg_step := 0
var dbg_enemy
var ended := false
var settings
var settings_menu
var world_env: Environment
var sun_light: DirectionalLight3D
var reflection_probe: ReflectionProbe
var diag_mode := false
var warmup_t := 0.0
var warmup_done := false

const BENCH_CASES := [
	{"name": "低", "preset": 0},
	{"name": "中", "preset": 1},
	{"name": "高", "preset": 2},
	{"name": "中+雾", "preset": 1, "set": {"fog": true}},
	{"name": "中90%", "preset": 1, "set": {"render_scale": 90}},
	{"name": "中100%", "preset": 1, "set": {"render_scale": 100}},
	{"name": "中90%+雾", "preset": 1, "set": {"render_scale": 90, "fog": true}},
	{"name": "中90%+SSAO", "preset": 1, "set": {"render_scale": 90, "ssao": true}},
]
var bench_i := 0
var bench_state := 0
var bench_t := 0.0
var bench_frames: Array = []
var probe_frames: Array = []
var probe_t := 0.0
var probe_sec := 0.0
var probe_sec_frames := 0
var probe_buckets: Array = []
var fx_frames: Array = []

const TOUR := [
	["spawn", Vector3(-21.0, 0.05, 11.0), -50.0, -2.0],
	["south_aisle", Vector3(-4.0, 0.05, 12.5), -20.0, -2.0],
	["rack_aisle", Vector3(-9.5, 0.05, -4.0), -90.0, 0.0],
	["rack_cross", Vector3(-10.5, 0.05, 4.2), -75.0, -3.0],
	["east_dock", Vector3(8.0, 0.05, 4.0), -95.0, 0.0],
	["office_door", Vector3(15.0, 0.05, -5.5), 0.0, 0.0],
	["office_in", Vector3(19.5, 0.05, -10.2), 100.0, -5.0],
	["skylight", Vector3(-12.0, 0.05, 3.5), 0.0, 48.0],
	["overview", Vector3(-20.0, 0.05, 13.5), -55.0, -6.0],
]

func _ready() -> void:
	_setup_input()
	var args := OS.get_cmdline_user_args()
	if args.has("--tour"):
		mode = "tour"
	elif args.has("--autotest"):
		mode = "autotest"
	elif args.has("--enemyshot"):
		mode = "enemyshot"
	elif args.has("--soak"):
		mode = "soak"
	elif args.has("--iksoak"):
		mode = "iksoak"
	elif args.has("--inspectshot"):
		mode = "inspectshot"
	elif args.has("--bench"):
		mode = "bench"
	elif args.has("--fpsprobe"):
		mode = "fpsprobe"
	elif args.has("--loadshot"):
		mode = "loadshot"
	elif args.has("--fxshot"):
		mode = "fxshot"
	shot_dir = OS.get_environment("SHOT_DIR")
	diag_mode = args.has("--diag")
	mats = Materials.new()
	nav = NavGrid.new()
	world = WorldBuilder.new()
	world.build(self, mats, nav)
	_check_nav()
	var wd := WatchdogScript.new()
	wd.name = "Watchdog"
	wd.diag = diag_mode
	add_child(wd)
	_setup_environment()
	audio = AudioBank.new()
	# 跑模拟/自动测试时一律静音：不该吵到正在干别的事的人
	if mode != "play" or OS.get_cmdline_user_args().has("--mute"):
		AudioServer.set_bus_mute(0, true)
	add_child(audio)
	player = PlayerScript.new()
	player.name = "Player"
	player.mats = mats
	player.audio = audio
	add_child(player)
	player.set_view(world.player_spawn, world.player_yaw_deg, 0.0)
	hud = HudScript.new()
	add_child(hud)
	hud.player = player
	player.damaged.connect(hud.on_damaged)
	player.died.connect(hud.set_dead)
	fx = FxScript.new()
	fx.name = "Fx"
	fx.mats = mats
	add_child(fx)
	weapon = WeaponScript.new()
	weapon.name = "Weapon"
	add_child(weapon)
	weapon.setup(player, mats, fx, audio, hud)
	hud.weapon = weapon
	settings = SettingsScript.new()
	settings.name = "Settings"
	add_child(settings)
	settings_menu = SettingsMenuScript.new()
	settings_menu.name = "SettingsMenu"
	settings_menu.settings = settings
	add_child(settings_menu)
	settings.bind(world_env, sun_light, reflection_probe, player, hud, fx)
	if mode == "play" or mode == "loadshot":
		# 首帧要编译整套场景着色器，先放加载界面，编译完再把控制权交给玩家
		if DisplayServer.get_name() != "headless":
			player.input_enabled = false
			weapon.input_enabled = false
			hud.set_loading(true)
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	else:
		player.input_enabled = false
		weapon.input_enabled = false
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if mode == "tour":
		_apply_tour()
	elif mode == "enemyshot":
		_setup_enemyshot()
	elif mode == "inspectshot":
		_setup_inspectshot()
	else:
		_spawn_enemies()
		if mode == "bench":
			_setup_bench()
		if mode == "fpsprobe":
			_setup_fpsprobe()
		if mode == "fxshot":
			_setup_fxshot()
		if mode == "iksoak":
			player.health = 1.0e9
		if mode == "autotest" or mode == "soak" or mode == "iksoak":
			var bot := AutotestScript.new()
			bot.name = "Autotest"
			add_child(bot)

## 连通性自检：每个敌人出生点都必须能走到玩家出生点，否则关卡无法清剿
func _check_nav() -> void:
	var bad := 0
	for sp in world.spawn_points:
		var p: PackedVector3Array = nav.find_path(world.player_spawn, sp["pos"])
		if p.size() < 2:
			bad += 1
			push_error("[nav] 出生点不可达: %s" % str(sp["pos"]))
	print("[nav] 连通性检查: ", world.spawn_points.size() - bad, "/", world.spawn_points.size(), " 个出生点可达")

func _spawn_enemies() -> void:
	for sp in world.spawn_points:
		var e := EnemyScript.new()
		e.name = "Enemy%d" % enemies.size()
		add_child(e)
		e.setup(mats, nav, world, fx, audio, player, sp)
		e.died.connect(_on_enemy_died)
		enemies.append(e)
	enemies_alive = enemies.size()
	hud.enemies_total = enemies.size()
	hud.enemies_alive = enemies_alive

func _on_enemy_died(_e) -> void:
	enemies_alive -= 1
	hud.enemies_alive = enemies_alive
	if has_node("Autotest"):
		get_node("Autotest").on_enemy_died()
	if enemies_alive <= 0 and not ended:
		ended = true
		hud.set_won()

func _setup_input() -> void:
	_add_action("move_forward", [KEY_W, KEY_UP])
	_add_action("move_back", [KEY_S, KEY_DOWN])
	_add_action("move_left", [KEY_A, KEY_LEFT])
	_add_action("move_right", [KEY_D, KEY_RIGHT])
	_add_action("jump", [KEY_SPACE])
	_add_action("sprint", [KEY_SHIFT])
	_add_action("crouch", [KEY_CTRL, KEY_C])
	_add_action("reload", [KEY_R])
	_add_action("fire_mode", [KEY_B])
	_add_action("toggle_suppressor", [KEY_V])
	_add_action("inspect", [KEY_F])
	_add_action("aim_left", [KEY_Q])
	_add_action("aim_right", [KEY_E])
	_add_action("fire", [], [MOUSE_BUTTON_LEFT])
	_add_action("ads", [], [MOUSE_BUTTON_RIGHT])
	_add_action("ui_release", [KEY_ESCAPE])
	_add_action("fullscreen", [KEY_F11])
	_add_action("toggle_menu", [KEY_TAB])

func _add_action(name: String, keys: Array, mouse: Array = []) -> void:
	if InputMap.has_action(name):
		return
	InputMap.add_action(name)
	for k in keys:
		var e := InputEventKey.new()
		e.physical_keycode = k
		InputMap.action_add_event(name, e)
	for b in mouse:
		var m := InputEventMouseButton.new()
		m.button_index = b
		InputMap.action_add_event(name, m)

func _setup_environment() -> void:
	var H: float = Cfg.WORLD.height
	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.78, 0.86, 0.96)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.52, 0.58, 0.68)
	env.ambient_light_energy = 0.24
	env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = 1.2
	env.tonemap_white = 6.0
	env.ssao_enabled = true
	env.ssao_radius = 0.9
	env.ssao_intensity = 2.2
	env.ssao_power = 1.6
	env.ssil_enabled = true
	env.ssil_radius = 2.5
	env.ssil_intensity = 0.8
	env.glow_enabled = true
	env.glow_intensity = 0.5
	env.glow_bloom = 0.05
	env.glow_hdr_threshold = 1.2
	env.volumetric_fog_enabled = true
	env.volumetric_fog_density = 0.011
	env.volumetric_fog_albedo = Color(0.92, 0.94, 0.97)
	env.volumetric_fog_emission = Color(0.01, 0.012, 0.015)
	env.volumetric_fog_anisotropy = 0.65
	env.volumetric_fog_length = 70.0
	env.volumetric_fog_detail_spread = 2.0
	env.volumetric_fog_gi_inject = 0.6
	env.adjustment_enabled = true
	env.adjustment_contrast = 1.08
	env.adjustment_saturation = 1.04
	we.environment = env
	world_env = env
	add_child(we)

	var sun := DirectionalLight3D.new()
	sun.name = "Sun"
	sun.rotation_degrees = Vector3(-58.0, 28.0, 0.0)
	sun.light_color = Color(1.0, 0.96, 0.88)
	sun.light_energy = 11.0
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_max_distance = 70.0
	sun.shadow_bias = 0.04
	sun.light_volumetric_fog_energy = 2.2
	sun_light = sun
	add_child(sun)

	var rp := ReflectionProbe.new()
	rp.size = Vector3(Cfg.WORLD.size_x, H, Cfg.WORLD.size_z)
	rp.position = Vector3(0.0, H * 0.5, 0.0)
	rp.box_projection = true
	rp.interior = true
	rp.ambient_mode = ReflectionProbe.AMBIENT_COLOR
	rp.ambient_color = Color(0.5, 0.56, 0.66)
	rp.ambient_color_energy = 0.3
	rp.update_mode = ReflectionProbe.UPDATE_ONCE
	rp.max_distance = 80.0
	rp.intensity = 0.8
	reflection_probe = rp
	add_child(rp)

# ---------------------------------------------------------------- 调试模式

func _apply_tour() -> void:
	var t: Array = TOUR[mini(tour_i, TOUR.size() - 1)]
	player.set_view(t[1], t[2], t[3])

func _setup_enemyshot() -> void:
	hud.visible = false
	player.health = 1000000.0
	player.set_view(Vector3(12.0, 0.05, 1.6), 0.0, -6.0)
	if player.camera.has_node("Viewmodel"):
		player.camera.get_node("Viewmodel").visible = false
	dbg_enemy = EnemyScript.new()
	add_child(dbg_enemy)
	dbg_enemy.setup(mats, nav, world, fx, audio, player, {"pos": Vector3(12.0, 0.05, -1.5), "patrol": [], "yaw": 0.0})
	dbg_enemy._reposition_timer = 9999.0
	dbg_enemy._pause_timer = 9999.0
	dbg_enemy._home_yaw = 0.0
	if dbg_enemy.skeleton != null:
		var sk: Skeleton3D = dbg_enemy.skeleton
		var bh: Dictionary = dbg_enemy.bone
		print("[dbg] bones=", sk.get_bone_count(), " hips=", sk.global_transform * sk.get_bone_global_pose(bh["mixamorig:Hips"]).origin, " head=", sk.global_transform * sk.get_bone_global_pose(bh["mixamorig:Head"]).origin)
		var aabb := AABB()
		var first := true
		for c in dbg_enemy.model.find_children("*", "MeshInstance3D", true, false):
			var mi := c as MeshInstance3D
			var bb: AABB = mi.global_transform * mi.get_aabb()
			aabb = bb if first else aabb.merge(bb)
			first = false
		print("[dbg] model aabb=", aabb)

func _tick_enemyshot(dt: float) -> void:
	dbg_t += dt
	var steps := [[0.8, "e_idle"], [2.2, "e_aim"], [3.4, "e_aim_side"], [3.9, "e_die_1"], [4.6, "e_die_2"], [5.8, "e_die_3"], [7.2, "e_die_4"]]
	if dbg_step >= steps.size():
		print("[dbg] done")
		get_tree().quit()
		return
	var t: float = steps[dbg_step][0]
	if dbg_t < t:
		return
	if dbg_step == 1:
		dbg_enemy.debug_force_aim = true
		dbg_enemy._enter_combat()
		dbg_enemy._reposition_timer = 9999.0
		dbg_enemy._pause_timer = 9999.0
	elif dbg_step == 2:
		player.set_view(Vector3(14.8, 0.05, -1.5), 90.0, -6.0)
	elif dbg_step == 3:
		player.set_view(Vector3(12.6, 0.05, 1.4), 10.0, -16.0)
		var from: Vector3 = player.camera.global_position
		var to: Vector3 = dbg_enemy.global_position + Vector3(0, 1.25, 0)
		dbg_enemy.apply_hit("torso", 500.0, (to - from).normalized(), to)
	_shot(steps[dbg_step][1])
	dbg_step += 1

func _setup_inspectshot() -> void:
	hud.visible = false
	# 站在货架通道里正对镂空钢架：验证消音器外观、检视动作与 Q/E 偏移瞄准
	player.set_view(Vector3(-6.0, 0.05, -1.2), 180.0, 2.0)

func _tick_inspectshot(dt: float) -> void:
	dbg_t += dt
	var steps := [[0.6, "feat_hip"], [0.8, ""], [1.4, "feat_ads"], [1.6, ""], [2.2, "feat_hip"], [2.8, ""], [3.4, "feat_inspect_a"], [4.0, "feat_inspect_b"], [4.4, ""], [5.4, "feat_leadr"], [5.8, ""], [6.8, "feat_leadl"], [7.2, ""], [7.6, ""], [8.2, "feat_settings"], [8.8, ""]]
	if dbg_step >= steps.size():
		print("[dbg] done")
		get_tree().quit()
		return
	var t: float = steps[dbg_step][0]
	if dbg_t < t:
		return
	match dbg_step:
		1:
			weapon.sim_ads = true
		3:
			weapon.sim_ads = false
		5:
			weapon._start_inspect()
		8:
			weapon._end_inspect()
			player.sim_aim = -1.0
		10:
			player.sim_aim = 1.0
		12:
			player.sim_aim = 0.0
		13:
			# 直接把面板显示出来（不 toggle，避免暂停把截图流程掐断）
			settings_menu.open = true
			settings_menu._canvas.visible = true
	var shot_name: String = steps[dbg_step][1]
	if shot_name != "":
		_shot(shot_name)
	dbg_step += 1
func _process(dt: float) -> void:
	time += dt
	if (mode == "play" or mode == "loadshot") and not warmup_done and DisplayServer.get_name() != "headless":
		warmup_t += dt
		# 慢机器上单帧可能一直 > 20ms，所以再加一个 3 秒的硬上限，避免卡在加载界面
		if (warmup_t > 0.9 and dt < 0.02) or warmup_t > 3.0:
			warmup_done = true
			player.input_enabled = true
			weapon.input_enabled = true
			hud.set_loading(false)
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	world.update(dt, time)
	if mode != "play" and time > (120.0 if (mode == "soak" or mode == "iksoak" or mode == "bench" or mode == "fpsprobe") else 60.0):
		print("[main] 调试模式超时退出")
		get_tree().quit()
		return
	if mode == "tour":
		tour_wait += dt
		if tour_wait > 0.9:
			tour_wait = 0.0
			_shot(TOUR[mini(tour_i, TOUR.size() - 1)][0])
			tour_i += 1
			if tour_i >= TOUR.size():
				print("[tour] 完成，截图目录: ", shot_dir)
				get_tree().quit()
				return
			_apply_tour()
	elif mode == "enemyshot":
		_tick_enemyshot(dt)
	elif mode == "inspectshot":
		_tick_inspectshot(dt)
	elif mode == "bench":
		_tick_bench(dt)
	elif mode == "fpsprobe":
		_tick_fpsprobe(dt)
	elif mode == "loadshot":
		_tick_loadshot(dt)
	elif mode == "fxshot":
		_tick_fxshot(dt)


func _shot(n: String) -> void:
	if shot_dir == "":
		return
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.save_png(shot_dir.path_join(n + ".png"))
	print("[shot] ", n, " fps=", Engine.get_frames_per_second())

func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("toggle_menu"):
		# 正常情况下设置面板先收到事件并标记为已处理；这里只是兜底
		if settings_menu != null and not settings_menu.open:
			settings_menu.toggle()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_release"):
		if settings_menu != null and settings_menu.open:
			settings_menu.toggle()
			get_viewport().set_input_as_handled()
		else:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED else Input.MOUSE_MODE_CAPTURED
	elif event.is_action_pressed("fullscreen"):
		var w := get_window()
		w.mode = Window.MODE_WINDOWED if w.mode == Window.MODE_FULLSCREEN else Window.MODE_FULLSCREEN
	elif event.is_action_pressed("reload") and mode == "play" and (not player.alive or ended):
		get_tree().reload_current_scene()

func _setup_bench() -> void:
	# 关闭垂直同步：不关的话所有档位都被刷新率压在 144，看不出真实开销
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	player.set_view(Vector3(-6.0, 0.05, -1.2), 180.0, 0.0)
	player.health = 1.0e9
	for e in enemies:
		e.health = 1.0e9
	bench_i = 0
	bench_state = 0
	bench_t = 0.0
	bench_frames.clear()
	_bench_apply(0)

func _bench_apply(i: int) -> void:
	var c: Dictionary = BENCH_CASES[i]
	settings._apply_preset(c["preset"])
	if c.has("set"):
		for k in (c["set"] as Dictionary).keys():
			settings.data[k] = c["set"][k]
	settings.data["preset"] = c["name"]
	settings.apply()

func _tick_bench(dt: float) -> void:
	bench_t += dt
	if bench_state == 0:
		# 预热 3 秒：切预设会触发着色器重编译，那一帧不能算进采样
		if bench_t < 3.0:
			return
		bench_state = 1
		bench_t = 0.0
		bench_frames.clear()
		return
	bench_frames.append(dt)
	if bench_t < 8.0:
		return
	_report_bench()
	bench_i += 1
	if bench_i >= BENCH_CASES.size():
		print("[bench] 窗口 %dx%d 结束" % [get_window().size.x, get_window().size.y])
		get_tree().quit()
		return
	bench_state = 0
	bench_t = 0.0
	_bench_apply(bench_i)

func _report_bench() -> void:
	var arr: Array = bench_frames.duplicate()
	arr.sort()
	var total := 0.0
	for f in arr:
		total += float(f)
	var n := maxf(float(arr.size()), 1.0)
	var avg_ms := total / n * 1000.0
	var p1: float = float(arr[mini(int(arr.size() * 0.01), arr.size() - 1)])
	var med := float(arr[int(arr.size() * 0.5)])
	var worst: float = float(arr[arr.size() - 1])
	var c: Dictionary = BENCH_CASES[bench_i]
	print("[bench] %s  中位 %.2f ms  平均 %.2f ms  1%%low %.1f FPS  最差帧 %.1f ms  draw=%d 物体=%d 逻辑=%.2fms 物理=%.2fms  vsync=%d 缩放=%d%% 阴影=%d 雾=%s SSAO=%s 探针=%s" % [
		str(c["name"]), med * 1000.0, avg_ms,
		1000.0 / maxf(p1 * 1000.0, 0.001), worst * 1000.0,
		int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)),
		int(Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME)),
		Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0,
		Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0,
		DisplayServer.window_get_vsync_mode(),
		int(settings.data["render_scale"]), int(settings.data["shadows"]),
		str(settings.data["fog"]), str(settings.data["ssao"]), str(settings.data["reflections"])])

## ---------------------------------------------------------------- 帧率实测

## 模拟玩家实际游玩：开着垂直同步跑 15 秒，统计平均帧率与卡顿帧。
## 用法：godot --path game -- --fpsprobe（加 --diag 开启看门狗黑屏检测做对照）
func _setup_fpsprobe() -> void:
	probe_frames.clear()
	player.health = 1.0e9
	probe_t = 0.0
	var scr := DisplayServer.screen_get_size()
	var lamp_all := get_tree().get_nodes_in_group("lamps").size()
	var lamp_sh := get_tree().get_nodes_in_group("lamps_shadow").size()
	var lit := 0
	for l in get_tree().get_nodes_in_group("lamps"):
		var sp := l as SpotLight3D
		if sp != null and sp.shadow_enabled:
			lit += 1
	print("[probe] 刷新率 %d Hz  vsync=%d  屏幕 %dx%d  窗口 %dx%d  渲染缩放 %.0f%%  顶灯 %d 盏(可投影 %d/实际 %d)" % [
		DisplayServer.screen_get_refresh_rate(), DisplayServer.window_get_vsync_mode(),
		scr.x, scr.y, get_window().size.x, get_window().size.y,
		get_viewport().scaling_3d_scale * 100.0, lamp_all, lamp_sh, lit])

func _tick_fpsprobe(dt: float) -> void:
	probe_t += dt
	probe_frames.append(dt)
	probe_sec += dt
	probe_sec_frames += 1
	if probe_sec >= 1.0:
		probe_buckets.append(probe_sec_frames)
		probe_sec = 0.0
		probe_sec_frames = 0
	if probe_t < 15.0:
		return
	var arr: Array = probe_frames.duplicate()
	arr.sort()
	var n := maxf(float(arr.size()), 1.0)
	var total := 0.0
	for f in arr:
		total += float(f)
	var avg_ms := total / n * 1000.0
	var p1 := float(arr[mini(int(arr.size() * 0.01), arr.size() - 1)])
	var worst := float(arr[arr.size() - 1])
	var hitches := 0
	for f in arr:
		if float(f) > 0.02:
			hitches += 1
	print("[probe] 15 秒：平均 %.1f FPS (%.2f ms)  1%%low %.1f FPS  最差帧 %.1f ms  >20ms 帧数 %d/%d" % [
		1000.0 / maxf(avg_ms, 0.001), avg_ms,
		1000.0 / maxf(p1 * 1000.0, 0.001), worst * 1000.0, hitches, arr.size()])
	print("[probe] 每秒帧数: ", probe_buckets)
	get_tree().quit()

## 截加载界面：启动 0.25 秒和 2.5 秒各一张
func _tick_loadshot(dt: float) -> void:
	dbg_t += dt
	if dbg_step == 0 and dbg_t > 0.25:
		dbg_step = 1
		_shot("load_screen")
	elif dbg_step == 1 and dbg_t > 2.5:
		dbg_step = 2
		_shot("after_load")
		get_tree().quit()

## 验证特效系统：连续开火后截一张弹着点
func _setup_fxshot() -> void:
	player.set_view(Vector3(-6.0, 0.05, -1.2), 180.0, 1.0)
	weapon.sim_fire = true

func _tick_fxshot(dt: float) -> void:
	dbg_t += dt
	if dbg_t < 2.0:
		return
	if dbg_step == 0:
		dbg_step = 1
		weapon.sim_fire = true
		fx_frames.clear()
		return
	fx_frames.append(dt)
	if dbg_t < 3.6:
		return
	var arr: Array = fx_frames.duplicate()
	arr.sort()
	var worst: float = float(arr[arr.size() - 1])
	var over := 0
	for f in arr:
		if float(f) > 0.02:
			over += 1
	print("[fx] 开火 1.5 秒：最差帧 %.1f ms，>20ms 帧数 %d/%d" % [worst * 1000.0, over, arr.size()])
	get_tree().quit()