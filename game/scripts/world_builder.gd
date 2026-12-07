extends RefCounted
## 仓库场景程序化生成：几何 + 碰撞 + 寻路阻挡 + 掩体点

const Cfg := preload("res://scripts/game_config.gd")

var mats
var nav
var root: Node3D
var rng := RandomNumberGenerator.new()
var manifest: Dictionary = {}
var cover_points: Array = []       # [Vector3, 高度]
var spawn_points: Array = []       # {pos, patrol, yaw}
var flicker_lights: Array = []
var player_spawn := Vector3(-21.0, 0.05, 11.0)
var player_yaw_deg := -50.0

var WX: float
var WZ: float
var H: float
var LOW_H: float

func build(parent: Node3D, mats_lib, nav_grid) -> void:
	mats = mats_lib
	nav = nav_grid
	WX = Cfg.WORLD.size_x
	WZ = Cfg.WORLD.size_z
	H = Cfg.WORLD.height
	LOW_H = Cfg.WORLD.lower_wall_h
	rng.seed = 20261207
	root = Node3D.new()
	root.name = "World"
	parent.add_child(root)
	_load_manifest()
	nav.setup(WX, WZ, Cfg.WORLD.nav_cell)
	_build_shell()
	_build_structure()
	_build_racks()
	_build_containers()
	_build_office()
	_build_pallets()
	_build_props()
	_build_lights()
	_define_spawns()
	_finalize_cover()
	print("[world] 掩体点: ", cover_points.size(), "  敌人出生点: ", spawn_points.size())

func _load_manifest() -> void:
	var p := "res://assets/models/props/manifest.json"
	if FileAccess.file_exists(p):
		var txt := FileAccess.get_file_as_string(p)
		var d = JSON.parse_string(txt)
		if d is Dictionary:
			manifest = d

# ---------------------------------------------------------------- 基础构件

## layer: 碰撞层。默认 Cfg.COL.world（子弹也挡）；传 Cfg.COL.soft 表示只挡人不挡弹
func _box(pos: Vector3, size: Vector3, mat: Material, collide: bool = true, yaw_deg: float = 0.0, surface: String = "", layer: int = 0) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = mat
	mi.position = pos
	mi.rotation_degrees.y = yaw_deg
	root.add_child(mi)
	if collide:
		if layer == 0:
			layer = Cfg.COL.world
		var body := StaticBody3D.new()
		body.collision_layer = layer
		body.collision_mask = 0
		var cs := CollisionShape3D.new()
		var shape := BoxShape3D.new()
		shape.size = size
		cs.shape = shape
		body.add_child(cs)
		body.position = pos
		body.rotation_degrees.y = yaw_deg
		body.set_meta("surface", surface if surface != "" else "concrete")
		root.add_child(body)
	return mi

func _cyl(pos: Vector3, radius: float, height: float, mat: Material, collide: bool = true, segments: int = 20, surface: String = "metal") -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = radius
	cm.bottom_radius = radius
	cm.height = height
	cm.radial_segments = segments
	mi.mesh = cm
	mi.material_override = mat
	mi.position = pos
	root.add_child(mi)
	if collide:
		var body := StaticBody3D.new()
		body.collision_layer = Cfg.COL.world
		body.collision_mask = 0
		var cs := CollisionShape3D.new()
		var shape := CylinderShape3D.new()
		shape.radius = radius
		shape.height = height
		cs.shape = shape
		body.add_child(cs)
		body.position = pos
		body.set_meta("surface", surface)
		root.add_child(body)
	return mi

func _add_cover_rect(x: float, z: float, ex: float, ez: float, h: float) -> void:
	var off := 0.75
	var pts: Array[Vector3] = []
	for s in [-1.0, 1.0]:
		for t in [-0.5, 0.0, 0.5]:
			pts.append(Vector3(x + s * (ex + off), 0.0, z + t * ez * 2.0 * 0.9))
			pts.append(Vector3(x + t * ex * 2.0 * 0.9, 0.0, z + s * (ez + off)))
	for p in pts:
		if nav.is_free_world(p):
			cover_points.append([p, h])

func _auto_surface(id: String) -> String:
	var s := id.to_lower()
	if s.contains("barrel") or s.contains("tank") or s.contains("jerry") or s.contains("generator") or s.contains("tool") or s.contains("cart") or s.contains("rack") or s.contains("trash") or s.contains("power") or s.contains("utility") or s.contains("lamp") or s.contains("stool") or s.contains("desk"):
		return "metal"
	if s.contains("concrete") or s.contains("barrier"):
		return "concrete"
	if s.contains("tyre") or s.contains("plastic"):
		return "soft"
	return "wood"

func _auto_shape(id: String) -> String:
	var s := id.to_lower()
	if s.contains("barrel") or s.contains("tank") or s.contains("stool"):
		return "cyl"
	return "box"

## 开放式框架道具（货架/推车）：视觉上有明显缝隙，子弹应该能穿过去
func _is_open_frame(id: String) -> bool:
	var s := id.to_lower()
	return s.contains("shel") or s.contains("rack") or s.contains("cart")

## 放置 Poly Haven 道具（按清单 AABB 自动落地、居中）
func _prop(id: String, x: float, z: float, yaw_deg: float = 0.0, opts: Dictionary = {}) -> Node3D:
	var info: Dictionary = manifest.get(id, {})
	var path: String = info.get("file", "")
	if path == "" or not ResourceLoader.exists(path):
		return null
	var scene: PackedScene = load(path)
	var holder := Node3D.new()
	holder.name = id
	var sc: float = opts.get("scale", 1.0)
	holder.position = Vector3(x, opts.get("y", 0.0), z)
	holder.rotation_degrees.y = yaw_deg
	holder.scale = Vector3.ONE * sc
	root.add_child(holder)
	var mn: Array = info.get("aabb_min", [0.0, 0.0, 0.0])
	var mx: Array = info.get("aabb_max", [1.0, 1.0, 1.0])
	var inst := scene.instantiate() as Node3D
	inst.position = Vector3(-(mn[0] + mx[0]) * 0.5, -mn[1], -(mn[2] + mx[2]) * 0.5)
	holder.add_child(inst)
	var size := Vector3(mx[0] - mn[0], mx[1] - mn[1], mx[2] - mn[2])
	if opts.get("collide", true):
		var body := StaticBody3D.new()
		# 开放式框架只挡人不挡弹：玩家能看见缝隙，子弹就该打穿
		body.collision_layer = Cfg.COL.soft if opts.get("soft", _is_open_frame(id)) else Cfg.COL.world
		body.collision_mask = 0
		var cs := CollisionShape3D.new()
		if opts.get("shape", _auto_shape(id)) == "cyl":
			var cyl := CylinderShape3D.new()
			cyl.radius = maxf(size.x, size.z) * 0.5
			cyl.height = size.y
			cs.shape = cyl
		else:
			var bs := BoxShape3D.new()
			bs.size = size
			cs.shape = bs
		cs.position = Vector3(0.0, size.y * 0.5, 0.0)
		body.add_child(cs)
		body.set_meta("surface", opts.get("surface", _auto_surface(id)))
		holder.add_child(body)
	var a := deg_to_rad(yaw_deg)
	var fx := size.x * sc
	var fz := size.z * sc
	var ex := absf(cos(a)) * fx * 0.5 + absf(sin(a)) * fz * 0.5
	var ez := absf(sin(a)) * fx * 0.5 + absf(cos(a)) * fz * 0.5
	var h := size.y * sc
	if opts.get("nav", true):
		nav.block_rect(x, z, ex * 2.0, ez * 2.0, 0.3)
	if h >= 1.0 and opts.get("cover", true):
		_add_cover_rect(x, z, ex, ez, h)
	return holder

## 在一个点周围摆一簇道具
func _cluster(ids: Array, cx: float, cz: float, radius: float, n: int) -> void:
	for i in range(n):
		var id: String = ids[rng.randi() % ids.size()]
		var ang := rng.randf() * TAU
		var d := sqrt(rng.randf()) * radius
		var p := Vector3(cx + cos(ang) * d, 0.0, cz + sin(ang) * d)
		if not nav.is_free_world(p):
			continue
		_prop(id, p.x, p.z, rng.randf_range(0.0, 360.0))

# ---------------------------------------------------------------- 外壳

func _build_shell() -> void:
	var floor_m: Material = mats.pbr("concrete_floor_worn_001", 4.0, {"fallback": Color(0.36, 0.36, 0.35)})
	var wall_low: Material = mats.pbr("painted_concrete", 3.0, {"fallback": Color(0.55, 0.56, 0.54)})
	var wall_up: Material = mats.pbr("corrugated_iron_02", 2.6, {"fallback": Color(0.42, 0.45, 0.47)})
	var trim: Material = mats.painted_metal(Color(0.17, 0.18, 0.2), 1.2, 0.4, 1.2)
	var roof_m: Material = mats.pbr("rusty_corrugated_iron", 2.4, {"fallback": Color(0.33, 0.3, 0.28)})
	var shutter: Material = mats.pbr("painted_metal_shutter", 2.0, {"fallback": Color(0.45, 0.47, 0.5)})
	var t := Cfg.WORLD.wall_thick
	var hx := WX * 0.5
	var hz := WZ * 0.5

	# 地面
	_box(Vector3(0, -0.25, 0), Vector3(WX + 2.0, 0.5, WZ + 2.0), floor_m, true, 0.0, "concrete")

	# 四面墙：下部涂漆混凝土 + 上部波纹铁皮
	var up_h := H - LOW_H
	for s in [-1.0, 1.0]:
		# 东西墙
		_box(Vector3(s * (hx + t * 0.5), LOW_H * 0.5, 0), Vector3(t, LOW_H, WZ + t * 2.0), wall_low, false)
		_box(Vector3(s * (hx + t * 0.5), LOW_H + up_h * 0.5, 0), Vector3(t, up_h, WZ + t * 2.0), wall_up, false)
		_box(Vector3(s * (hx + 0.03), LOW_H, 0), Vector3(0.12, 0.18, WZ), trim, false)
		# 南北墙
		_box(Vector3(0, LOW_H * 0.5, s * (hz + t * 0.5)), Vector3(WX, LOW_H, t), wall_low, false)
		_box(Vector3(0, LOW_H + up_h * 0.5, s * (hz + t * 0.5)), Vector3(WX, up_h, t), wall_up, false)
		_box(Vector3(0, LOW_H, s * (hz + 0.03)), Vector3(WX, 0.18, 0.12), trim, false)
	# 墙体碰撞（整面）
	for s in [-1.0, 1.0]:
		_box(Vector3(s * (hx + t * 0.5), H * 0.5, 0), Vector3(t, H, WZ + t * 2.0), trim, true, 0.0, "concrete").visible = false
		_box(Vector3(0, H * 0.5, s * (hz + t * 0.5)), Vector3(WX, H, t), trim, true, 0.0, "concrete").visible = false

	# 屋顶：留三条天窗
	var sky_z0 := -3.25
	var sky_z1 := -0.75
	var sky_x := [-12.0, 0.0, 12.0]
	var sky_w := 5.0
	var ry := H + 0.12
	var rt := 0.24
	_box(Vector3(0, ry, (sky_z0 - hz) * 0.5), Vector3(WX + 1.0, rt, sky_z0 + hz), roof_m, true, 0.0, "metal")
	_box(Vector3(0, ry, (sky_z1 + hz) * 0.5), Vector3(WX + 1.0, rt, hz - sky_z1), roof_m, true, 0.0, "metal")
	var edges: Array[float] = [-hx]
	for sx in sky_x:
		edges.append(sx - sky_w * 0.5)
		edges.append(sx + sky_w * 0.5)
	edges.append(hx)
	for i in range(0, edges.size(), 2):
		var a: float = edges[i]
		var b: float = edges[i + 1]
		if b - a > 0.01:
			_box(Vector3((a + b) * 0.5, ry, (sky_z0 + sky_z1) * 0.5), Vector3(b - a, rt, sky_z1 - sky_z0), roof_m, true, 0.0, "metal")
	# 天窗框
	for sx in sky_x:
		for dz in [sky_z0, sky_z1]:
			_box(Vector3(sx, ry - 0.05, dz), Vector3(sky_w + 0.2, 0.3, 0.12), trim, false)
		for dx in [-sky_w * 0.5, sky_w * 0.5]:
			_box(Vector3(sx + dx, ry - 0.05, (sky_z0 + sky_z1) * 0.5), Vector3(0.12, 0.3, sky_z1 - sky_z0), trim, false)

	# 东墙卷帘门（两樘）
	for dz in [-4.0, 7.0]:
		_box(Vector3(hx - 0.06, 2.3, dz), Vector3(0.12, 4.6, 4.2), shutter, false)
		_box(Vector3(hx - 0.1, 4.7, dz), Vector3(0.3, 0.3, 4.6), trim, false)
		for s2 in [-1.0, 1.0]:
			_box(Vector3(hx - 0.1, 2.35, dz + s2 * 2.2), Vector3(0.3, 4.7, 0.2), trim, false)

	# 西南角人员门（玩家入口）
	_box(Vector3(-hx + 0.06, 1.05, 11.0), Vector3(0.12, 2.1, 1.1), mats.pbr("metal_plate_02", 1.5, {"fallback": Color(0.25, 0.28, 0.3)}), false)
	_box(Vector3(-hx + 0.1, 2.18, 11.0), Vector3(0.2, 0.16, 1.4), trim, false)

	# 地面黄线（主通道 + 货架区边线）
	var line: Material = mats.flat(Color(0.58, 0.46, 0.1), 0.75, 0.0, "line")
	# 抬高到 12mm：远处与地面深度太接近会闪烁（相机 near=0.02）
	_box(Vector3(0, 0.006, 9.6), Vector3(WX - 4.0, 0.012, 0.12), line, false)
	_box(Vector3(0, 0.006, -8.2), Vector3(WX - 4.0, 0.012, 0.12), line, false)
	_box(Vector3(-10.6, 0.006, 0.75), Vector3(0.12, 0.012, 17.7), line, false)
	_box(Vector3(8.6, 0.006, 0.75), Vector3(0.12, 0.012, 17.7), line, false)

# ---------------------------------------------------------------- 钢结构

func _build_structure() -> void:
	var steel: Material = mats.painted_metal(Color(0.2, 0.22, 0.24), 1.25, 0.35, 1.6)
	var rust: Material = mats.pbr("rusty_metal_02", 1.4, {"fallback": Color(0.32, 0.24, 0.2)})
	var hazard: Material = mats.fx_world("hazard.png", 0.5, 0.6)
	var col_x := [-16.0, -8.0, 0.0, 8.0, 16.0]
	var col_z := [-9.5, 9.5]
	for cx in col_x:
		for cz in col_z:
			_box(Vector3(cx, H * 0.5, cz), Vector3(0.36, H, 0.36), steel, true, 0.0, "metal")
			_box(Vector3(cx, 0.6, cz), Vector3(0.4, 1.2, 0.4), hazard, false)
			_box(Vector3(cx, 0.06, cz), Vector3(0.6, 0.12, 0.6), steel, false)
		# 屋架：横梁 + 斜撑
		_box(Vector3(cx, H - 0.55, 0), Vector3(0.24, 0.5, WZ - 0.4), rust, false)
		_box(Vector3(cx, H - 0.95, 0), Vector3(0.14, 0.14, WZ - 6.0), rust, false)
		for i in range(-3, 4):
			var z := i * 3.2
			_box(Vector3(cx, H - 0.75, z), Vector3(0.1, 0.1, 3.2), rust, false)
	# 檩条
	for z in [-12.0, -6.5, 6.5, 12.0]:
		_box(Vector3(0, H - 0.2, z), Vector3(WX, 0.16, 0.12), rust, false)

# ---------------------------------------------------------------- 货架

func _rack_row(x0: float, z: float, bays: int) -> void:
	var steel: Material = mats.pbr("blue_metal_plate", 1.0, {"fallback": Color(0.16, 0.25, 0.42)})
	var deck: Material = mats.pbr("dark_wooden_planks", 1.2, {"fallback": Color(0.35, 0.27, 0.2)})
	var bay := 2.7
	var depth := 1.1
	var height := 4.2
	var levels := [0.15, 1.5, 2.85, 4.1]
	var x1 := x0 + bays * bay
	# 立柱（看得见的钢架，子弹要挡住）
	var posts := bays + 1
	for i in range(posts):
		var px := x0 + i * bay
		for s in [-1.0, 1.0]:
			_box(Vector3(px, height * 0.5, z + s * depth * 0.5), Vector3(0.08, height, 0.08), steel, true, 0.0, "metal")
	# 横梁与层板
	for lv in levels:
		for s in [-1.0, 1.0]:
			_box(Vector3((x0 + x1) * 0.5, lv, z + s * depth * 0.5), Vector3(x1 - x0, 0.12, 0.05), steel, true, 0.0, "metal")
		_box(Vector3((x0 + x1) * 0.5, lv + 0.06, z), Vector3(x1 - x0 - 0.1, 0.03, depth - 0.1), deck, true, 0.0, "wood")
	# 整排的实心体只用来挡人（镂空钢架，层与层之间要能打穿）
	_box(Vector3((x0 + x1) * 0.5, height * 0.5, z), Vector3(x1 - x0, height, depth), steel, true, 0.0, "metal", Cfg.COL.soft).visible = false
	nav.block_rect((x0 + x1) * 0.5, z, x1 - x0, depth, 0.35)
	_add_cover_rect((x0 + x1) * 0.5, z, (x1 - x0) * 0.5, depth * 0.5, height)
	# 货物
	var box_mats: Array[Material] = [
		mats.fx_world("cardboard.png", 1.1, 0.88),
		mats.fx_world("cardboard.png", 0.8, 0.88, Color(0.82, 0.8, 0.78)),
		mats.pbr("brown_planks_05", 1.0, {"fallback": Color(0.45, 0.35, 0.24)}),
		mats.pbr("blue_metal_plate", 0.8, {"fallback": Color(0.2, 0.26, 0.3)}),
	]
	for i in range(bays):
		var cx := x0 + (i + 0.5) * bay
		for li in range(levels.size() - 1):
			var base_y: float = levels[li] + 0.08
			var slots := rng.randi_range(1, 3)
			var cur_x := cx - bay * 0.5 + 0.25
			for k in range(slots):
				var w := rng.randf_range(0.55, 1.05)
				if cur_x + w > cx + bay * 0.5 - 0.15:
					break
				var hgt := rng.randf_range(0.45, 1.15)
				var dp := rng.randf_range(0.6, 0.95)
				var m: Material = box_mats[rng.randi() % box_mats.size()]
				_box(Vector3(cur_x + w * 0.5, base_y + hgt * 0.5, z + rng.randf_range(-0.06, 0.06)), Vector3(w, hgt, dp), m, true, rng.randf_range(-4.0, 4.0), "wood")
				cur_x += w + rng.randf_range(0.05, 0.3)

func _build_racks() -> void:
	_rack_row(-8.0, -6.0, 5)
	_rack_row(-5.5, -2.0, 4)
	_rack_row(-8.0, 2.0, 5)
	_rack_row(-8.0, 6.0, 4)

# ---------------------------------------------------------------- 集装箱

func _container(pos: Vector3, yaw_deg: float, tint: Color) -> void:
	var body_m: Material = mats.pbr("corrugated_iron_02", 2.2, {"tint": tint, "fallback": tint})
	var frame_m: Material = mats.painted_metal(Color(0.13, 0.13, 0.14), 1.2, 0.4, 1.0)
	var L := 6.06
	var W := 2.44
	var Hh := 2.59
	var holder := Node3D.new()
	holder.position = pos
	holder.rotation_degrees.y = yaw_deg
	root.add_child(holder)
	var add := func(p: Vector3, s: Vector3, m: Material) -> void:
		var mi := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = s
		mi.mesh = bm
		mi.material_override = m
		mi.position = p
		holder.add_child(mi)
	add.call(Vector3(0, Hh * 0.5, 0), Vector3(L - 0.1, Hh - 0.1, W - 0.1), body_m)
	# 角柱与上下梁
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			add.call(Vector3(sx * (L * 0.5 - 0.08), Hh * 0.5, sz * (W * 0.5 - 0.08)), Vector3(0.16, Hh, 0.16), frame_m)
	for sz in [-1.0, 1.0]:
		add.call(Vector3(0, Hh - 0.07, sz * (W * 0.5 - 0.07)), Vector3(L, 0.14, 0.14), frame_m)
		add.call(Vector3(0, 0.07, sz * (W * 0.5 - 0.07)), Vector3(L, 0.14, 0.14), frame_m)
	for sx in [-1.0, 1.0]:
		add.call(Vector3(sx * (L * 0.5 - 0.07), Hh - 0.07, 0), Vector3(0.14, 0.14, W), frame_m)
		add.call(Vector3(sx * (L * 0.5 - 0.07), 0.07, 0), Vector3(0.14, 0.14, W), frame_m)
	# 箱门（+X 端）
	for sz in [-1.0, 1.0]:
		add.call(Vector3(L * 0.5 - 0.03, Hh * 0.5, sz * W * 0.24), Vector3(0.05, Hh - 0.3, W * 0.44), frame_m)
		add.call(Vector3(L * 0.5 + 0.02, Hh * 0.5, sz * 0.22), Vector3(0.03, Hh - 0.4, 0.035), frame_m)
		add.call(Vector3(L * 0.5 + 0.02, Hh * 0.5, sz * 0.5), Vector3(0.03, Hh - 0.4, 0.035), frame_m)
	var body := StaticBody3D.new()
	body.collision_layer = Cfg.COL.world
	body.collision_mask = 0
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = Vector3(L, Hh, W)
	cs.shape = bs
	cs.position = Vector3(0, Hh * 0.5, 0)
	body.add_child(cs)
	body.set_meta("surface", "metal")
	holder.add_child(body)
	var a := deg_to_rad(yaw_deg)
	var ex := absf(cos(a)) * L * 0.5 + absf(sin(a)) * W * 0.5
	var ez := absf(sin(a)) * L * 0.5 + absf(cos(a)) * W * 0.5
	nav.block_rect(pos.x, pos.z, ex * 2.0, ez * 2.0, 0.35)
	_add_cover_rect(pos.x, pos.z, ex, ez, Hh)

func _build_containers() -> void:
	_container(Vector3(14.0, 0.0, 7.0), 0.0, Color(0.62, 0.22, 0.16))
	_container(Vector3(17.5, 0.0, -3.0), 90.0, Color(0.16, 0.32, 0.5))

# ---------------------------------------------------------------- 值班室

func _build_office() -> void:
	var brick: Material = mats.pbr("factory_brick", 1.6, {"fallback": Color(0.6, 0.58, 0.55)})
	var slab: Material = mats.pbr("metal_plate_02", 1.5, {"fallback": Color(0.3, 0.3, 0.32)})
	var t := 0.25
	var hh := 3.0
	var x0 := 12.0
	var x1 := WX * 0.5
	var z0 := -WZ * 0.5
	var z1 := -8.5
	# 南墙（含门洞 x 14.2..15.8；门洞在寻路网格里必须留出至少一格宽的通道）
	_box(Vector3((x0 + 14.2) * 0.5, hh * 0.5, z1), Vector3(14.2 - x0, hh, t), brick, true, 0.0, "concrete")
	_box(Vector3((15.8 + x1) * 0.5, hh * 0.5, z1), Vector3(x1 - 15.8, hh, t), brick, true, 0.0, "concrete")
	_box(Vector3(15.0, (2.1 + hh) * 0.5, z1), Vector3(1.6, hh - 2.1, t), brick, true, 0.0, "concrete")
	nav.block_rect((x0 + 14.2) * 0.5, z1, 14.2 - x0, t, 0.15)
	nav.block_rect((15.8 + x1) * 0.5, z1, x1 - 15.8, t, 0.15)
	# 西墙（含窗洞 z -12.2..-10.2, y 1.0..2.2）
	_box(Vector3(x0, hh * 0.5, (z0 - 12.2) * 0.5), Vector3(t, hh, -12.2 - z0), brick, true, 0.0, "concrete")
	_box(Vector3(x0, hh * 0.5, (-10.2 + z1) * 0.5), Vector3(t, hh, z1 + 10.2), brick, true, 0.0, "concrete")
	_box(Vector3(x0, 0.5, -11.2), Vector3(t, 1.0, 2.0), brick, true, 0.0, "concrete")
	_box(Vector3(x0, 2.6, -11.2), Vector3(t, 0.8, 2.0), brick, true, 0.0, "concrete")
	nav.block_rect(x0, (z0 - 12.2) * 0.5, t, -12.2 - z0, 0.3)
	nav.block_rect(x0, (-10.2 + z1) * 0.5, t, z1 + 10.2, 0.3)
	nav.block_rect(x0, -11.2, t, 2.0, 0.3)
	# 顶板
	_box(Vector3((x0 + x1) * 0.5, hh + 0.1, (z0 + z1) * 0.5), Vector3(x1 - x0 + t, 0.2, z1 - z0 + t), slab, true, 0.0, "metal")
	# 室内
	_prop("metal_office_desk", 20.6, -13.6, 0.0, {"cover": false})
	_prop("metal_stool_01", 20.2, -12.4, 30.0, {"cover": false, "nav": false})
	_prop("painted_wooden_shelves", 23.1, -11.2, 90.0, {"cover": false})
	_prop("metal_tool_chest", 13.0, -14.2, 0.0, {"cover": false})
	var l := OmniLight3D.new()
	l.position = Vector3(18.5, 2.6, -11.8)
	l.light_color = Color(1.0, 0.82, 0.6)
	l.light_energy = 2.2
	l.omni_range = 7.0
	l.shadow_enabled = true
	root.add_child(l)
	_box(Vector3(18.5, 2.93, -11.8), Vector3(0.9, 0.06, 0.2), mats.emissive(Color(1.0, 0.85, 0.65), 4.0), false)

# ---------------------------------------------------------------- 托盘货堆

func _pallet(x: float, z: float, yaw_deg: float, load_h: float, load_mat: Material) -> void:
	var wood: Material = mats.pbr("brown_planks_05", 0.8, {"fallback": Color(0.5, 0.4, 0.28)})
	var holder := Node3D.new()
	holder.position = Vector3(x, 0.0, z)
	holder.rotation_degrees.y = yaw_deg
	root.add_child(holder)
	var add := func(p: Vector3, s: Vector3, m: Material) -> void:
		var mi := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = s
		mi.mesh = bm
		mi.material_override = m
		mi.position = p
		holder.add_child(mi)
	for sz in [-0.45, 0.0, 0.45]:
		add.call(Vector3(0, 0.05, sz), Vector3(1.2, 0.1, 0.1), wood)
	for i in range(5):
		add.call(Vector3(-0.5 + i * 0.25, 0.115, 0), Vector3(0.14, 0.025, 1.0), wood)
	if load_h > 0.0:
		add.call(Vector3(0, 0.13 + load_h * 0.5, 0), Vector3(1.1, load_h, 0.95), load_mat)
	var body := StaticBody3D.new()
	body.collision_layer = Cfg.COL.world
	body.collision_mask = 0
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = Vector3(1.2, 0.13 + load_h, 1.0)
	cs.shape = bs
	cs.position = Vector3(0, (0.13 + load_h) * 0.5, 0)
	body.add_child(cs)
	body.set_meta("surface", "wood")
	holder.add_child(body)
	nav.block_rect(x, z, 1.35, 1.15, 0.3)
	if load_h >= 0.9:
		_add_cover_rect(x, z, 0.65, 0.55, load_h + 0.13)

func _build_pallets() -> void:
	var card: Material = mats.fx_world("cardboard.png", 1.2, 0.88)
	var wrap: Material = mats.fx_world("cardboard.png", 1.6, 0.3, Color(0.75, 0.8, 0.86))
	var crate: Material = mats.pbr("dark_wooden_planks", 0.9, {"fallback": Color(0.4, 0.3, 0.2)})
	_pallet(-14.5, 3.5, 8.0, 1.25, card)
	_pallet(-13.1, 4.3, -5.0, 0.9, card)
	_pallet(-2.0, 10.4, 3.0, 1.3, wrap)
	_pallet(-0.6, 10.9, 12.0, 1.0, card)
	_pallet(4.5, -9.0, -6.0, 1.35, crate)
	_pallet(-6.5, -11.0, 4.0, 1.15, wrap)
	_pallet(10.5, 12.6, 20.0, 1.2, card)

# ---------------------------------------------------------------- 道具

func _build_props() -> void:
	var barrels := ["Barrel_01", "Barrel_02", "barrel_03"]
	var crates := ["wooden_crate_01", "wooden_crate_02", "old_military_crate", "wooden_military_crate"]
	var barriers := ["concrete_road_barrier", "concrete_road_barrier_02"]
	# 油桶堆
	_cluster(barrels, -19.5, -3.0, 1.1, 4)
	_cluster(barrels, 20.6, 11.6, 1.4, 5)
	_cluster(barrels, -10.2, 12.9, 0.8, 2)
	_cluster(barrels, 8.6, -10.0, 1.0, 3)
	_cluster(barrels, 10.2, 3.4, 0.8, 2)
	# 木箱
	_cluster(crates, -13.0, -8.2, 1.0, 3)
	_cluster(crates, -3.0, -11.2, 1.0, 3)
	_cluster(crates, 3.2, -10.6, 0.8, 2)
	_cluster(crates, -17.2, 3.4, 1.0, 3)
	_cluster(crates, 6.2, 11.2, 1.0, 3)
	_cluster(crates, -22.2, 5.0, 0.7, 2)
	# 混凝土路障
	_prop("concrete_road_barrier", 9.0, 10.9, 12.0)
	_prop("concrete_road_barrier_02", 10.9, 11.4, -9.0)
	_prop("concrete_road_barrier", 12.4, -6.4, 82.0)
	_prop("concrete_road_barrier_02", -9.6, -2.6, 5.0)
	# 杂项
	_prop("portable_generator", -19.6, -10.8, 20.0)
	_prop("metal_tool_chest", -15.6, -13.2, 0.0)
	_prop("industrial_storage_cart", -13.4, -13.4, 10.0, {"cover": false})
	_prop("old_tyre", 22.4, 4.6, 0.0, {"cover": false})
	_prop("old_tyre", 22.5, 4.7, 40.0, {"cover": false, "nav": false, "y": 0.22})
	_prop("propane_tank", 22.6, -1.2, 0.0, {"cover": false})
	_prop("small_lpg_tank", 22.9, -0.4, 0.0, {"cover": false})
	_prop("metal_jerrycan", -18.4, -11.6, 30.0, {"cover": false, "nav": false})
	_prop("metal_jerrycan_green", -18.9, -11.2, -15.0, {"cover": false, "nav": false})
	_prop("tool_cart", 21.5, 12.8, 80.0, {"cover": false})
	_prop("plastic_crate_01", -20.5, 13.6, 15.0, {"cover": false})
	_prop("cardboard_box_01", -20.0, 13.0, 0.0, {"cover": false, "nav": false})
	_prop("ammo_box", -21.4, 9.2, 25.0, {"cover": false, "nav": false})
	_prop("power_box_01", 0.0, -14.3, 0.0, {"cover": false})

# ---------------------------------------------------------------- 灯光

func _lamp(x: float, z: float, height: float, shadows: bool, flicker: bool) -> void:
	var steel: Material = mats.painted_metal(Color(0.12, 0.12, 0.13), 1.2, 0.5, 0.6)
	_box(Vector3(x, (H + height) * 0.5, z), Vector3(0.025, H - height, 0.025), steel, false)
	var shade := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 0.07
	cm.bottom_radius = 0.2
	cm.height = 0.22
	cm.radial_segments = 24
	shade.mesh = cm
	shade.material_override = steel
	shade.position = Vector3(x, height, z)
	shade.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(shade)
	var bulb := MeshInstance3D.new()
	var dm := CylinderMesh.new()
	dm.top_radius = 0.15
	dm.bottom_radius = 0.15
	dm.height = 0.02
	dm.radial_segments = 24
	bulb.mesh = dm
	var em: Material = mats.emissive(Color(1.0, 0.92, 0.78), 9.0)
	bulb.material_override = em
	bulb.position = Vector3(x, height - 0.115, z)
	bulb.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(bulb)
	var spot := SpotLight3D.new()
	spot.position = Vector3(x, height - 0.16, z)
	spot.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
	spot.spot_range = 17.0
	spot.spot_angle = 60.0
	spot.spot_angle_attenuation = 0.6
	spot.spot_attenuation = 1.0
	spot.light_color = Color(1.0, 0.93, 0.8)
	spot.light_energy = 20.0
	spot.shadow_enabled = shadows
	spot.shadow_bias = 0.03
	root.add_child(spot)
	spot.add_to_group("lamps")
	if shadows:
		spot.add_to_group("lamps_shadow")
	if flicker:
		flicker_lights.append({"light": spot, "bulb": bulb, "mat": em, "base": spot.light_energy})

func _build_lights() -> void:
	var xs := [-20.0, -12.0, -4.0, 4.0, 12.0, 20.0]
	var zs := [-11.5, -4.0, 4.0, 11.5]
	var i := 0
	for x in xs:
		for z in zs:
			# 24 盏顶灯只让 4 盏投影：每盏投影灯都多一张阴影图要逐帧重绘
			var shadows := (i % 6) == 0
			var flicker := (i == 9)
			_lamp(x, z, 5.4, shadows, flicker)
			i += 1
	# 值班室外的壁灯
	for p in [Vector3(15.0, 3.3, -8.3), Vector3(-23.6, 3.0, 11.0)]:
		var l := OmniLight3D.new()
		l.position = p
		l.light_color = Color(1.0, 0.86, 0.66)
		l.light_energy = 1.6
		l.omni_range = 6.0
		root.add_child(l)
		_box(p + Vector3(0, 0.12, 0), Vector3(0.3, 0.12, 0.16), mats.emissive(Color(1.0, 0.85, 0.6), 5.0), false)

# ---------------------------------------------------------------- 出生点

func _define_spawns() -> void:
	spawn_points = [
		{"pos": Vector3(-6.5, 0.05, -4.0), "patrol": [Vector3(-6.5, 0, -4.0), Vector3(4.5, 0, -4.0)], "yaw": 90.0},
		{"pos": Vector3(-6.5, 0.05, 4.0), "patrol": [Vector3(-6.5, 0, 4.0), Vector3(2.0, 0, 4.0)], "yaw": 90.0},
		{"pos": Vector3(14.6, 0.05, 3.2), "patrol": [], "yaw": -90.0},
		{"pos": Vector3(20.0, 0.05, 9.6), "patrol": [], "yaw": -110.0},
		{"pos": Vector3(18.0, 0.05, -11.6), "patrol": [], "yaw": -90.0},
		{"pos": Vector3(-10.0, 0.05, -10.6), "patrol": [Vector3(-10.0, 0, -10.6), Vector3(6.0, 0, -10.6)], "yaw": 90.0},
		{"pos": Vector3(-14.2, 0.05, -2.0), "patrol": [], "yaw": -150.0},
	]

func _finalize_cover() -> void:
	# 过滤掉彼此过近的点
	var out: Array = []
	for c in cover_points:
		var ok := true
		for o in out:
			if (o[0] as Vector3).distance_to(c[0]) < 1.2:
				ok = false
				break
		if ok:
			out.append(c)
	cover_points = out

func update(_dt: float, time: float) -> void:
	for f in flicker_lights:
		var l: SpotLight3D = f["light"]
		# 老旧灯管：亮度在 88%~100% 之间缓慢起伏，偶尔再柔和地暗 12%。
		# 原来是每秒数次在 20↔1.6 之间硬切，整片区域跟着闪，会被当成渲染故障；
		# 现在没有任何一帧级的突变，肉眼只会觉得灯管有点旧。
		var n := sin(time * 3.1) * 0.5 + sin(time * 7.7) * 0.3 + sin(time * 17.3) * 0.2
		var k := 0.94 + 0.06 * n
		var dip := smoothstep(0.9, 1.0, sin(time * 0.37) * sin(time * 1.3))
		k *= 1.0 - 0.12 * dip
		l.light_energy = f["base"] * k
		(f["mat"] as StandardMaterial3D).emission_energy_multiplier = 9.0 * k
