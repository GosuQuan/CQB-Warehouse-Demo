extends CharacterBody3D
## 第一人称控制器：移动 / 冲刺 / 下蹲 / 跳跃 / 镜头晃动 / 受伤与回血

const Cfg := preload("res://scripts/game_config.gd")

signal health_changed(hp: float)
signal damaged(dir_world: Vector3, amount: float)
signal died
signal landed

var mats
var audio
var head: Node3D
var camera: Camera3D
var weapon

var yaw := 0.0
var pitch := 0.0
var recoil := Vector2.ZERO        # 度：x=上跳, y=横摆
var health := 100.0
var alive := true
var crouching := false
var sprinting := false
var ads := 0.0                    # 0..1，由武器写入
var peek := 0.0                    # -1 右 / 0 中 / 1 左（Q/E 歪头，带符号）
var peek_amount := 0.0             # 平滑后的歪头强度 0..1
var base_fov := 75.0               # 基础视野（设置面板可调）
var peek_speed := 7.0              # 歪头过渡速度（探出与探回用同一时间常数）
var peek_cur := 0.0                # 平滑后的带符号歪头强度 -1..1
var peek_roll_deg := 8.0           # 镜头/瞄具滚转（度，歪头角度，设置面板可调）
var sim_aim := 0.0                 # 调试用：-1 右 / 0 中 / 1 左
var input_enabled := true

# 自动试玩用的模拟输入
var sim_move := Vector2.ZERO
var sim_jump := false
var sim_sprint := false
var sim_crouch := false

var bob_t := 0.0
var bob_amount := 0.0
var land_dip := 0.0
var shake := 0.0
var last_damage_time := -99.0
var time := 0.0
var _was_on_floor := true
var _step_dist := 0.0
var _col: CollisionShape3D
var _shape: CapsuleShape3D
var _eye := 1.64
var _shake_t := 0.0

func _ready() -> void:
	collision_layer = Cfg.COL.player
	collision_mask = Cfg.COL.world | Cfg.COL.soft
	floor_snap_length = 0.3
	_shape = CapsuleShape3D.new()
	_shape.radius = Cfg.PLAYER.radius
	_shape.height = Cfg.PLAYER.stand_height
	_col = CollisionShape3D.new()
	_col.shape = _shape
	_col.position.y = _shape.height * 0.5
	add_child(_col)
	head = Node3D.new()
	head.name = "Head"
	head.position.y = Cfg.PLAYER.eye_stand
	add_child(head)
	camera = Camera3D.new()
	camera.name = "Camera"
	camera.fov = Cfg.PLAYER.fov
	camera.near = 0.02
	camera.far = 220.0
	camera.current = true
	head.add_child(camera)
	health = Cfg.PLAYER.health
	_eye = Cfg.PLAYER.eye_stand
	peek_speed = float(Cfg.PLAYER.peek_speed)
	peek_roll_deg = float(Cfg.PLAYER.peek_roll)

func set_view(pos: Vector3, yaw_deg: float, pitch_deg: float) -> void:
	global_position = pos
	yaw = deg_to_rad(yaw_deg)
	pitch = deg_to_rad(pitch_deg)
	rotation.y = yaw
	head.rotation.x = pitch

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED and input_enabled:
		var sens: float = Cfg.PLAYER.mouse_sens * lerpf(1.0, 0.55, ads)
		yaw -= event.relative.x * sens
		pitch = clampf(pitch - event.relative.y * sens, deg_to_rad(-88.0), deg_to_rad(88.0))
	elif event is InputEventMouseButton and event.pressed and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED and input_enabled and not get_tree().paused:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

func _physics_process(dt: float) -> void:
	time += dt
	if not alive:
		velocity.x = move_toward(velocity.x, 0.0, 10.0 * dt)
		velocity.z = move_toward(velocity.z, 0.0, 10.0 * dt)
		velocity.y -= Cfg.PLAYER.gravity * dt
		move_and_slide()
		return

	var input := Vector2.ZERO
	if input_enabled:
		input = Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	else:
		input = sim_move
	var wish := global_transform.basis * Vector3(input.x, 0.0, input.y)
	wish.y = 0.0
	if wish.length() > 1.0:
		wish = wish.normalized()

	var want_crouch: bool = sim_crouch or (input_enabled and Input.is_action_pressed("crouch"))
	crouching = want_crouch
	var want_sprint: bool = sim_sprint or (input_enabled and Input.is_action_pressed("sprint"))
	sprinting = want_sprint and not crouching and ads < 0.3 and input.y < -0.1

	var speed: float = Cfg.PLAYER.walk_speed
	if crouching:
		speed = Cfg.PLAYER.crouch_speed
	elif sprinting:
		speed = Cfg.PLAYER.sprint_speed
	speed *= lerpf(1.0, Cfg.PLAYER.ads_speed_mul, ads)

	var hv := Vector3(velocity.x, 0.0, velocity.z)
	var target := wish * speed
	var rate: float = Cfg.PLAYER.accel if is_on_floor() else Cfg.PLAYER.accel * Cfg.PLAYER.air_control
	if target.length() < hv.length() and is_on_floor():
		rate = Cfg.PLAYER.decel
	hv = hv.lerp(target, 1.0 - exp(-rate * dt))
	velocity.x = hv.x
	velocity.z = hv.z

	if not is_on_floor():
		velocity.y -= Cfg.PLAYER.gravity * dt
	else:
		if not _was_on_floor:
			land_dip = clampf(-velocity.y * 0.02, 0.0, 0.12)
			landed.emit()
			if audio != null:
				audio.play_ui("land", -6.0)
		var jump: bool = sim_jump or (input_enabled and Input.is_action_just_pressed("jump"))
		if jump and not crouching:
			velocity.y = Cfg.PLAYER.jump_velocity
			if audio != null:
				audio.play_ui("jump_takeoff", -15.0)
	_was_on_floor = is_on_floor()
	sim_jump = false
	move_and_slide()

	# 下蹲形变
	var target_h: float = Cfg.PLAYER.crouch_height if crouching else Cfg.PLAYER.stand_height
	_shape.height = lerpf(_shape.height, target_h, 1.0 - exp(-14.0 * dt))
	_col.position.y = _shape.height * 0.5
	var target_eye: float = Cfg.PLAYER.eye_crouch if crouching else Cfg.PLAYER.eye_stand
	_eye = lerpf(_eye, target_eye, 1.0 - exp(-12.0 * dt))

	# 镜头晃动与脚步
	var hs := Vector2(velocity.x, velocity.z).length()
	var moving := is_on_floor() and hs > 0.6
	bob_amount = lerpf(bob_amount, 1.0 if moving else 0.0, 1.0 - exp(-8.0 * dt))
	if moving:
		var prev := bob_t
		bob_t += dt * hs * 1.75
		_step_dist += hs * dt
		var stride := 2.1 if sprinting else 1.6
		if _step_dist > stride:
			_step_dist = 0.0
			if audio != null:
				audio.play_ui("footstep", -14.0 if not sprinting else -9.0, 0.92 if crouching else 1.0)
		if int(prev / PI) != int(bob_t / PI) and audio != null:
			pass
	land_dip = lerpf(land_dip, 0.0, 1.0 - exp(-9.0 * dt))

	# 回血
	if health < Cfg.PLAYER.health and time - last_damage_time > Cfg.PLAYER.regen_delay:
		health = minf(health + Cfg.PLAYER.regen_rate * dt, Cfg.PLAYER.health)
		health_changed.emit(health)

	# 镜头与探头的更新放在 _process（渲染帧），物理只管移动

## 镜头每渲染帧更新一次：144Hz 屏上如果相机位移只按 60Hz 物理步更新，
## 歪头这种"看着要顺"的滚转会出现台阶感（每步跳一截，肉眼可见）。
func _process(delta: float) -> void:
	var hs := Vector2(velocity.x, velocity.z).length()
	_update_aim_offset(delta)
	_update_camera(delta, hs)

func _update_camera(dt: float, hs: float) -> void:
	if not alive:
		head.position.y = lerpf(head.position.y, 0.35, 1.0 - exp(-4.0 * dt))
		camera.rotation.z = lerpf(camera.rotation.z, deg_to_rad(55.0), 1.0 - exp(-3.0 * dt))
		return
	rotation.y = yaw
	head.rotation.x = clampf(pitch, deg_to_rad(-88.0), deg_to_rad(88.0))
	var bob_y := sin(bob_t * 2.0) * 0.028 * bob_amount * clampf(hs / 4.0, 0.0, 1.4)
	var bob_x := cos(bob_t) * 0.018 * bob_amount * clampf(hs / 4.0, 0.0, 1.4)
	var sprint_roll := deg_to_rad(1.2) * bob_amount if sprinting else 0.0
	head.position.y = _eye + bob_y - land_dip
	shake = lerpf(shake, 0.0, 1.0 - exp(-10.0 * dt))
	_shake_t += dt * 43.0
	var sh := Vector3(sin(_shake_t * 1.3), cos(_shake_t * 1.7), sin(_shake_t * 0.9)) * shake
	# 歪头：只滚转镜头和枪，视线方向和准心所指的点都不动
	var peek_roll := deg_to_rad(peek_roll_deg) * peek_cur
	camera.position = Vector3(bob_x, 0.0, 0.0)
	camera.rotation = Vector3(deg_to_rad(recoil.x) + sh.x, deg_to_rad(recoil.y) + sh.y, sh.z + sprint_roll + peek_roll)

## Q/E：歪头。已经瞄到的点保持在准心上，只是头和枪一起侧倾。
## 不偏转视线、不横移镜头、不放大视野。倾斜与回正共用同一个时间常数。
func _update_aim_offset(dt: float) -> void:
	var want := 0.0
	if absf(sim_aim) > 0.001:
		want = sim_aim
	elif input_enabled:
		if Input.is_action_pressed("aim_left"):
			want = 1.0
		elif Input.is_action_pressed("aim_right"):
			want = -1.0
	# 用同一个时间常数做过渡：探出去和探回来一样快，不会出现"抽帧"式回弹
	var k := 1.0 - exp(-peek_speed * dt)
	peek_cur = lerpf(peek_cur, want, k)
	peek_amount = absf(peek_cur)
	peek = peek_cur

func add_recoil(pitch_deg: float, yaw_deg: float) -> void:
	recoil.x = minf(recoil.x + pitch_deg, Cfg.RIFLE.recoil_max_pitch)
	recoil.y += yaw_deg
	shake = minf(shake + 0.0035, 0.012)

func recover_recoil(dt: float, firing: bool) -> void:
	if firing:
		return
	var k := 1.0 - exp(-Cfg.RIFLE.recover_rate * dt)
	recoil = recoil.lerp(Vector2.ZERO, k)

func take_damage(amount: float, from_pos: Vector3) -> void:
	if not alive:
		return
	health -= amount
	last_damage_time = time
	shake = minf(shake + 0.02, 0.04)
	var dir := (from_pos - global_position)
	dir.y = 0.0
	damaged.emit(dir.normalized(), amount)
	health_changed.emit(health)
	if health <= 0.0:
		health = 0.0
		alive = false
		died.emit()

func get_speed_ratio() -> float:
	return Vector2(velocity.x, velocity.z).length() / Cfg.PLAYER.walk_speed

func is_airborne() -> bool:
	return not is_on_floor()
