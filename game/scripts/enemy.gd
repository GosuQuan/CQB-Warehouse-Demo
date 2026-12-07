extends CharacterBody3D
## 敌人：感知 / 状态机 / 射击 / 双骨 IK 持枪 / 解析命中判定 / 布娃娃死亡

const Cfg := preload("res://scripts/game_config.gd")
const ViewmodelScript := preload("res://scripts/viewmodel.gd")

signal died(enemy)

enum State { PATROL, ALERT, COMBAT, SEARCH, DEAD }

const MODEL_YAW := 0.0     # 模型朝向修正（由截图校准）
const RIFLE_BUTT := Vector3(0.0, -0.03, 0.345)
const RIFLE_GRIP := Vector3(0.0, -0.11, 0.07)
const RIFLE_FORE := Vector3(0.0, -0.05, -0.28)
const RIFLE_MUZZLE := Vector3(0.0, 0.0, -0.64)
const RAGDOLL := [
	["mixamorig_Hips", 0.14, "mixamorig_Spine", false],
	["mixamorig_Spine", 0.15, "mixamorig_Spine2", true],
	["mixamorig_Spine2", 0.16, "mixamorig_Neck", true],
	["mixamorig_Head", 0.11, "", true],
	["mixamorig_LeftArm", 0.06, "mixamorig_LeftForeArm", true],
	["mixamorig_LeftForeArm", 0.05, "mixamorig_LeftHand", true],
	["mixamorig_RightArm", 0.06, "mixamorig_RightForeArm", true],
	["mixamorig_RightForeArm", 0.05, "mixamorig_RightHand", true],
	["mixamorig_LeftUpLeg", 0.085, "mixamorig_LeftLeg", true],
	["mixamorig_LeftLeg", 0.07, "mixamorig_LeftFoot", true],
	["mixamorig_RightUpLeg", 0.085, "mixamorig_RightLeg", true],
	["mixamorig_RightLeg", 0.07, "mixamorig_RightFoot", true],
]

var mats
var nav
var world
var fx
var audio
var player

var alive := true
var health: float = 100.0
var state: int = State.PATROL
var model: Node3D
var skeleton: Skeleton3D
var anim: AnimationPlayer
var rifle: Node3D
var bone := {}
var patrol: Array = []
var debug_force_aim := false

var _patrol_i := 0
var _path := PackedVector3Array()
var _path_i := 0
var _home := Vector3.ZERO
var _home_yaw := 0.0
var _detect := 0.0
var _last_seen := Vector3.ZERO
var _time_since_seen := 99.0
var _see_timer := 0.0
var _can_see := false
var _perception_timer := 0.0
var _aim_w := 0.0
var _aim_dir := Vector3.FORWARD
var _burst_left := 0
var _shot_timer := 0.0
var _pause_timer := 1.0
var _reposition_timer := 0.0
var _state_time := 0.0
var _wait_timer := 0.0
var _flinch := 0.0
var _anim_name := ""
var _rng := RandomNumberGenerator.new()
var _flash: MeshInstance3D
var _flash_t := 0.0
var _rag: Array = []
var _rag_links: Array = []
var _rag_active := false
var _rag_acc := 0.0
var _tint := Color.WHITE
var _pool_decal: Decal
var _pool_t := 0.0
var _dead_time := 0.0
var _stuck := 0.0

func setup(mats_lib, nav_grid, world_node, fx_node, audio_node, player_node, spawn: Dictionary) -> void:
	mats = mats_lib
	nav = nav_grid
	world = world_node
	fx = fx_node
	audio = audio_node
	player = player_node
	health = Cfg.ENEMY.health
	_rng.randomize()
	collision_layer = Cfg.COL.enemy
	collision_mask = Cfg.COL.world | Cfg.COL.enemy | Cfg.COL.soft
	floor_snap_length = 0.3
	var cs := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.32
	cap.height = 1.78
	cs.shape = cap
	cs.position.y = 0.89
	add_child(cs)
	_home = spawn.get("pos", Vector3.ZERO)
	_home_yaw = deg_to_rad(spawn.get("yaw", 0.0))
	patrol = spawn.get("patrol", [])
	global_position = _home
	rotation.y = _home_yaw
	var palette := [Color(0.74, 0.78, 0.7), Color(0.6, 0.65, 0.58), Color(0.82, 0.76, 0.66), Color(0.56, 0.6, 0.66), Color(0.7, 0.66, 0.6)]
	_tint = palette[_rng.randi() % palette.size()]
	_setup_model()
	_setup_rifle()
	add_to_group("enemies")
	_last_seen = player.global_position

func _setup_model() -> void:
	var path := "res://assets/models/enemy/Soldier.glb"
	if not ResourceLoader.exists(path):
		push_error("缺少敌人模型: " + path)
		return
	var scene: PackedScene = load(path)
	model = scene.instantiate() as Node3D
	model.name = "Model"
	add_child(model)
	skeleton = _find_type(model, "Skeleton3D") as Skeleton3D
	anim = _find_type(model, "AnimationPlayer") as AnimationPlayer
	# 给每个敌人一个略有区别的色调
	for c in model.find_children("*", "MeshInstance3D", true, false):
		var mi := c as MeshInstance3D
		if mi.mesh == null:
			continue
		for s in mi.mesh.get_surface_count():
			var mat := mi.get_active_material(s)
			if mat is BaseMaterial3D:
				var d := (mat as BaseMaterial3D).duplicate() as BaseMaterial3D
				d.albedo_color = _tint
				mi.set_surface_override_material(s, d)
	if skeleton != null:
		for i in skeleton.get_bone_count():
			var n := skeleton.get_bone_name(i)
			if not bone.has(n):
				bone[n] = i
			# Godot 导入 glTF 时会把骨骼名里的 ":" 换成 "_"，两种写法都登记
			var n2 := n.replace("_", ":")
			if not bone.has(n2):
				bone[n2] = i
		skeleton.process_priority = 10
	if anim != null:
		anim.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
		anim.playback_default_blend_time = 0.25
		anim.play("Idle")
		_anim_name = "Idle"

func _find_type(node: Node, type_name: String) -> Node:
	if node.is_class(type_name):
		return node
	for c in node.get_children():
		var r := _find_type(c, type_name)
		if r != null:
			return r
	return null

func _setup_rifle() -> void:
	rifle = ViewmodelScript.new()
	rifle.name = "Rifle"
	add_child(rifle)
	rifle.build(mats, true)
	rifle.top_level = true
	var fq := QuadMesh.new()
	fq.size = Vector2(0.45, 0.45)
	_flash = MeshInstance3D.new()
	_flash.mesh = fq
	var m: StandardMaterial3D = mats.additive("muzzle_flash.png", Color(1.0, 0.85, 0.6))
	m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	_flash.material_override = m
	_flash.visible = false
	_flash.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	rifle.add_child(_flash)
	_flash.position = RIFLE_MUZZLE + Vector3(0, 0, -0.12)

# ---------------------------------------------------------------- 骨骼工具

var _dbg_count := 0

func _dbg_note(msg: String) -> void:
	if _dbg_count >= 12:
		return
	_dbg_count += 1
	print("[dbg-deg] ", name, " t=", snappedf(Time.get_ticks_msec() / 1000.0, 0.01), " state=", state, " ", msg)

## 尺度无关的基有效性检查：只拒绝 NaN / 零列 / 三列共面。
## 注意不能要求各列等长——这个模型的手部骨骼本身带约 0.5 的非均匀缩放。
static func _basis_ok(b: Basis) -> bool:
	if not (b.x.is_finite() and b.y.is_finite() and b.z.is_finite()):
		return false
	var lx := b.x.length()
	var ly := b.y.length()
	var lz := b.z.length()
	if lx < 1e-7 or ly < 1e-7 or lz < 1e-7:
		return false
	return absf(b.determinant()) > 0.05 * lx * ly * lz

## 骨骼在骨架空间里的姿态：自己沿父链累乘。
## 不用引擎的 get_bone_global_pose——它返回的是延迟更新的缓存，刚写完姿态马上读会拿到旧值。
func _gpose(idx: int) -> Transform3D:
	var t := skeleton.get_bone_pose(idx)
	var p := skeleton.get_bone_parent(idx)
	while p >= 0:
		t = skeleton.get_bone_pose(p) * t
		p = skeleton.get_bone_parent(p)
	return t

func _gpos(n: String) -> Transform3D:
	return skeleton.global_transform * _gpose(bone[n])

## 在骨架空间里把骨骼绕自身原点旋转 q：只写局部旋转，缩放与位移保持原样。
## 绝对不能用 set_bone_global_pose 写回——引擎会把带斜切的基分解成"旋转×缩放"，
## 斜切被丢掉后每帧都会把缩放放大一点，几十秒内就能把蒙皮网格拉成横跨场景的巨型三角形。
func _rotate_bone(idx: int, q: Quaternion) -> bool:
	var l := sqrt(q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w)
	if not is_finite(l) or l < 0.5:
		return false
	q = q / l
	var cur := skeleton.get_bone_pose(idx)
	if not _basis_ok(cur.basis):
		return false
	var parent := skeleton.get_bone_parent(idx)
	var p_basis := Basis.IDENTITY
	if parent >= 0:
		var px := _gpose(parent).basis
		if not _basis_ok(px):
			return false
		p_basis = px.orthonormalized()
	var new_rot := (p_basis.inverse() * Basis(q) * p_basis * cur.basis.orthonormalized()).orthonormalized()
	if not (new_rot.x.is_finite() and new_rot.y.is_finite() and new_rot.z.is_finite()):
		return false
	skeleton.set_bone_pose_rotation(idx, new_rot.get_rotation_quaternion())
	return true

## 把骨骼原点挪到骨架空间里的指定位置（只改位移）
func _set_bone_origin(idx: int, origin: Vector3) -> void:
	var parent := skeleton.get_bone_parent(idx)
	var local := origin
	if parent >= 0:
		var px := _gpose(parent)
		if not _basis_ok(px.basis) or not px.origin.is_finite():
			return
		local = px.affine_inverse() * origin
	if local.is_finite():
		skeleton.set_bone_pose_position(idx, local)

## 每帧把被污染（NaN / 零列 / 缩放偏离静止值）的骨骼恢复回来
func _sanitize_skeleton() -> void:
	for i in skeleton.get_bone_count():
		var p := skeleton.get_bone_pose(i)
		if not _basis_ok(p.basis) or not p.origin.is_finite():
			_dbg_note("恢复退化骨骼 %s 局部=%s" % [skeleton.get_bone_name(i), str(p)])
			skeleton.set_bone_pose(i, skeleton.get_bone_rest(i))
			continue
		var s := Vector3(p.basis.x.length(), p.basis.y.length(), p.basis.z.length())
		var r := skeleton.get_bone_rest(i).basis
		var rs := Vector3(r.x.length(), r.y.length(), r.z.length())
		if absf(s.x / rs.x - 1.0) > 0.02 or absf(s.y / rs.y - 1.0) > 0.02 or absf(s.z / rs.z - 1.0) > 0.02:
			_dbg_note("恢复缩放异常骨骼 %s 缩放=%s 静止=%s" % [skeleton.get_bone_name(i), str(s), str(rs)])
			skeleton.set_bone_pose(i, Transform3D(p.basis.orthonormalized(), p.origin))

## 双骨 IK：target / pole 是世界坐标；全程在骨架空间里算，只改两个骨骼的局部旋转
func _ik_arm(upper: String, lower: String, hand: String, target: Vector3, pole: Vector3) -> void:
	var iu: int = bone[upper]
	var il: int = bone[lower]
	var ih: int = bone[hand]
	var ua := _gpose(iu)
	var ub := _gpose(il)
	var hc := _gpose(ih)
	if not _basis_ok(ua.basis) or not _basis_ok(ub.basis) or not _basis_ok(hc.basis) or not (ua.origin.is_finite() and ub.origin.is_finite() and hc.origin.is_finite()):
		_dbg_note("IK 输入退化 %s ua=%s ub=%s hand=%s" % [upper, str(ua), str(ub), str(hc)])
		return
	var inv := skeleton.global_transform.affine_inverse()
	var tgt := inv * target
	var pol := inv.basis * pole
	if not (tgt.is_finite() and pol.is_finite()):
		return
	var a := ua.origin
	var b := ub.origin
	var c := hc.origin
	var lab := a.distance_to(b)
	var lcb := b.distance_to(c)
	if lab < 0.0001 or lcb < 0.0001:
		return
	var d := tgt - a
	if d.length() < 0.0001:
		return
	var lat := clampf(d.length(), absf(lab - lcb) + 0.005, lab + lcb - 0.002)
	var dn := d.normalized()
	var cos_t := clampf((lab * lab + lat * lat - lcb * lcb) / (2.0 * lab * lat), -1.0, 1.0)
	var sin_t := sqrt(maxf(1.0 - cos_t * cos_t, 0.0))
	var p := pol - dn * pol.dot(dn)
	if p.length() < 0.001:
		p = dn.cross(Vector3.UP)
	if p.length() < 0.001:
		p = dn.cross(Vector3.RIGHT)
	p = p.normalized()
	var elbow := a + dn * (lab * cos_t) + p * (lab * sin_t)
	# 上臂：肩 → 肘
	if not _rotate_bone(iu, Quaternion((b - a).normalized(), (elbow - a).normalized())):
		return
	# 前臂：肘 → 目标。"从"方向必须用前臂自身指向（手 - 肘），用肩→肘会把手甩到错误位置
	var ua2 := _gpose(iu)
	var ub2 := ua2 * skeleton.get_bone_pose(il)
	var hc2 := ub2 * skeleton.get_bone_pose(ih)
	var from := hc2.origin - ub2.origin
	var to := tgt - ub2.origin
	if from.length() < 0.0001 or to.length() < 0.0001:
		return
	_rotate_bone(il, Quaternion(from.normalized(), to.normalized()))

func facing() -> Vector3:
	return Vector3(sin(rotation.y + MODEL_YAW), 0.0, cos(rotation.y + MODEL_YAW))

func _yaw_to(dir: Vector3) -> float:
	return atan2(dir.x, dir.z) - MODEL_YAW

# ---------------------------------------------------------------- 命中判定（解析）

static func _ray_capsule(ro: Vector3, rd: Vector3, pa: Vector3, pb: Vector3, ra: float) -> float:
	var ba := pb - pa
	var oa := ro - pa
	var baba := ba.dot(ba)
	var bard := ba.dot(rd)
	var baoa := ba.dot(oa)
	var rdoa := rd.dot(oa)
	var oaoa := oa.dot(oa)
	var a := baba - bard * bard
	var b := baba * rdoa - baoa * bard
	var c := baba * oaoa - baoa * baoa - ra * ra * baba
	var h := b * b - a * c
	if h >= 0.0 and a > 0.000001:
		var t := (-b - sqrt(h)) / a
		var y := baoa + t * bard
		if y > 0.0 and y < baba:
			return t
		var oc := oa if y <= 0.0 else ro - pb
		b = rd.dot(oc)
		c = oc.dot(oc) - ra * ra
		h = b * b - c
		if h > 0.0:
			return -b - sqrt(h)
	return -1.0

static func _ray_sphere(ro: Vector3, rd: Vector3, ce: Vector3, ra: float) -> float:
	var oc := ro - ce
	var b := rd.dot(oc)
	var c := oc.dot(oc) - ra * ra
	var h := b * b - c
	if h > 0.0:
		return -b - sqrt(h)
	return -1.0

func ray_test(from: Vector3, dir: Vector3, max_dist: float) -> Dictionary:
	if not alive or skeleton == null:
		return {"hit": false}
	var best := max_dist
	var part := ""
	var head := _gpos("mixamorig_Head")
	var neck := _gpos("mixamorig_Neck").origin
	var up := (head.origin - neck).normalized()
	var t := _ray_sphere(from, dir, head.origin + up * 0.09, 0.125)
	if t > 0.0 and t < best:
		best = t
		part = "head"
	t = _ray_capsule(from, dir, _gpos("mixamorig_Hips").origin, neck, 0.2)
	if t > 0.0 and t < best:
		best = t
		part = "torso"
	var limbs := [
		["mixamorig_LeftArm", "mixamorig_LeftForeArm", 0.075], ["mixamorig_LeftForeArm", "mixamorig_LeftHand", 0.065],
		["mixamorig_RightArm", "mixamorig_RightForeArm", 0.075], ["mixamorig_RightForeArm", "mixamorig_RightHand", 0.065],
		["mixamorig_LeftUpLeg", "mixamorig_LeftLeg", 0.11], ["mixamorig_LeftLeg", "mixamorig_LeftFoot", 0.09],
		["mixamorig_RightUpLeg", "mixamorig_RightLeg", 0.11], ["mixamorig_RightLeg", "mixamorig_RightFoot", 0.09],
	]
	for l in limbs:
		t = _ray_capsule(from, dir, _gpos(l[0]).origin, _gpos(l[1]).origin, l[2])
		if t > 0.0 and t < best:
			best = t
			part = "limb"
	if part == "":
		return {"hit": false}
	return {"hit": true, "dist": best, "pos": from + dir * best, "part": part}

func apply_hit(part: String, dmg: float, dir: Vector3, pos: Vector3) -> bool:
	if not alive:
		return false
	health -= dmg
	_flinch = 1.0
	_last_seen = player.global_position
	_time_since_seen = 0.0
	if state != State.COMBAT:
		_enter_combat()
	if health <= 0.0:
		_die(dir, pos, part)
		return true
	return false

# ---------------------------------------------------------------- 感知

func _los(from: Vector3, to: Vector3) -> bool:
	var space := get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(from, to, Cfg.COL.world)
	return space.intersect_ray(q).is_empty()

func _player_chest() -> Vector3:
	return player.global_position + Vector3(0.0, 0.85 if player.crouching else 1.25, 0.0)

func _perceive(dt: float) -> void:
	var eye := global_position + Vector3(0.0, 1.6, 0.0)
	var target: Vector3 = player.global_position + Vector3(0.0, 0.95 if player.crouching else 1.5, 0.0)
	var to: Vector3 = target - eye
	var dist: float = to.length()
	_can_see = false
	if player.alive and dist < Cfg.ENEMY.view_distance:
		var in_fov := true
		if state != State.COMBAT:
			var ang := acos(clampf(facing().dot(to.normalized()), -1.0, 1.0))
			in_fov = ang < deg_to_rad(Cfg.ENEMY.view_fov_deg * 0.5) or dist < 2.5
		if in_fov and _los(eye, target):
			_can_see = true
	if _can_see:
		_last_seen = player.global_position
		_time_since_seen = 0.0
		_see_timer += dt
		if state != State.COMBAT:
			var rate := lerpf(1.0 / Cfg.ENEMY.detect_time_near, 1.0 / Cfg.ENEMY.detect_time_far, clampf(dist / 30.0, 0.0, 1.0))
			if player.crouching:
				rate *= 0.6
			if player.sprinting:
				rate *= 1.4
			_detect += rate * dt
			if _detect >= 1.0:
				_enter_combat()
	else:
		_time_since_seen += dt
		_see_timer = 0.0
		_detect = maxf(_detect - dt * 0.4, 0.0)

func hear_shot(from: Vector3, suppressed: bool = false) -> void:
	if not alive or state == State.COMBAT:
		return
	var d := global_position.distance_to(from)
	# 消音枪声传不远：听到的距离按倍率折算
	var heard: float = d * (Cfg.ENEMY.suppressed_hear_scale if suppressed else 1.0)
	if heard < Cfg.ENEMY.hear_distance:
		_last_seen = from
		if d < (5.0 if suppressed else 14.0) and _los(global_position + Vector3(0, 1.6, 0), from + Vector3(0, 1.4, 0)):
			_enter_combat()
		elif state == State.PATROL:
			_set_state(State.ALERT)
			_path_to(from)

# ---------------------------------------------------------------- 状态机

func _set_state(s: int) -> void:
	state = s
	_state_time = 0.0
	_wait_timer = 0.0

func _enter_combat() -> void:
	if state == State.COMBAT:
		return
	_set_state(State.COMBAT)
	_detect = 1.0
	_pause_timer = Cfg.ENEMY.reaction_time + _rng.randf_range(0.0, 0.35)
	_burst_left = 0
	_reposition_timer = _rng.randf_range(2.5, 4.5)
	_path = PackedVector3Array()
	_path_i = 0
	if audio != null:
		audio.play_at("ads_in", global_position + Vector3(0, 1.4, 0), -4.0)

func _path_to(target: Vector3) -> bool:
	var p: PackedVector3Array = nav.find_path(global_position, target)
	_path = p
	_path_i = 1
	return p.size() > 1

func _follow_path(dt: float, speed: float) -> bool:
	if _path_i >= _path.size():
		velocity.x = move_toward(velocity.x, 0.0, 20.0 * dt)
		velocity.z = move_toward(velocity.z, 0.0, 20.0 * dt)
		return false
	var target := _path[_path_i]
	var d := target - global_position
	d.y = 0.0
	if d.length() < 0.4:
		_path_i += 1
		return _path_i < _path.size()
	var dir := d.normalized()
	velocity.x = move_toward(velocity.x, dir.x * speed, 18.0 * dt)
	velocity.z = move_toward(velocity.z, dir.z * speed, 18.0 * dt)
	return true

func _tick_patrol(dt: float) -> void:
	_aim_w = move_toward(_aim_w, 0.0, dt * 2.0)
	if patrol.size() >= 2:
		if _wait_timer > 0.0:
			_wait_timer -= dt
			_follow_path(dt, 0.0)
			return
		if not _follow_path(dt, Cfg.ENEMY.walk_speed):
			_patrol_i = (_patrol_i + 1) % patrol.size()
			_wait_timer = _rng.randf_range(1.5, 3.5)
			_path_to(patrol[_patrol_i])
		else:
			var mv := Vector3(velocity.x, 0.0, velocity.z)
			if mv.length() > 0.2:
				rotation.y = lerp_angle(rotation.y, _yaw_to(mv), 1.0 - exp(-6.0 * dt))
	else:
		_follow_path(dt, 0.0)
		var scan := _home_yaw + sin(_state_time * 0.5) * 0.7
		rotation.y = lerp_angle(rotation.y, scan, 1.0 - exp(-2.0 * dt))
		if global_position.distance_to(_home) > 1.5 and _path_i >= _path.size():
			_path_to(_home)

func _tick_alert(dt: float) -> void:
	_aim_w = move_toward(_aim_w, 0.6, dt * 2.0)
	var to := _last_seen - global_position
	to.y = 0.0
	if _state_time < 1.4:
		_follow_path(dt, 0.0)
		rotation.y = lerp_angle(rotation.y, _yaw_to(to), 1.0 - exp(-7.0 * dt))
		return
	if _follow_path(dt, Cfg.ENEMY.walk_speed * 1.5):
		var mv := Vector3(velocity.x, 0.0, velocity.z)
		if mv.length() > 0.2:
			rotation.y = lerp_angle(rotation.y, _yaw_to(mv), 1.0 - exp(-6.0 * dt))
	else:
		_set_state(State.SEARCH)

func _tick_search(dt: float) -> void:
	_aim_w = move_toward(_aim_w, 0.5, dt * 2.0)
	_follow_path(dt, 0.0)
	rotation.y += sin(_state_time * 1.3) * dt * 1.2
	if _state_time > 7.0:
		_set_state(State.PATROL)
		if patrol.size() >= 2:
			_path_to(patrol[_patrol_i])
		else:
			_path_to(_home)

func _tick_combat(dt: float) -> void:
	_aim_w = move_toward(_aim_w, 1.0, dt * 5.0)
	var to := _last_seen - global_position
	to.y = 0.0
	if to.length() > 0.3:
		rotation.y = lerp_angle(rotation.y, _yaw_to(to), 1.0 - exp(-9.0 * dt))
	_reposition_timer -= dt
	if _reposition_timer <= 0.0:
		_reposition_timer = _rng.randf_range(3.5, 6.5)
		if not _can_see or _pause_timer > 1.0 or health < 55.0:
			_seek_cover()
		else:
			_seek_firing_position()
	var speed := Cfg.ENEMY.run_speed if not _can_see else Cfg.ENEMY.walk_speed * 1.3
	_follow_path(dt, speed)
	_pause_timer -= dt
	if _can_see and _pause_timer <= 0.0:
		if _burst_left <= 0:
			_burst_left = _rng.randi_range(Cfg.ENEMY.burst_min, Cfg.ENEMY.burst_max)
		_shot_timer -= dt
		if _shot_timer <= 0.0:
			_shot_timer = Cfg.ENEMY.shot_interval
			_shoot()
			_burst_left -= 1
			if _burst_left <= 0:
				_pause_timer = _rng.randf_range(Cfg.ENEMY.burst_pause_min, Cfg.ENEMY.burst_pause_max)
	if not _can_see and _time_since_seen > 5.0:
		_set_state(State.SEARCH)
		_path_to(_last_seen)

func _seek_cover() -> void:
	var space := get_world_3d().direct_space_state
	var p: Vector3 = nav.find_hidden_point(global_position, _player_chest(), 9.0, space, _rng)
	if p != Vector3.ZERO:
		_path_to(p)

func _seek_firing_position() -> void:
	var space := get_world_3d().direct_space_state
	var chest := _player_chest()
	var best := Vector3.ZERO
	var best_score := -INF
	for i in range(14):
		var ang := _rng.randf() * TAU
		var dist := _rng.randf_range(1.5, 7.0)
		var p := global_position + Vector3(cos(ang) * dist, 0.0, sin(ang) * dist)
		if not nav.is_free_world(p):
			continue
		var q := PhysicsRayQueryParameters3D.create(p + Vector3(0, 1.55, 0), chest, Cfg.COL.world)
		if not space.intersect_ray(q).is_empty():
			continue
		var dp := p.distance_to(player.global_position)
		var score := -dist * 0.3
		if dp > 6.0 and dp < 22.0:
			score += 3.0
		if score > best_score:
			best_score = score
			best = p
	if best != Vector3.ZERO:
		_path_to(best)

# ---------------------------------------------------------------- 射击

func _shoot() -> void:
	var muzzle: Vector3 = rifle.global_transform * RIFLE_MUZZLE
	var chest := _player_chest()
	var dist := muzzle.distance_to(chest)
	var p: float = lerpf(Cfg.ENEMY.hit_chance_base, Cfg.ENEMY.hit_chance_far, clampf(dist / Cfg.ENEMY.view_distance, 0.0, 1.0))
	p *= clampf(_see_timer / Cfg.ENEMY.aim_settle_time, 0.25, 1.0)
	var sr: float = player.get_speed_ratio()
	if sr > 1.1:
		p *= 0.55
	elif sr > 0.4:
		p *= 0.8
	if player.crouching:
		p *= 0.8
	if Vector2(velocity.x, velocity.z).length() > 1.0:
		p *= 0.6
	var hit := _rng.randf() < p
	var side := Vector3(_rng.randf_range(-1.0, 1.0), _rng.randf_range(-0.6, 0.8), _rng.randf_range(-1.0, 1.0)).normalized()
	var end := chest + side * _rng.randf_range(0.5, 1.4)
	if hit:
		end = chest + side * 0.1
	var dir := (end - muzzle).normalized()
	var space := get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(muzzle, muzzle + dir * 90.0, Cfg.COL.world)
	var h := space.intersect_ray(q)
	var final := muzzle + dir * 90.0
	if not h.is_empty():
		final = h.position
		var surf := "concrete"
		if h.collider != null and h.collider.has_meta("surface"):
			surf = h.collider.get_meta("surface")
		fx.impact(h.position, h.normal, surf)
	fx.tracer(muzzle, final)
	_flash.visible = true
	_flash_t = 0.05
	audio.play_at("rifle_shot_far", muzzle, -8.0, 1.0, 90.0)
	if hit:
		player.take_damage(Cfg.ENEMY.damage * _rng.randf_range(0.85, 1.15), global_position)
	else:
		audio.play_at("whiz", chest + side * 0.5, -16.0, 1.0, 12.0)

# ---------------------------------------------------------------- 帧更新

func _physics_process(dt: float) -> void:
	if not alive:
		return
	_state_time += dt
	_perception_timer -= dt
	if _perception_timer <= 0.0:
		_perception_timer = 0.1
		_perceive(0.1)
	match state:
		State.PATROL:
			_tick_patrol(dt)
		State.ALERT:
			_tick_alert(dt)
		State.COMBAT:
			_tick_combat(dt)
		State.SEARCH:
			_tick_search(dt)
	if not is_on_floor():
		velocity.y -= 14.0 * dt
	else:
		velocity.y = 0.0
	move_and_slide()

func _process(dt: float) -> void:
	if _flash_t > 0.0:
		_flash_t -= dt
		if _flash_t <= 0.0:
			_flash.visible = false
	if not alive:
		_dead_time += dt
		if _rag_active:
			_rag_acc += dt
			var steps := 0
			while _rag_acc >= 1.0 / 60.0 and steps < 4:
				_rag_acc -= 1.0 / 60.0
				_rag_step(1.0 / 60.0)
				steps += 1
			_rag_apply()
			if skeleton != null:
				_sanitize_skeleton()
			if _dead_time > 7.0:
				_rag_active = false
			if _pool_decal != null and _pool_t <= 0.0:
				var hp: Vector3 = _rag[0]["p"]
				_pool_decal.global_position = Vector3(hp.x, 0.02, hp.z)
		if _pool_decal != null and _dead_time > 1.6:
			_pool_t = minf(_pool_t + dt * 0.5, 1.0)
			var s := 1.3 * smoothstep(0.0, 1.0, _pool_t)
			_pool_decal.size = Vector3(s, 0.3, s)
		return
	if skeleton == null:
		return
	var hs := Vector2(velocity.x, velocity.z).length()
	if not is_finite(hs):
		_dbg_note("速度出现非有限值 velocity=%s" % str(velocity))
		hs = 0.0
		velocity = Vector3.ZERO
	var name := "Idle"
	if hs > 2.4:
		name = "Run"
	elif hs > 0.25:
		name = "Walk"
	if anim != null:
		if name != _anim_name:
			_anim_name = name
			anim.play(name, 0.25)
		var base := 3.6 if name == "Run" else (1.45 if name == "Walk" else 1.0)
		anim.speed_scale = clampf(hs / base, 0.6, 1.5)
		anim.advance(dt)
	_flinch = lerpf(_flinch, 0.0, 1.0 - exp(-9.0 * dt))
	if model != null:
		model.rotation.x = -_flinch * 0.14
	_sanitize_skeleton()
	_apply_pose()

func _apply_pose() -> void:
	var f := facing()
	var right := Vector3(-f.z, 0.0, f.x) * -1.0
	var aim_target := _player_chest() if debug_force_aim else (_last_seen + Vector3(0, 1.2, 0))
	var shoulder := _gpos("mixamorig_RightArm").origin
	var carry := (f * 0.75 + Vector3(0, -0.62, 0) - right * 0.25).normalized()
	var aim := (aim_target - shoulder).normalized()
	var w := smoothstep(0.0, 1.0, _aim_w)
	var dir := carry
	if aim.length() > 0.5:
		dir = carry.slerp(aim, w)
	# 两个方向接近反向时 slerp 会经过零向量，必须保护
	if dir.length() < 0.05:
		dir = aim if w > 0.5 else carry
	if dir.length() < 0.05:
		dir = f
	dir = dir.normalized()
	_aim_dir = dir
	var z := -dir
	var x := Vector3.UP.cross(z)
	if x.length() < 0.001:
		x = right
	x = x.normalized()
	var y := z.cross(x).normalized()
	var b := Basis(x, y, z)
	var butt := shoulder + Vector3(0, -0.04, 0) - right * 0.05 + f * 0.06
	var origin := butt - b * RIFLE_BUTT
	rifle.global_transform = Transform3D(b, origin)
	_ik_arm("mixamorig_RightArm", "mixamorig_RightForeArm", "mixamorig_RightHand", origin + b * RIFLE_GRIP, Vector3(0, -1, 0) + right * 0.7)
	_ik_arm("mixamorig_LeftArm", "mixamorig_LeftForeArm", "mixamorig_LeftHand", origin + b * RIFLE_FORE, Vector3(0, -1, 0) - right * 0.5)

# ---------------------------------------------------------------- 死亡

func _die(dir: Vector3, pos: Vector3, part: String) -> void:
	alive = false
	state = State.DEAD
	remove_from_group("enemies")
	collision_layer = 0
	collision_mask = 0
	velocity = Vector3.ZERO
	_flash.visible = false
	if anim != null:
		anim.stop()
		anim.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	if model != null:
		model.rotation.x = 0.0
	_start_ragdoll(dir, pos, part)
	_drop_rifle(dir)
	_pool_decal = Decal.new()
	_pool_decal.texture_albedo = mats.fx_tex("blood_pool.png")
	_pool_decal.size = Vector3(0.05, 0.3, 0.05)
	_pool_decal.cull_mask = 1
	get_parent().add_child(_pool_decal)
	_pool_decal.global_position = Vector3(global_position.x, 0.02, global_position.z)
	died.emit(self)

const RAG_NAMES := [
	"mixamorig_Hips", "mixamorig_Spine2", "mixamorig_Head",
	"mixamorig_LeftForeArm", "mixamorig_LeftHand", "mixamorig_RightForeArm", "mixamorig_RightHand",
	"mixamorig_LeftLeg", "mixamorig_LeftFoot", "mixamorig_RightLeg", "mixamorig_RightFoot",
	"mixamorig_LeftArm", "mixamorig_RightArm", "mixamorig_LeftUpLeg", "mixamorig_RightUpLeg",
]
const RAG_RADIUS := [0.13, 0.15, 0.11, 0.06, 0.05, 0.06, 0.05, 0.08, 0.07, 0.08, 0.07, 0.08, 0.08, 0.1, 0.1]
const RAG_LINKS := [
	[0, 1], [1, 2], [1, 11], [1, 12], [11, 12], [11, 3], [3, 4], [12, 5], [5, 6],
	[0, 13], [0, 14], [13, 14], [13, 7], [7, 8], [14, 9], [9, 10],
	[13, 11], [14, 12], [2, 11], [2, 12], [1, 13], [1, 14],
]
## 只限制最小距离的约束：[i, j, 初始距离的比例]，防止关节完全折叠
const RAG_MIN := [
	[4, 11, 0.3], [6, 12, 0.3], [8, 13, 0.45], [10, 14, 0.45], [7, 9, 0.14], [8, 10, 0.14], [2, 0, 0.55], [3, 5, 0.3], [4, 6, 0.1],
]

## Verlet 布娃娃：世界坐标粒子 + 距离约束，不依赖骨架缩放
func _start_ragdoll(dir: Vector3, pos: Vector3, part: String) -> void:
	_rag.clear()
	_rag_links.clear()
	var h := 1.0 / 60.0
	var base_v := dir * 1.2 + Vector3(0.0, 0.3, 0.0)
	var neck := _gpos("mixamorig_Neck").origin
	for i in range(RAG_NAMES.size()):
		var p := _gpos(RAG_NAMES[i]).origin
		if RAG_NAMES[i] == "mixamorig_Head":
			p += (p - neck).normalized() * 0.09
		var v := base_v
		if part == "head" and RAG_NAMES[i] == "mixamorig_Head":
			v += dir * 4.0
		elif part == "limb" and (i == 7 or i == 9):
			v += dir * 3.0
		elif i <= 1:
			v += dir * 2.2
		_rag.append({"p": p, "o": p - v * h, "r": RAG_RADIUS[i]})
	for l in RAG_LINKS:
		var pa: Vector3 = _rag[l[0]]["p"]
		var pb: Vector3 = _rag[l[1]]["p"]
		_rag_links.append([l[0], l[1], pa.distance_to(pb), false])
	for m in RAG_MIN:
		var pc: Vector3 = _rag[m[0]]["p"]
		var pd: Vector3 = _rag[m[1]]["p"]
		_rag_links.append([m[0], m[1], pc.distance_to(pd) * m[2], true])
	_rag_active = true
	_rag_acc = 0.0

func _rag_step(h: float) -> void:
	for p in _rag:
		var cur: Vector3 = p["p"]
		var v: Vector3 = (cur - (p["o"] as Vector3)) * 0.988
		p["o"] = cur
		p["p"] = cur + v + Vector3(0.0, -9.8, 0.0) * h * h
	for it in range(10):
		for c in _rag_links:
			var a: Dictionary = _rag[c[0]]
			var b: Dictionary = _rag[c[1]]
			var pa: Vector3 = a["p"]
			var pb: Vector3 = b["p"]
			var d := pb - pa
			var ln := d.length()
			if ln < 0.0001:
				continue
			var target: float = c[2]
			if c[3] and ln >= target:
				continue
			var diff := (ln - target) / ln * 0.5
			a["p"] = pa + d * diff
			b["p"] = pb - d * diff
		for p in _rag:
			var pp: Vector3 = p["p"]
			var oo: Vector3 = p["o"]
			var r: float = p["r"]
			if pp.y < r:
				pp.y = r
				oo.x = lerpf(oo.x, pp.x, 0.3)
				oo.z = lerpf(oo.z, pp.z, 0.3)
			pp.x = clampf(pp.x, -23.75, 23.75)
			pp.z = clampf(pp.z, -14.75, 14.75)
			p["p"] = pp
			p["o"] = oo

## 让骨骼 bn 绕自身原点转到"子骨骼 cn 指向 target"（target 在骨架空间）
func _aim_bone(bn: String, cn: String, target: Vector3) -> void:
	var ib: int = bone[bn]
	var ic: int = bone[cn]
	var g := _gpose(ib)
	var c := _gpose(ic).origin
	var from := c - g.origin
	var to := target - g.origin
	if from.length() < 0.0001 or to.length() < 0.0001:
		return
	_rotate_bone(ib, Quaternion(from.normalized(), to.normalized()))

func _rag_apply() -> void:
	var inv := skeleton.global_transform.affine_inverse()
	var pts: Array[Vector3] = []
	for i in range(_rag.size()):
		pts.append(inv * (_rag[i]["p"] as Vector3))
	var ih: int = bone["mixamorig_Hips"]
	_set_bone_origin(ih, pts[0])
	var g := _gpose(ih)
	var cur_up := _gpose(bone["mixamorig_Spine2"]).origin - g.origin
	var new_up := pts[1] - pts[0]
	if cur_up.length() > 0.0001 and new_up.length() > 0.0001:
		_rotate_bone(ih, Quaternion(cur_up.normalized(), new_up.normalized()))
	_aim_bone("mixamorig_Neck", "mixamorig_Head", pts[2])
	_aim_bone("mixamorig_LeftArm", "mixamorig_LeftForeArm", pts[3])
	_aim_bone("mixamorig_LeftForeArm", "mixamorig_LeftHand", pts[4])
	_aim_bone("mixamorig_RightArm", "mixamorig_RightForeArm", pts[5])
	_aim_bone("mixamorig_RightForeArm", "mixamorig_RightHand", pts[6])
	_aim_bone("mixamorig_LeftUpLeg", "mixamorig_LeftLeg", pts[7])
	_aim_bone("mixamorig_LeftLeg", "mixamorig_LeftFoot", pts[8])
	_aim_bone("mixamorig_RightUpLeg", "mixamorig_RightLeg", pts[9])
	_aim_bone("mixamorig_RightLeg", "mixamorig_RightFoot", pts[10])

func _drop_rifle(dir: Vector3) -> void:
	var rb := RigidBody3D.new()
	rb.collision_layer = Cfg.COL.debris
	rb.collision_mask = Cfg.COL.world
	rb.mass = 3.0
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = Vector3(0.06, 0.14, 0.8)
	cs.shape = bs
	cs.position = Vector3(0, -0.05, -0.14)
	rb.add_child(cs)
	get_parent().add_child(rb)
	rb.global_transform = rifle.global_transform
	remove_child(rifle)
	rb.add_child(rifle)
	rifle.transform = Transform3D.IDENTITY
	rb.apply_central_impulse(dir * 2.0 + Vector3(0, 1.5, 0))
	rb.angular_velocity = Vector3(_rng.randf_range(-3, 3), _rng.randf_range(-3, 3), _rng.randf_range(-3, 3))
