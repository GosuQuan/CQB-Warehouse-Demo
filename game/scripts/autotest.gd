extends Node
## 自动试玩机器人：自己寻路、瞄准、开火，并在关键时间点截图，用于无人值守验证

var main
var player
var weapon
var nav
var t := 0.0
var shot_t := 0.0
var shot_i := 0
var log_t := 0.0
var path := PackedVector3Array()
var path_i := 0
var repath := 0.0
var kills := 0
var damage_taken := 0.0
var shots_fired := 0
var last_ammo := 0
var kill_shot_t := -1.0
var kill_i := 0
var end_t := -1.0
var last_hp := 100.0
var _warned_path := false
var soak := false
var passive := false
var _burst_t := 3.0
var _fire_until := -1.0
var _want_move := false
var _stuck_t := 0.0
var _stuck_pos := Vector3.ZERO
var _repath_w := 0.0

func _ready() -> void:
	main = get_parent()
	player = main.player
	weapon = main.weapon
	nav = main.nav
	last_ammo = weapon.ammo
	soak = main.mode == "soak"
	passive = main.mode == "iksoak"

func _los(from: Vector3, to: Vector3) -> bool:
	var space: PhysicsDirectSpaceState3D = player.get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(from, to, 1)
	return space.intersect_ray(q).is_empty()

func _process(dt: float) -> void:
	t += dt
	if end_t >= 0.0:
		end_t -= dt
		if end_t <= 0.0:
			print("[bot] 结束: 用时=%.1fs 击杀=%d 开火=%d 受伤=%.0f 剩余敌人=%d 生命=%.0f" % [t, kills, shots_fired, damage_taken, main.enemies_alive, player.health])
			get_tree().quit()
		return
	if t > (105.0 if (soak or passive) else 90.0):
		_finish()
		return
	# 统计
	if weapon.ammo < last_ammo:
		shots_fired += last_ammo - weapon.ammo
	last_ammo = weapon.ammo
	if player.health < last_hp:
		damage_taken += last_hp - player.health
	last_hp = player.health
	if not player.alive:
		print("[bot] 玩家阵亡")
		_finish()
		return
	if player.health < 45.0:
		player.health = 100.0   # 试玩机器人不死，保证能跑完整关
		last_hp = 100.0

	var cam: Camera3D = player.camera
	var from := cam.global_position
	var target = null
	var best_d := 1e9
	var target_los := false
	for e in get_tree().get_nodes_in_group("enemies"):
		if not e.alive:
			continue
		var chest: Vector3 = e.global_position + Vector3(0, 1.35, 0)
		var d := from.distance_to(chest)
		var los := _los(from, chest)
		if (los and (not target_los or d < best_d)) or (not target_los and d < best_d):
			target = e
			best_d = d
			target_los = los

	weapon.sim_fire = false
	weapon.sim_ads = false
	player.sim_move = Vector2.ZERO
	player.sim_sprint = false
	_want_move = false
	if passive:
		# IK 压力测试：只逛不开枪，让敌人一直活着
		_wander(dt)
		shot_t += dt
		if shot_t >= 10.0:
			shot_t = 0.0
			main._shot("ik_%02d" % shot_i)
			shot_i += 1
		log_t += dt
		if log_t >= 5.0:
			log_t = 0.0
			print("[bot] t=%.0f 敌人=%d 生命=%.0f fps=%d" % [t, main.enemies_alive, player.health, Engine.get_frames_per_second()])
		return
	if target == null:
		if soak:
			_wander(dt)
			return
		_finish()
		return

	var aim_point: Vector3 = target.global_position + Vector3(0, 1.45, 0)
	var dir := (aim_point - from).normalized()
	var want_yaw := atan2(-dir.x, -dir.z)
	var want_pitch := asin(clampf(dir.y, -1.0, 1.0))
	var k := 1.0 - exp(-(7.0 if soak else 18.0) * dt)
	# 像真人一样压枪：目标角度要减掉当前后坐偏移
	player.yaw = lerp_angle(player.yaw, want_yaw - deg_to_rad(player.recoil.y), k)
	player.pitch = lerpf(player.pitch, want_pitch - deg_to_rad(player.recoil.x), k)
	var err := absf(angle_difference(player.yaw, want_yaw - deg_to_rad(player.recoil.y))) + absf(player.pitch - want_pitch + deg_to_rad(player.recoil.x))

	if target_los:
		weapon.sim_ads = best_d > 5.0
		if err < deg_to_rad(1.6 + 6.0 / maxf(best_d, 1.0)):
			weapon.sim_fire = true
	else:
		repath -= dt
		if repath <= 0.0 or path_i >= path.size():
			repath = 1.0
			path = nav.find_path(player.global_position, target.global_position)
			path_i = 1
			if path.size() < 2 and not _warned_path:
				_warned_path = true
				print("[bot] 警告: 寻路失败 玩家=", player.global_position, " 目标=", target.global_position)
		if path_i < path.size():
			var to: Vector3 = path[path_i] - player.global_position
			to.y = 0.0
			if to.length() < 0.6:
				path_i += 1
			else:
				var local: Vector3 = player.global_transform.basis.inverse() * to.normalized()
				# 玩家的输入约定：x 向右为正，y 向后为正（与 Input.get_vector 一致）
				player.sim_move = Vector2(local.x, local.z)
				player.sim_sprint = true
				_want_move = true

	# 卡住检测：想走却几乎没动，就跳一下并重新寻路
	_stuck_t += dt
	if _stuck_t >= 1.5:
		if _want_move and player.global_position.distance_to(_stuck_pos) < 0.25:
			player.sim_jump = true
			repath = 0.0
			print("[bot] 卡住，尝试跳跃脱困 位置=", player.global_position)
		_stuck_pos = player.global_position
		_stuck_t = 0.0

	# 截图与日志
	shot_t += dt
	if shot_t >= (10.0 if passive else (4.0 if soak else 2.5)):
		shot_t = 0.0
		main._shot(("ik_%02d" if passive else "at_%02d") % shot_i)
		shot_i += 1
	if kill_shot_t >= 0.0:
		kill_shot_t -= dt
		if kill_shot_t < 0.0:
			main._shot("kill_%02d" % kill_i)
			kill_i += 1
	log_t += dt
	if log_t >= 1.0:
		log_t = 0.0
		print("[bot] t=%.0f 敌人=%d 目标距离=%.1f 视线=%s 生命=%.0f 弹药=%d/%d fps=%d 贴花=%d" % [t, main.enemies_alive, best_d, str(target_los), player.health, weapon.ammo, weapon.reserve, Engine.get_frames_per_second(), main.fx._decals.size()])

## 长时间浸泡：清剿完成后继续在仓库里乱逛、偶尔开枪，制造大量弹孔/特效/敌人火力
func _wander(dt: float) -> void:
	_repath_w -= dt
	if _repath_w <= 0.0 or path_i >= path.size():
		_repath_w = 5.0
		var p := _random_free_point()
		path = nav.find_path(player.global_position, p)
		path_i = 1
	if path_i < path.size():
		var to: Vector3 = path[path_i] - player.global_position
		to.y = 0.0
		if to.length() < 0.6:
			path_i += 1
		else:
			var local: Vector3 = player.global_transform.basis.inverse() * to.normalized()
			player.sim_move = Vector2(local.x, local.z)
			player.sim_sprint = true
			_want_move = true
	_burst_t -= dt
	if _burst_t <= 0.0:
		_burst_t = randf_range(2.5, 5.0)
		_fire_until = t + 0.45
		player.yaw += randf_range(-0.6, 0.6)
		player.pitch = randf_range(-0.25, 0.1)
	if t < _fire_until and not passive:
		weapon.sim_fire = true

func _random_free_point() -> Vector3:
	for i in range(40):
		var p: Vector3
		if i % 4 == 0:
			# 值班室内部
			p = Vector3(randf_range(12.6, 23.0), 0.0, randf_range(-14.0, -9.2))
		else:
			p = Vector3(randf_range(-23.0, 23.0), 0.0, randf_range(-14.0, 14.0))
		if nav.is_free_world(p):
			return p
	return Vector3(-21.0, 0.0, 11.0)

func on_enemy_died() -> void:
	kills += 1
	kill_shot_t = 0.45

func _finish() -> void:
	if end_t >= 0.0:
		return
	end_t = 1.5

func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		pass
