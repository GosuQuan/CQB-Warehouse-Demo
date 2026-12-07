extends Node3D
## 第一人称步枪 + 手臂（程序化建模与动画）
## 整个节点挂在相机下并按 VM_SCALE 缩小：透视投影对"绕相机原点的等比缩放"不变，
## 这样枪模永远不会被墙穿模，也不需要改深度。

const VM_SCALE := 0.25

var mats
var player
var gun: Node3D
var muzzle: Node3D
var suppressor: Node3D
var eject: Node3D
var mag: Node3D
var left_arm: Node3D
var flash_root: Node3D
var flash_light: OmniLight3D

var _kick := 0.0
var _kick_side := 0.0
var _sway := Vector2.ZERO
var _ads := 0.0
var _sprint := 0.0
var _air := 0.0
var _reload_p := -1.0
var _inspecting := false
var _inspect_t := 0.0
var _flash_t := 0.0
var _time := 0.0
var _land := 0.0

const HIP_POS := Vector3(0.105, -0.142, -0.275)
const HIP_ROT := Vector3(0.0, 2.2, -2.0)
const ADS_POS := Vector3(0.0, -0.0935, -0.29)
const INSPECT_POS := Vector3(0.030, -0.060, -0.36)
const INSPECT_ROT := Vector3(3.0, -32.0, 10.0)
const INSPECT_TIME := 2.8
const SPRINT_POS := Vector3(0.07, -0.17, -0.2)
const SPRINT_ROT := Vector3(-16.0, 38.0, 8.0)

## simple=true：给敌人用的简化版（无手臂、无枪口焰、无导轨齿，真实尺寸）
func build(mats_lib, simple: bool = false) -> void:
	mats = mats_lib
	scale = Vector3.ONE * (1.0 if simple else VM_SCALE)
	gun = Node3D.new()
	gun.name = "Gun"
	add_child(gun)
	_build_rifle(simple)
	if not simple:
		_build_arms()
		_build_flash()

# ---------------------------------------------------------------- 几何工具

func _basis_y(dir: Vector3) -> Basis:
	var y := dir.normalized()
	var x := y.cross(Vector3.FORWARD)
	if x.length() < 0.001:
		x = y.cross(Vector3.RIGHT)
	x = x.normalized()
	var z := x.cross(y).normalized()
	return Basis(x, y, z)

func _b(pos: Vector3, size: Vector3, mat: Material, rot_deg: Vector3 = Vector3.ZERO, parent: Node3D = null) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = mat
	mi.position = pos
	mi.rotation_degrees = rot_deg
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	(parent if parent != null else gun).add_child(mi)
	return mi

func _c(a: Vector3, b: Vector3, r: float, mat: Material, parent: Node3D = null, segments: int = 16, r2: float = -1.0, twist_deg: float = 0.0) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.bottom_radius = r
	cm.top_radius = r if r2 < 0.0 else r2
	cm.height = a.distance_to(b)
	cm.radial_segments = segments
	cm.rings = 1
	mi.mesh = cm
	mi.material_override = mat
	mi.transform = Transform3D(_basis_y(b - a) * Basis(Vector3.UP, deg_to_rad(twist_deg)), (a + b) * 0.5)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	(parent if parent != null else gun).add_child(mi)
	return mi

func _cap(a: Vector3, b: Vector3, r: float, mat: Material, parent: Node3D = null) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var cm := CapsuleMesh.new()
	cm.radius = r
	cm.height = a.distance_to(b) + r * 2.0
	cm.radial_segments = 12
	cm.rings = 4
	mi.mesh = cm
	mi.material_override = mat
	mi.transform = Transform3D(_basis_y(b - a), (a + b) * 0.5)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	(parent if parent != null else gun).add_child(mi)
	return mi

# ---------------------------------------------------------------- 步枪

func _build_rifle(simple: bool = false) -> void:
	## 枪体：瓦罗兰特"幻灵"风格——深灰绿枪身 + 哑光黑聚合物护木/枪托 + 棱角机匣与全息镜
	var metal: Material = mats.gun_metal(Color(0.098, 0.106, 0.100), 0.36, 0.88, 0.1)
	var metal_dark: Material = mats.gun_metal(Color(0.038, 0.040, 0.042), 0.44, 0.74, 0.1)
	var poly: Material = mats.gun_metal(Color(0.135, 0.143, 0.133), 0.58, 0.0, 0.08)
	var accent: Material = mats.gun_metal(Color(0.50, 0.43, 0.24), 0.52, 0.05, 0.08)
	var lens := StandardMaterial3D.new()
	lens.albedo_color = Color(0.55, 0.75, 0.85, 0.07)
	lens.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	lens.roughness = 0.05
	lens.metallic = 0.4

	# ---- 上机匣：主块 + 抬高的平顶 + 后段，做出棱角分明的轮廓
	_b(Vector3(0, 0.008, -0.025), Vector3(0.050, 0.064, 0.215), metal)
	_b(Vector3(0, 0.048, -0.050), Vector3(0.036, 0.022, 0.160), metal)
	_b(Vector3(0, 0.012, 0.095), Vector3(0.046, 0.058, 0.048), metal)
	# 上导轨 + 齿
	_b(Vector3(0, 0.062, -0.060), Vector3(0.028, 0.010, 0.300), metal_dark)
	if not simple:
		var z := -0.20
		while z < 0.07:
			_b(Vector3(0, 0.0685, z), Vector3(0.027, 0.004, 0.005), metal_dark)
			z += 0.009
	# ---- 下机匣与弹匣井
	_b(Vector3(0, -0.048, -0.035), Vector3(0.044, 0.048, 0.150), metal)
	_b(Vector3(0, -0.070, -0.038), Vector3(0.038, 0.028, 0.092), poly)
	# ---- 护木：八角带筋（幻灵标志性的棱面护木）
	_c(Vector3(0, -0.004, -0.155), Vector3(0, -0.004, -0.435), 0.031, poly, null, 8, -1.0, 22.5)
	if not simple:
		for i in range(7):
			var hz := -0.185 - i * 0.038
			_b(Vector3(0, 0.026, hz), Vector3(0.036, 0.010, 0.014), metal_dark)
		_b(Vector3(0, 0.030, -0.295), Vector3(0.038, 0.004, 0.110), accent)
		_b(Vector3(0.030, 0.002, -0.295), Vector3(0.004, 0.020, 0.110), accent)
		_b(Vector3(-0.030, 0.002, -0.295), Vector3(0.004, 0.020, 0.110), accent)
	else:
		for i in range(3):
			var hz2 := -0.21 - i * 0.07
			_b(Vector3(0, 0.026, hz2), Vector3(0.036, 0.010, 0.016), metal_dark)
	# ---- 枪管、导气箍、消焰器
	_c(Vector3(0, -0.002, -0.435), Vector3(0, -0.002, -0.585), 0.0095, metal_dark)
	_b(Vector3(0, 0.014, -0.472), Vector3(0.024, 0.034, 0.032), metal)
	_b(Vector3(0, 0.034, -0.474), Vector3(0.006, 0.022, 0.009), metal_dark)
	_c(Vector3(0, -0.002, -0.585), Vector3(0, -0.002, -0.634), 0.0135, metal_dark, null, 12)
	_c(Vector3(0, -0.002, -0.634), Vector3(0, -0.002, -0.640), 0.0090, mats.flat(Color(0.01, 0.01, 0.01), 0.9, 0.0), null, 10)
	if not simple:
		# 消音器：连接环 + 筒身 + 端盖 + 两道刻槽（挂在一个节点下，方便整组拆装）
		suppressor = Node3D.new()
		suppressor.name = "Suppressor"
		gun.add_child(suppressor)
		_c(Vector3(0, -0.002, -0.60), Vector3(0, -0.002, -0.636), 0.0228, metal_dark, suppressor, 16)
		_c(Vector3(0, -0.002, -0.630), Vector3(0, -0.002, -0.756), 0.0198, metal_dark, suppressor, 20)
		_c(Vector3(0, -0.002, -0.756), Vector3(0, -0.002, -0.778), 0.0218, metal, suppressor, 20)
		_c(Vector3(0, -0.002, -0.668), Vector3(0, -0.002, -0.674), 0.0208, metal, suppressor, 20)
		_c(Vector3(0, -0.002, -0.716), Vector3(0, -0.002, -0.722), 0.0208, metal, suppressor, 20)
	# ---- 握把、扳机护圈、扳机
	_b(Vector3(0, -0.108, 0.068), Vector3(0.032, 0.108, 0.046), poly, Vector3(16, 0, 0))
	_b(Vector3(0, -0.163, 0.086), Vector3(0.034, 0.008, 0.050), metal_dark, Vector3(16, 0, 0))
	_b(Vector3(0, -0.080, 0.010), Vector3(0.013, 0.007, 0.070), metal_dark)
	_b(Vector3(0, -0.068, 0.014), Vector3(0.007, 0.024, 0.009), metal_dark, Vector3(-15, 0, 0))
	# ---- 枪托：骨架式，上下两块中间镂空
	_c(Vector3(0, 0.004, 0.115), Vector3(0, 0.004, 0.235), 0.017, metal_dark)
	_b(Vector3(0, 0.008, 0.265), Vector3(0.040, 0.022, 0.115), poly)
	_b(Vector3(0, -0.050, 0.265), Vector3(0.040, 0.020, 0.115), poly)
	_b(Vector3(0, 0.040, 0.252), Vector3(0.034, 0.014, 0.092), metal_dark)
	_b(Vector3(0, -0.030, 0.345), Vector3(0.044, 0.118, 0.020), poly)
	# ---- 前置拉机柄、抛壳窗、保险
	_b(Vector3(0, 0.030, -0.130), Vector3(0.040, 0.012, 0.046), metal_dark)
	_b(Vector3(0, 0.030, -0.152), Vector3(0.048, 0.014, 0.012), metal)
	_b(Vector3(0.0265, 0.020, -0.005), Vector3(0.004, 0.028, 0.070), mats.flat(Color(0.015, 0.015, 0.015), 0.6, 0.25))
	_b(Vector3(0.028, 0.002, 0.038), Vector3(0.006, 0.016, 0.022), metal)
	# ---- 弹匣（两段，带弧度）
	mag = Node3D.new()
	mag.name = "Mag"
	gun.add_child(mag)
	_b(Vector3(0, -0.138, -0.062), Vector3(0.028, 0.092, 0.060), poly, Vector3(-5, 0, 0), mag)
	_b(Vector3(0, -0.214, -0.072), Vector3(0.028, 0.092, 0.060), poly, Vector3(-14, 0, 0), mag)
	_b(Vector3(0, -0.260, -0.084), Vector3(0.032, 0.008, 0.064), accent, Vector3(-14, 0, 0), mag)
	# ---- 全息瞄具：外张的棱角护罩
	_b(Vector3(0, 0.074, -0.030), Vector3(0.038, 0.016, 0.064), metal_dark)
	for sx in [-1.0, 1.0]:
		_b(Vector3(sx * 0.020, 0.100, -0.030), Vector3(0.006, 0.052, 0.056), metal_dark, Vector3(0, 0, sx * 9.0))
	_b(Vector3(0, 0.124, -0.030), Vector3(0.048, 0.008, 0.058), metal_dark)
	var glass := MeshInstance3D.new()
	var gq := QuadMesh.new()
	gq.size = Vector2(0.036, 0.046)
	glass.mesh = gq
	glass.material_override = lens
	glass.position = Vector3(0, 0.098, -0.030)
	glass.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	gun.add_child(glass)
	var ret := MeshInstance3D.new()
	var rq := QuadMesh.new()
	rq.size = Vector2(0.016, 0.016)
	ret.mesh = rq
	var rm := StandardMaterial3D.new()
	rm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	rm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	rm.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	rm.albedo_texture = mats.fx_tex("reticle.png")
	rm.albedo_color = Color(1.0, 0.25, 0.2)
	rm.emission_enabled = true
	rm.emission = Color(1.0, 0.15, 0.1)
	rm.emission_energy_multiplier = 3.0
	ret.material_override = rm
	ret.position = Vector3(0, 0.098, -0.028)
	ret.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	gun.add_child(ret)
	# ---- 侧挂战术灯
	_c(Vector3(0.042, -0.004, -0.300), Vector3(0.042, -0.004, -0.410), 0.0125, metal_dark, null, 12)
	_c(Vector3(0.042, -0.004, -0.410), Vector3(0.042, -0.004, -0.416), 0.0105, mats.flat(Color(0.9, 0.95, 1.0), 0.1, 0.2), null, 12)
	muzzle = Node3D.new()
	muzzle.name = "Muzzle"
	var muzzle_z: float = -0.772 if not simple else -0.64
	muzzle.position = Vector3(0, 0, muzzle_z)
	gun.add_child(muzzle)
	eject = Node3D.new()
	eject.name = "Eject"
	eject.position = Vector3(0.03, 0.012, -0.03)
	gun.add_child(eject)

# ---------------------------------------------------------------- 手臂

func _fabric(tex: String, tint: Color, uv_scale: float, rough: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	var t: Texture2D = mats.fx_tex(tex)
	if t != null:
		m.albedo_texture = t
	m.albedo_color = tint
	m.roughness = rough
	var n: Texture2D = mats.tex("denim_fabric_05", "nor_gl")
	if n != null:
		m.normal_enabled = true
		m.normal_texture = n
		m.normal_scale = 0.8
	m.uv1_triplanar = true
	m.uv1_scale = Vector3.ONE * uv_scale
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	return m

func _build_arms() -> void:
	var sleeve := _fabric("camo.png", Color(0.9, 0.9, 0.9), 7.0, 0.92)
	var glove := _fabric("glove.png", Color(1, 1, 1), 14.0, 0.78)
	var knuckle: Material = mats.flat(Color(0.07, 0.07, 0.075), 0.55, 0.0)

	# 右手：握把
	var r := Node3D.new()
	r.name = "RightArm"
	gun.add_child(r)
	_b(Vector3(0.002, -0.1, 0.07), Vector3(0.05, 0.095, 0.08), glove, Vector3(18, 0, 0), r)
	for i in range(3):
		var fy := -0.075 - i * 0.022
		var fz := 0.036 + i * 0.006
		_cap(Vector3(-0.022, fy, fz), Vector3(0.022, fy, fz), 0.0115, glove, r)
	_cap(Vector3(0.02, -0.06, 0.05), Vector3(0.012, -0.058, 0.012), 0.0105, glove, r)
	_cap(Vector3(-0.024, -0.05, 0.085), Vector3(-0.024, -0.05, 0.03), 0.012, glove, r)
	_b(Vector3(0.0, -0.062, 0.105), Vector3(0.052, 0.03, 0.03), knuckle, Vector3(18, 0, 0), r)
	_cap(Vector3(0.012, -0.155, 0.105), Vector3(0.14, -0.31, 0.36), 0.043, sleeve, r)
	_cap(Vector3(0.012, -0.15, 0.1), Vector3(0.02, -0.165, 0.115), 0.046, glove, r)

	# 左手：托护木
	left_arm = Node3D.new()
	left_arm.name = "LeftArm"
	gun.add_child(left_arm)
	_b(Vector3(-0.004, -0.046, -0.285), Vector3(0.07, 0.03, 0.1), glove, Vector3(0, 0, 8), left_arm)
	for i in range(4):
		var fz := -0.325 + i * 0.024
		_cap(Vector3(0.033, -0.04, fz), Vector3(0.036, 0.012, fz), 0.0105, glove, left_arm)
	_cap(Vector3(-0.034, -0.035, -0.3), Vector3(-0.03, 0.012, -0.33), 0.012, glove, left_arm)
	_b(Vector3(0.0, -0.062, -0.25), Vector3(0.06, 0.022, 0.03), knuckle, Vector3(0, 0, 8), left_arm)
	_cap(Vector3(-0.02, -0.07, -0.22), Vector3(-0.2, -0.3, 0.22), 0.043, sleeve, left_arm)
	_cap(Vector3(-0.02, -0.07, -0.215), Vector3(-0.03, -0.08, -0.2), 0.046, glove, left_arm)

# ---------------------------------------------------------------- 枪口焰

func _build_flash() -> void:
	flash_root = Node3D.new()
	flash_root.name = "Flash"
	flash_root.visible = false
	muzzle.add_child(flash_root)
	var fm: Material = mats.additive("muzzle_flash.png", Color(1.0, 0.85, 0.6), 1.0)
	var front := MeshInstance3D.new()
	var q1 := QuadMesh.new()
	q1.size = Vector2(0.2, 0.2)
	front.mesh = q1
	front.material_override = fm
	front.position = Vector3(0, 0, -0.03)
	front.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	flash_root.add_child(front)
	for ang in [0.0, 90.0]:
		var side := MeshInstance3D.new()
		var q2 := QuadMesh.new()
		q2.size = Vector2(0.34, 0.13)
		side.mesh = q2
		side.material_override = fm
		side.transform = Transform3D(Basis(Vector3.FORWARD, deg_to_rad(ang)) * Basis(Vector3.RIGHT, deg_to_rad(90.0)), Vector3(0, 0, -0.16))
		side.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		flash_root.add_child(side)
	flash_light = OmniLight3D.new()
	flash_light.light_color = Color(1.0, 0.82, 0.55)
	flash_light.light_energy = 0.0
	flash_light.omni_range = 9.0
	flash_light.shadow_enabled = false
	muzzle.add_child(flash_light)

# ---------------------------------------------------------------- 动画接口

## 摘/装消音筒：装上时枪口在筒尾，摘掉时回到枪管消焰器口
func set_suppressor(on: bool) -> void:
	if suppressor != null:
		suppressor.visible = on
	muzzle.position.z = -0.772 if on else -0.640

func kick(strength: float = 1.0, suppressed: bool = false) -> void:
	_kick = minf(_kick + 0.5 * strength, 1.2)
	_kick_side = randf_range(-1.0, 1.0)
	if suppressed:
		# 装了消音器：没有枪口焰
		_flash_t = 0.0
		flash_root.visible = false
		flash_light.light_energy = 0.0
		return
	_flash_t = 0.05
	flash_root.visible = true
	flash_root.rotation.z = randf() * TAU
	flash_root.scale = Vector3.ONE * randf_range(0.8, 1.25) * (1.0 - _ads * 0.78)
	flash_light.light_energy = 3.5 * (1.0 - _ads * 0.65)

## 检视武器：枪身抬起并慢慢翻转
func start_inspect() -> void:
	_inspecting = true
	_inspect_t = 0.0

func stop_inspect() -> void:
	_inspecting = false
	_inspect_t = 0.0

func start_reload() -> void:
	_reload_p = 0.0

func set_reload_progress(p: float) -> void:
	_reload_p = p

func look_delta(dx: float, dy: float) -> void:
	_sway += Vector2(-dx, dy) * 0.00035
	_sway = _sway.limit_length(0.02)

func land(strength: float) -> void:
	_land = clampf(strength, 0.0, 1.0)

## 枪口在"真实比例世界"中的位置（抵消 VM_SCALE）
func muzzle_world() -> Vector3:
	var cam := get_parent() as Node3D
	var local := cam.global_transform.affine_inverse() * muzzle.global_position
	return cam.global_transform * (local / VM_SCALE)

func eject_world() -> Vector3:
	var cam := get_parent() as Node3D
	var local := cam.global_transform.affine_inverse() * eject.global_position
	return cam.global_transform * (local / VM_SCALE)

func _process(dt: float) -> void:
	_time += dt
	_kick = lerpf(_kick, 0.0, 1.0 - exp(-16.0 * dt))
	_sway = _sway.lerp(Vector2.ZERO, 1.0 - exp(-9.0 * dt))
	_land = lerpf(_land, 0.0, 1.0 - exp(-8.0 * dt))
	if _flash_t > 0.0:
		_flash_t -= dt
		if _flash_t <= 0.0:
			flash_root.visible = false
			flash_light.light_energy = 0.0

	var ads := 0.0
	var sprint := 0.0
	var bob_t := 0.0
	var bob_k := 0.0
	var speed_k := 0.0
	if player != null:
		ads = player.ads
		sprint = 1.0 if player.sprinting else 0.0
		bob_t = player.bob_t
		bob_k = player.bob_amount
		speed_k = clampf(player.get_speed_ratio(), 0.0, 1.5)
	_sprint = lerpf(_sprint, sprint, 1.0 - exp(-9.0 * dt))
	_ads = ads
	var calm := 1.0 - ads * 0.82

	var pos := HIP_POS.lerp(ADS_POS, smoothstep(0.0, 1.0, ads))
	var rot := HIP_ROT * (1.0 - smoothstep(0.0, 1.0, ads))
	pos = pos.lerp(SPRINT_POS, _sprint)
	rot = rot.lerp(SPRINT_ROT, _sprint)

	# 行走晃动（8 字形）、呼吸、后坐、落地
	pos.x += cos(bob_t) * 0.006 * bob_k * speed_k * calm
	pos.y += -absf(sin(bob_t)) * 0.007 * bob_k * speed_k * calm
	pos.y += sin(_time * 1.7) * 0.0012 * calm
	rot.z += cos(bob_t) * 1.2 * bob_k * speed_k * calm
	pos.z += _kick * 0.034
	pos.y += _kick * 0.006
	rot.x += _kick * 2.6
	rot.z += _kick * _kick_side * 1.4
	rot.y += _kick * _kick_side * 0.5
	pos.y -= _land * 0.03
	rot.x -= _land * 3.0
	# 视角甩动滞后
	pos.x += _sway.x * calm
	pos.y += _sway.y * calm
	rot.y += _sway.x * 120.0 * calm
	rot.z += _sway.x * 220.0 * calm
	rot.x += _sway.y * 120.0 * calm

	# 换弹
	if _reload_p >= 0.0:
		var p := _reload_p
		var tilt := smoothstep(0.0, 0.14, p) * (1.0 - smoothstep(0.82, 1.0, p))
		rot.z += tilt * -32.0
		rot.x += tilt * 13.0
		rot.y += tilt * 9.0
		pos.y += tilt * 0.028
		pos.x -= tilt * 0.03
		var out := smoothstep(0.12, 0.3, p) * (1.0 - smoothstep(0.42, 0.6, p))
		mag.position = Vector3(0, -0.36 * out, 0.02 * out)
		var to_bolt := smoothstep(0.62, 0.74, p) * (1.0 - smoothstep(0.84, 0.96, p))
		left_arm.position = Vector3(0.0, -0.36 * out, 0.0) + Vector3(0.035, 0.075, 0.25) * to_bolt
		var tap := smoothstep(0.76, 0.8, p) * (1.0 - smoothstep(0.8, 0.88, p))
		pos.z += tap * 0.01
		rot.z += tap * 3.0
		if p >= 1.0:
			_reload_p = -1.0
			mag.position = Vector3.ZERO
			left_arm.position = Vector3.ZERO
	# 检视姿态：抬起并慢慢翻转，权重有进有出
	if _inspecting:
		_inspect_t += dt
		if _inspect_t >= INSPECT_TIME:
			_inspecting = false
	var insp := 0.0
	if _inspecting:
		var inn := smoothstep(0.0, 0.22, _inspect_t)
		var outw := 1.0 - smoothstep(INSPECT_TIME - 0.45, INSPECT_TIME, _inspect_t)
		insp = minf(inn, outw)
	if insp > 0.001:
		var sp := insp * (1.0 - ads) * (1.0 - _sprint)
		pos = pos.lerp(INSPECT_POS, sp)
		rot = rot.lerp(INSPECT_ROT, sp)
		rot.y += sin(_inspect_t * 1.5) * 20.0 * sp
		rot.x += sin(_inspect_t * 2.1) * 3.5 * sp
		pos.y += sin(_inspect_t * 1.6) * 0.004 * sp
	gun.position = pos
	gun.rotation_degrees = rot
