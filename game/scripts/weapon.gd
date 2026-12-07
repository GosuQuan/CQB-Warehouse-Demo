extends Node3D
## 步枪逻辑：射击 / 后坐 / 散布 / 机瞄 / 换弹 / 命中判定

const Cfg := preload("res://scripts/game_config.gd")
const ViewmodelScript := preload("res://scripts/viewmodel.gd")

signal enemy_hit(enemy, part: String, killed: bool)

var player
var fx
var audio
var hud
var viewmodel

var ammo: int
var reserve: int
var auto_mode := true
var suppressed := true               # 运行时状态：消音器装上/摘下（V 键切换）
var reloading := false
var reload_progress := 0.0
var ads_t := 0.0
var current_spread: float

var sim_fire := false
var sim_ads := false
var sim_reload := false
var sim_inspect := false
var inspecting := false
var input_enabled := true

var _cooldown := 0.0
var _burst := 0
var _since_shot := 9.0
var _bloom := 0.0
var _reload_t := 0.0
var _reload_stage := 0
var _rng := RandomNumberGenerator.new()
var _dry_clicked := false
var _inspect_t := 0.0

func setup(p, mats, fx_node, audio_node, hud_node) -> void:
	player = p
	fx = fx_node
	audio = audio_node
	hud = hud_node
	ammo = Cfg.RIFLE.mag_size
	reserve = Cfg.RIFLE.reserve
	current_spread = Cfg.RIFLE.spread_hip
	_rng.randomize()
	viewmodel = ViewmodelScript.new()
	viewmodel.name = "Viewmodel"
	viewmodel.player = player
	player.camera.add_child(viewmodel)
	viewmodel.build(mats)
	player.landed.connect(func(): viewmodel.land(0.8))

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and input_enabled and player.alive:
		viewmodel.look_delta(event.relative.x, event.relative.y)
	if event.is_action_pressed("fire_mode") and input_enabled:
		auto_mode = not auto_mode
		audio.play_ui("dry_fire", -10.0, 1.3)
	if event.is_action_pressed("toggle_suppressor") and input_enabled:
		set_suppressor(not suppressed)

func _process(dt: float) -> void:
	_cooldown = maxf(_cooldown - dt, 0.0)
	_since_shot += dt
	var firing_now := false

	var want_ads := sim_ads or (input_enabled and Input.is_action_pressed("ads"))
	var trigger := sim_fire or (input_enabled and Input.is_action_pressed("fire"))
	var trigger_pressed := sim_fire or (input_enabled and Input.is_action_just_pressed("fire"))
	var want_reload := sim_reload or (input_enabled and Input.is_action_just_pressed("reload"))
	sim_reload = false
	var want_inspect: bool = sim_inspect or (input_enabled and Input.is_action_just_pressed("inspect"))
	sim_inspect = false

	if not player.alive:
		trigger = false
		trigger_pressed = false
		want_ads = false
		want_reload = false

	# 机瞄
	var ads_target := 1.0 if (want_ads and not reloading and not player.sprinting and not inspecting) else 0.0
	ads_t = move_toward(ads_t, ads_target, dt / Cfg.RIFLE.ads_time)
	player.ads = smoothstep(0.0, 1.0, ads_t)
	player.camera.fov = lerpf(player.base_fov, Cfg.RIFLE.ads_fov, player.ads)

	# 换弹
	if want_reload and not reloading and ammo < Cfg.RIFLE.mag_size and reserve > 0:
		_start_reload()
	if reloading:
		_reload_t += dt
		reload_progress = clampf(_reload_t / Cfg.RIFLE.reload_time, 0.0, 1.0)
		viewmodel.set_reload_progress(reload_progress)
		var t := _reload_t
		if _reload_stage == 0 and t >= 0.28:
			_reload_stage = 1
			audio.play_ui("mag_out", -4.0)
		elif _reload_stage == 1 and t >= 1.35:
			_reload_stage = 2
			audio.play_ui("mag_in", -3.0)
			var need: int = Cfg.RIFLE.mag_size - ammo
			var take: int = mini(need, reserve)
			ammo += take
			reserve -= take
		elif _reload_stage == 2 and t >= 1.85:
			_reload_stage = 3
			audio.play_ui("bolt_rack", -3.0)
		if t >= Cfg.RIFLE.reload_time:
			reloading = false
			viewmodel.set_reload_progress(1.0)

	# 检视武器
	if want_inspect and not reloading and player.alive and not inspecting:
		_start_inspect()
	if inspecting:
		_inspect_t += dt
		if _inspect_t >= Cfg.RIFLE.inspect_time:
			_end_inspect()

	# 射击
	if trigger and not reloading and player.alive:
		if ammo > 0 and _cooldown <= 0.0:
			if auto_mode or trigger_pressed or _since_shot > 0.3:
				_fire()
				firing_now = true
		elif ammo == 0 and not _dry_clicked:
			_dry_clicked = true
			audio.play_ui("dry_fire", -6.0)
			if reserve > 0:
				_start_reload()
	if not trigger:
		_dry_clicked = false
		if _since_shot > 0.25:
			_burst = 0

	# 散布
	_bloom = maxf(_bloom - Cfg.RIFLE.spread_recover * dt, 0.0)
	var base := lerpf(Cfg.RIFLE.spread_hip, Cfg.RIFLE.spread_ads, player.ads)
	var sp: float = player.get_speed_ratio()
	base += Cfg.RIFLE.spread_move * clampf(sp, 0.0, 1.0) * (1.0 - player.ads * 0.6)
	if player.sprinting:
		base += Cfg.RIFLE.spread_sprint
	if player.is_airborne():
		base += Cfg.RIFLE.spread_air
	if player.crouching:
		base *= 0.75
	current_spread = base + _bloom

	player.recover_recoil(dt, firing_now)

## 消音器开关：摘掉后开火是真实步枪声（更响、敌人听得更远），装回去则只剩闷响
func set_suppressor(on: bool) -> void:
	suppressed = on
	if viewmodel != null:
		viewmodel.set_suppressor(on)
	if audio != null:
		audio.play_ui("bolt_rack", -12.0, 1.1)
	if hud != null:
		hud.show_message("消音器已摘下 · 枪声更响，敌人听得更远" if on else "消音器已装回", Color(0.92, 0.96, 1.0))

func _start_reload() -> void:
	if inspecting:
		_end_inspect()
	reloading = true
	_reload_t = 0.0
	_reload_stage = 0
	reload_progress = 0.0
	viewmodel.start_reload()

## 检视武器：抬起枪身翻看一圈，到时间自动回到战斗姿态
func _start_inspect() -> void:
	inspecting = true
	_inspect_t = 0.0
	viewmodel.start_inspect()
	audio.play_ui("ads_in", -14.0, 0.8)

func _end_inspect() -> void:
	inspecting = false
	_inspect_t = 0.0
	viewmodel.stop_inspect()

func _fire() -> void:
	if inspecting:
		_end_inspect()
	ammo -= 1
	_cooldown = 60.0 / Cfg.RIFLE.rpm
	_since_shot = 0.0
	_burst += 1

	var cam: Camera3D = player.camera
	var from := cam.global_position
	var b := cam.global_transform.basis
	var ang := deg_to_rad(current_spread) * sqrt(_rng.randf())
	var rot := _rng.randf() * TAU
	var dir := (-b.z + (b.x * cos(rot) + b.y * sin(rot)) * tan(ang)).normalized()
	var to := from + dir * Cfg.RIFLE.range

	var space := get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(from, to, Cfg.COL.world)
	var hit := space.intersect_ray(q)
	var end := to
	var has_world := not hit.is_empty()
	if has_world:
		end = hit.position
	var max_d := from.distance_to(end)

	var best := {}
	for e in get_tree().get_nodes_in_group("enemies"):
		if not e.alive:
			continue
		var r: Dictionary = e.ray_test(from, dir, max_d)
		if r.get("hit", false) and (best.is_empty() or r["dist"] < best["dist"]):
			best = r
			best["enemy"] = e

	var muzzle_pos: Vector3 = viewmodel.muzzle_world()
	if not best.is_empty():
		end = best["pos"]
		var dist: float = best["dist"]
		var dmg: float = Cfg.RIFLE.damage
		var part: String = best["part"]
		if part == "head":
			dmg *= Cfg.RIFLE.head_mul
		elif part == "limb":
			dmg *= Cfg.RIFLE.limb_mul
		dmg *= lerpf(1.0, Cfg.RIFLE.falloff_min, clampf((dist - Cfg.RIFLE.falloff_start) / (Cfg.RIFLE.falloff_end - Cfg.RIFLE.falloff_start), 0.0, 1.0))
		var killed: bool = best["enemy"].apply_hit(part, dmg, dir, end)
		fx.blood(end, dir)
		audio.play_at("impact_flesh", end, -12.0)
		hud.hit_marker(killed)
		audio.play_ui("kill_confirm" if killed else "hitmarker", -9.0, 1.0, "UI")
		enemy_hit.emit(best["enemy"], part, killed)
	elif has_world:
		var surf := "concrete"
		if hit.collider != null and hit.collider.has_meta("surface"):
			surf = hit.collider.get_meta("surface")
		fx.impact(hit.position, hit.normal, surf)
		var key := "impact_concrete"
		if surf == "metal":
			key = "impact_metal"
		elif surf == "wood":
			key = "impact_wood"
		audio.play_at(key, hit.position, -14.0)

	var supp: bool = suppressed
	fx.tracer(muzzle_pos, end, 0.45 if supp else 1.0)
	if supp:
		fx.muzzle_smoke(muzzle_pos, dir)
	fx.shell(viewmodel.eject_world(), b.x, b.y, b.z)
	if supp:
		# 消音：真实消音器录音 + 低通总线，闷响但听得见
		audio.play_ui("rifle_shot_suppressed", -7.0, 1.0, "SUB")
	else:
		audio.play_ui("rifle_shot", -8.0)
	get_tree().call_group("enemies", "hear_shot", from, supp)

	# 后坐
	var grow := 1.0 + Cfg.RIFLE.recoil_growth * minf(_burst - 1, 8)
	var ads_k := lerpf(1.0, 0.72, player.ads)
	var crouch_k := 0.8 if player.crouching else 1.0
	var supp_k: float = Cfg.RIFLE.suppress_recoil_mul if suppressed else 1.0
	player.add_recoil(Cfg.RIFLE.recoil_pitch * grow * ads_k * crouch_k * supp_k, _rng.randf_range(-1.0, 1.0) * Cfg.RIFLE.recoil_yaw * ads_k * crouch_k * supp_k)
	viewmodel.kick(1.0, suppressed)
	_bloom = minf(_bloom + Cfg.RIFLE.spread_per_shot * lerpf(1.0, 0.3, player.ads), Cfg.RIFLE.spread_max * lerpf(1.0, 0.35, player.ads))
