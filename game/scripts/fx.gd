extends Node3D
## 特效：曳光、弹着（火花/碎屑/尘土/弹孔）、血雾、抛壳

const Cfg := preload("res://scripts/game_config.gd")

var mats
var _tracers: Array = []
var _decals: Array = []
var _rng := RandomNumberGenerator.new()
const MAX_DECALS := 40
var decals_enabled := true

func _ready() -> void:
	_rng.randomize()
	if not OS.get_cmdline_user_args().has("--nopre"):
		_prewarm()

func _process(dt: float) -> void:
	var keep: Array = []
	for t in _tracers:
		var node: MeshInstance3D = t["node"]
		t["t"] += dt
		var k: float = t["t"] / t["dur"]
		if k >= 1.0:
			node.queue_free()
			continue
		var head: Vector3 = t["from"] + t["dir"] * t["len"] * minf(t["t"] * t["speed"] / t["len"], 1.0)
		var tail: Vector3 = head - t["dir"] * minf(t["seg"], t["len"] * k + 0.5)
		node.global_position = (head + tail) * 0.5
		node.look_at(head, Vector3.UP if absf(t["dir"].y) < 0.99 else Vector3.RIGHT)
		keep.append(t)
	_tracers = keep

## dim: 亮度系数（消音枪的曳光更暗更细）
func tracer(from: Vector3, to: Vector3, dim: float = 1.0) -> void:
	var d := to - from
	var length := d.length()
	if length < 2.0:
		return
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.012, 0.012, 1.0)
	mi.mesh = bm
	mi.material_override = mats.additive("spark.png", Color(1.0 * dim, 0.75 * dim, 0.4 * dim), 1.0)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	mi.scale = Vector3(1.0, 1.0, 1.8 + 1.4 * dim)
	var dir := d / length
	_tracers.append({"node": mi, "from": from + dir * 1.2, "dir": dir, "len": length - 1.2, "seg": 3.2, "speed": 320.0, "t": 0.0, "dur": (length - 1.2) / 320.0 + 0.02})

func _basis_y(dir: Vector3) -> Basis:
	var y := dir.normalized()
	var x := y.cross(Vector3.FORWARD)
	if x.length() < 0.001:
		x = y.cross(Vector3.RIGHT)
	x = x.normalized()
	var z := x.cross(y).normalized()
	return Basis(x, y, z)

func decal(pos: Vector3, normal: Vector3, tex: String, size: float, color: Color = Color.WHITE) -> void:
	if not decals_enabled:
		return
	var d := Decal.new()
	d.texture_albedo = mats.fx_tex(tex)
	d.modulate = color
	d.size = Vector3(size, 0.25, size)
	d.cull_mask = 1
	d.upper_fade = 0.2
	d.lower_fade = 0.2
	d.normal_fade = 0.3
	add_child(d)
	var b := _basis_y(normal) * Basis(Vector3.UP, _rng.randf() * TAU)
	d.global_transform = Transform3D(b, pos)
	_decals.append(d)
	if _decals.size() > MAX_DECALS:
		var old: Decal = _decals.pop_front()
		if is_instance_valid(old):
			old.queue_free()

func _burst(pos: Vector3, normal: Vector3, tex: String, color: Color, additive: bool, amount: int, lifetime: float, speed_min: float, speed_max: float, spread: float, gravity: float, size_min: float, size_max: float, grow: float = 1.0, drag: float = 0.0) -> void:
	var p := CPUParticles3D.new()
	p.one_shot = true
	p.explosiveness = 0.95
	p.amount = amount
	p.lifetime = lifetime
	p.local_coords = false
	p.direction = normal
	p.spread = spread
	p.initial_velocity_min = speed_min
	p.initial_velocity_max = speed_max
	p.gravity = Vector3(0, gravity, 0)
	p.damping_min = drag
	p.damping_max = drag
	p.scale_amount_min = size_min
	p.scale_amount_max = size_max
	p.scale_amount_curve = _curve_for(grow)
	p.color_ramp = _shared_grad()
	p.mesh = _shared_quad()
	var m: StandardMaterial3D
	if additive:
		m = mats.additive(tex, color)
	else:
		m = mats.alpha_unshaded(tex, color)
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.billboard_keep_scale = true
	p.material_override = m
	add_child(p)
	p.global_position = pos
	p.emitting = true
	get_tree().create_timer(lifetime + 0.4).timeout.connect(p.queue_free)

func impact(pos: Vector3, normal: Vector3, surface: String) -> void:
	var p := pos + normal * 0.02
	if surface == "metal":
		_burst(p, normal, "spark.png", Color(1.0, 0.8, 0.45), true, 14, 0.3, 3.0, 9.0, 55.0, -9.8, 0.012, 0.03, 0.3)
		_burst(p, normal, "smoke.png", Color(0.5, 0.5, 0.5, 0.5), false, 3, 0.5, 0.3, 0.9, 30.0, -0.3, 0.06, 0.12, 2.5, 1.5)
		decal(pos, normal, "bullet_hole.png", 0.07)
	elif surface == "wood":
		_burst(p, normal, "smoke.png", Color(0.62, 0.5, 0.36, 0.75), false, 6, 0.7, 0.5, 2.2, 35.0, -0.6, 0.08, 0.16, 3.0, 2.0)
		_burst(p, normal, "spark.png", Color(0.55, 0.42, 0.25), false, 10, 0.5, 1.5, 5.0, 50.0, -9.8, 0.01, 0.025, 1.0)
		decal(pos, normal, "bullet_hole.png", 0.09)
	elif surface == "soft":
		_burst(p, normal, "smoke.png", Color(0.4, 0.4, 0.4, 0.6), false, 5, 0.6, 0.4, 1.6, 40.0, -0.4, 0.07, 0.14, 2.5, 2.0)
		decal(pos, normal, "bullet_hole.png", 0.06)
	else:
		_burst(p, normal, "smoke.png", Color(0.72, 0.7, 0.66, 0.8), false, 8, 0.9, 0.5, 2.6, 40.0, -0.5, 0.1, 0.2, 3.5, 2.2)
		_burst(p, normal, "spark.png", Color(0.5, 0.48, 0.45), false, 10, 0.6, 1.5, 6.0, 55.0, -9.8, 0.012, 0.03, 1.0)
		if _rng.randf() < 0.35:
			_burst(p, normal, "spark.png", Color(1.0, 0.8, 0.45), true, 6, 0.2, 3.0, 8.0, 40.0, -9.8, 0.01, 0.02, 0.3)
		decal(pos, normal, "bullet_hole.png", _rng.randf_range(0.1, 0.15))

## 消音器枪口的一缕烟
func muzzle_smoke(pos: Vector3, dir: Vector3) -> void:
	_burst(pos, dir, "smoke.png", Color(0.72, 0.7, 0.66, 0.42), false, 4, 0.55, 0.4, 1.5, 28.0, -0.2, 0.03, 0.07, 2.2, 1.6)

func blood(pos: Vector3, dir: Vector3) -> void:
	_burst(pos, -dir, "blood.png", Color(1, 1, 1, 0.95), false, 10, 0.45, 1.0, 4.0, 40.0, -5.0, 0.05, 0.12, 2.0, 1.0)
	_burst(pos, dir, "blood.png", Color(1, 1, 1, 0.85), false, 6, 0.4, 1.5, 4.5, 25.0, -5.0, 0.04, 0.09, 2.0, 1.0)
	# 身后的墙/地面溅血
	var space := get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(pos, pos + dir * 2.2 + Vector3(0, -0.3, 0), Cfg.COL.world)
	var hit := space.intersect_ray(q)
	if not hit.is_empty():
		decal(hit.position, hit.normal, "blood.png", _rng.randf_range(0.25, 0.5), Color(0.9, 0.9, 0.9))

func shell(pos: Vector3, right: Vector3, up: Vector3, fwd: Vector3) -> void:
	var rb := RigidBody3D.new()
	rb.collision_layer = Cfg.COL.debris
	rb.collision_mask = Cfg.COL.world
	rb.mass = 0.02
	rb.contact_monitor = true
	rb.max_contacts_reported = 1
	var cs := CollisionShape3D.new()
	var cyl := CylinderShape3D.new()
	cyl.radius = 0.006
	cyl.height = 0.03
	cs.shape = cyl
	rb.add_child(cs)
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 0.006
	cm.bottom_radius = 0.006
	cm.height = 0.03
	cm.radial_segments = 8
	mi.mesh = cm
	mi.material_override = mats.flat(Color(0.85, 0.62, 0.24), 0.28, 1.0, "brass")
	rb.add_child(mi)
	add_child(rb)
	rb.global_position = pos
	rb.linear_velocity = (right * _rng.randf_range(1.6, 2.6) + up * _rng.randf_range(1.2, 2.2) + fwd * _rng.randf_range(-0.6, 0.3)) + (pos - get_viewport().get_camera_3d().global_position) * 0.0
	rb.angular_velocity = Vector3(_rng.randf_range(-20, 20), _rng.randf_range(-20, 20), _rng.randf_range(-20, 20))
	var played := [false]
	rb.body_entered.connect(func(_b):
		if not played[0]:
			played[0] = true
			var a := get_node_or_null("/root/Main")
			if a != null and a.get("audio") != null:
				a.audio.play_at("shell", rb.global_position, -20.0, 1.0, 12.0))
	get_tree().create_timer(4.0).timeout.connect(rb.queue_free)


## 共享资源：每次弹着都新建 Curve/Gradient/QuadMesh 会持续制造垃圾
static var _quad: QuadMesh
static var _grad: Gradient
static var _curves: Dictionary = {}

static func _shared_quad() -> QuadMesh:
	if _quad == null:
		var q := QuadMesh.new()
		q.size = Vector2(1, 1)
		_quad = q
	return _quad

static func _shared_grad() -> Gradient:
	if _grad == null:
		var g := Gradient.new()
		g.set_color(0, Color(1.0, 1.0, 1.0, 1.0))
		g.set_color(1, Color(1.0, 1.0, 1.0, 0.0))
		_grad = g
	return _grad

static func _curve_for(grow: float) -> Curve:
	if _curves.has(grow):
		return _curves[grow]
	var c := Curve.new()
	c.add_point(Vector2(0.0, 1.0))
	c.add_point(Vector2(1.0, grow))
	_curves[grow] = c
	return c

## 预热特效材质：着色器是第一次真正画出来时才编译的，
## 不预热的话第一枪会明显卡一下。用 16x16 离屏视口渲染一遍，画面上看不出来。
func _prewarm() -> void:
	var specs := [
		["spark.png", Color(1.0, 0.8, 0.45), true, true],
		["spark.png", Color(1.0, 0.75, 0.4), true, false],
		["spark.png", Color(0.45, 0.3375, 0.18), true, false],
		["smoke.png", Color(0.5, 0.5, 0.5, 0.5), false, true],
		["smoke.png", Color(0.62, 0.5, 0.36, 0.75), false, true],
		["smoke.png", Color(0.4, 0.4, 0.4, 0.6), false, true],
		["smoke.png", Color(0.72, 0.7, 0.66, 0.8), false, true],
		["smoke.png", Color(0.72, 0.7, 0.66, 0.42), false, true],
		["spark.png", Color(0.55, 0.42, 0.25), false, true],
		["spark.png", Color(0.5, 0.48, 0.45), false, true],
		["blood.png", Color(1, 1, 1, 0.95), false, true],
		["blood.png", Color(1, 1, 1, 0.85), false, true],
	]
	var vp := SubViewport.new()
	vp.size = Vector2i(16, 16)
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	vp.transparent_bg = true
	var cam := Camera3D.new()
	vp.add_child(cam)
	for s in specs:
		var mi := MeshInstance3D.new()
		var q := QuadMesh.new()
		q.size = Vector2(0.4, 0.4)
		mi.mesh = q
		mi.position = Vector3(0, 0, -1.0)
		var fname: String = s[0]
		var col: Color = s[1]
		var is_add: bool = s[2]
		var bill: bool = s[3]
		var m: StandardMaterial3D
		if is_add:
			m = mats.additive(fname, col)
		else:
			m = mats.alpha_unshaded(fname, col)
		if bill:
			m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
			m.billboard_keep_scale = true
		mi.material_override = m
		vp.add_child(mi)
	cam.current = true
	add_child(vp)
	get_tree().create_timer(1.0).timeout.connect(vp.queue_free)