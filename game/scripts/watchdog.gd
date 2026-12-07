extends Node
## 运行时看门狗：定期扫描场景异常状态；画面出现大面积纯黑时把现场写进 res://diag.log

var main
var diag := false          # 只有 --diag 模式才做黑屏检测（要读回整帧画面，很贵）
var scan_interval := 1.5
var black_interval := 1.5
var _t := 0.0
var _bt := 0.0
var _log: FileAccess
var _black_hits := 0
var _last_bad_count := 0

func _ready() -> void:
	main = get_parent()
	_log = FileAccess.open("res://diag.log", FileAccess.WRITE)
	_note("watchdog 启动 %s" % Time.get_datetime_string_from_system())

func _note(s: String) -> void:
	print("[watchdog] ", s)
	if _log != null:
		_log.store_line("[%.1fs] %s" % [Time.get_ticks_msec() / 1000.0, s])
		_log.flush()

func _process(dt: float) -> void:
	_t += dt
	_bt += dt
	if _t >= scan_interval:
		_t = 0.0
		_scan(false)
	if diag and _bt >= black_interval:
		_bt = 0.0
		_check_black()

func _scan(force: bool) -> void:
	var bad: Array = []
	_scan_node(main, bad)
	if bad.size() > 0:
		for b in bad.slice(0, 16):
			_note(str(b))
		_note("异常项合计 %d" % bad.size())
		_last_bad_count = bad.size()
	elif force:
		_note("扫描完成，无异常")

func _scan_node(n: Node, bad: Array) -> void:
	if n is Node3D:
		var n3 := n as Node3D
		var xf := n3.global_transform
		if not (xf.origin.is_finite() and xf.basis.x.is_finite() and xf.basis.y.is_finite() and xf.basis.z.is_finite()):
			bad.append("非有限变换 %s" % str(n3.get_path()))
		else:
			var sc := xf.basis.get_scale()
			if sc.x > 50.0 or sc.y > 50.0 or sc.z > 50.0 or sc.x < 0.0005 or sc.y < 0.0005 or sc.z < 0.0005:
				bad.append("异常缩放 %s scale=%s" % [str(n3.get_path()), str(sc)])
	if n is Decal:
		var d := n as Decal
		if not d.size.is_finite() or d.size.x > 3.0 or d.size.y > 3.0 or d.size.z > 3.0:
			bad.append("异常贴花尺寸 %s size=%s" % [str(d.get_path()), str(d.size)])
	if n is Light3D:
		var l := n as Light3D
		if not is_finite(l.light_energy) or absf(l.light_energy) > 200.0:
			bad.append("异常灯光能量 %s energy=%s" % [str(l.get_path()), str(l.light_energy)])
	if n is Skeleton3D:
		var sk := n as Skeleton3D
		for i in sk.get_bone_count():
			var p := sk.get_bone_pose(i)
			if not (p.origin.is_finite() and p.basis.x.is_finite() and p.basis.y.is_finite() and p.basis.z.is_finite()):
				bad.append("骨骼非有限 %s#%d(%s)" % [str(sk.get_path()), i, sk.get_bone_name(i)])
				continue
			# 用列长度而不是 Basis.get_scale()：后者遇到退化基会刷引擎报错
			var s := Vector3(p.basis.x.length(), p.basis.y.length(), p.basis.z.length())
			var r := sk.get_bone_rest(i).basis
			var rs := Vector3(r.x.length(), r.y.length(), r.z.length())
			if maxf(absf(s.x / rs.x - 1.0), maxf(absf(s.y / rs.y - 1.0), absf(s.z / rs.z - 1.0))) > 0.05:
				bad.append("骨骼缩放偏离静止值 %s#%d(%s) 缩放=%s 静止=%s" % [str(sk.get_path()), i, sk.get_bone_name(i), str(s), str(rs)])
			# 骨骼原点离骨架根节点的距离（骨架空间，单位厘米；正常不超过 2 米）
			var g := p
			var par := sk.get_bone_parent(i)
			while par >= 0:
				g = sk.get_bone_pose(par) * g
				par = sk.get_bone_parent(par)
			if not g.origin.is_finite() or g.origin.length() > 300.0:
				bad.append("骨骼飞出身体 %s#%d(%s) 位置=%s" % [str(sk.get_path()), i, sk.get_bone_name(i), str(g.origin)])
	if n is RigidBody3D:
		var rb := n as RigidBody3D
		if rb.global_position.length() > 500.0:
			bad.append("刚体飞出场景 %s pos=%s" % [str(rb.get_path()), str(rb.global_position)])
	if n is MeshInstance3D and diag:
		var mi := n as MeshInstance3D
		if mi.mesh != null:
			var sz := (mi.global_transform * mi.get_aabb()).size
			if sz.x > 60.0 or sz.y > 30.0 or sz.z > 60.0:
				bad.append("网格包围盒异常 %s size=%s" % [str(mi.get_path()), str(sz)])
	for c in n.get_children():
		_scan_node(c, bad)

func _check_black() -> void:
	if DisplayServer.get_name() == "headless":
		return
	var img := get_viewport().get_texture().get_image()
	if img == null or img.is_empty():
		return
	var full: Image = img.duplicate()   # 触发时保存原分辨率现场图
	img.resize(160, 90, Image.INTERPOLATE_BILINEAR)
	var black := 0
	for y in range(90):
		for x in range(160):
			var c := img.get_pixel(x, y)
			if c.r < 0.03 and c.g < 0.03 and c.b < 0.03:
				black += 1
	var frac := float(black) / 14400.0
	if frac > 0.15:
		_black_hits += 1
		_note("画面大面积纯黑 frac=%.2f 第%d次 玩家位置=%s 朝向=%.0f" % [frac, _black_hits, str(main.player.global_position), rad_to_deg(main.player.yaw)])
		_scan(true)
		# 留一张现场图，方便事后判断是真黑块还是单纯站进了暗角。
		# 正式游玩时 main.shot_dir 为空，main._shot 存不了图，所以这里自己存到工作区 shots/。
		if _black_hits <= 5:
			var dir := ProjectSettings.globalize_path("res://../shots")
			DirAccess.make_dir_recursive_absolute(dir)
			full.save_png(dir.path_join("watchdog_black_%d.png" % _black_hits))
