extends SceneTree
## 无头复现：敌人长时间存活并持续做手臂 IK，统计骨骼缩放相对静止姿态的漂移。
## 用法：godot --headless --path game --script <绝对路径>/tools/_ik_probe.gd

var main
var frames := 0
var worst := 0.0
var worst_note := ""
var bad_frames := 0
var rest_logged := false

func _initialize() -> void:
	Engine.max_fps = 60
	print("[probe] API set_bone_pose_rotation=", ClassDB.class_has_method("Skeleton3D", "set_bone_pose_rotation"),
		" set_bone_pose_scale=", ClassDB.class_has_method("Skeleton3D", "set_bone_pose_scale"),
		" set_bone_pose_position=", ClassDB.class_has_method("Skeleton3D", "set_bone_pose_position"))
	for p in ProjectSettings.get_property_list():
		var n: String = p["name"]
		if n.begins_with("rendering/") and (n.contains("depth") or n.contains("reverse") or n.contains("z_buffer")):
			print("[probe] setting ", n, " = ", ProjectSettings.get_setting(n))
	main = load("res://main.tscn").instantiate()
	root.add_child(main)

func _col_len(b: Basis) -> Vector3:
	return Vector3(b.x.length(), b.y.length(), b.z.length())

func _global_pose(sk: Skeleton3D, i: int) -> Transform3D:
	var t := sk.get_bone_pose(i)
	var p := sk.get_bone_parent(i)
	while p >= 0:
		t = sk.get_bone_pose(p) * t
		p = sk.get_bone_parent(p)
	return t

func _process(_delta: float) -> bool:
	frames += 1
	if frames == 2 and main.player != null:
		main.player.health = 1.0e9
	if frames % 180 == 0:
		for k in range(40):
			var p := Vector3(randf_range(-22.0, 22.0), 0.05, randf_range(-13.0, 13.0))
			if main.nav.is_free_world(p):
				main.player.global_position = p
				break
	if frames % 30 == 0:
		var frame_bad := false
		for e in main.enemies:
			if not e.alive or e.skeleton == null:
				continue
			var sk: Skeleton3D = e.skeleton
			if not rest_logged:
				var line := ""
				for i in sk.get_bone_count():
					var rs := _col_len(sk.get_bone_rest(i).basis)
					if absf(rs.x - 1.0) > 0.01 or absf(rs.y - 1.0) > 0.01 or absf(rs.z - 1.0) > 0.01:
						line += "%s=%s " % [sk.get_bone_name(i), str(rs)]
				print("[probe] 静止缩放非 1 的骨骼: ", line)
				rest_logged = true
			for i in sk.get_bone_count():
				var s := _col_len(sk.get_bone_pose(i).basis)
				var r := _col_len(sk.get_bone_rest(i).basis)
				var dev := maxf(absf(s.x / r.x - 1.0), maxf(absf(s.y / r.y - 1.0), absf(s.z / r.z - 1.0)))
				if dev > 0.01:
					frame_bad = true
				if dev > worst:
					worst = dev
					worst_note = "%s#%d(%s) 局部缩放=%s 静止=%s t=%.1f" % [e.name, i, sk.get_bone_name(i), str(s), str(r), main.time]
			var far := 0.0
			var far_name := ""
			for i in sk.get_bone_count():
				var d := _global_pose(sk, i).origin.length()
				if d > far:
					far = d
					far_name = sk.get_bone_name(i)
			if far > 300.0:
				frame_bad = true
				print("[probe] t=%.1f %s 骨骼飞出: %s 距离=%.1fcm" % [main.time, e.name, far_name, far])
		if frame_bad:
			bad_frames += 1
		if frames % 300 == 0:
			print("[probe] t=%.0f 最差缩放偏差=%.4f 异常采样帧=%d" % [main.time, worst, bad_frames])
	if main.time > 75.0:
		print("[probe] 结束 t=%.1f 最差缩放偏差=%.6f 异常采样帧=%d" % [main.time, worst, bad_frames])
		print("[probe] 最差项: ", worst_note)
		return true
	return false
