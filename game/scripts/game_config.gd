extends RefCounted
## 全局可调参数：调手感只改这里

const WORLD := {
	"size_x": 48.0,
	"size_z": 30.0,
	"height": 9.0,
	"wall_thick": 0.4,
	"lower_wall_h": 3.2,
	"nav_cell": 0.5,
}

const PLAYER := {
	"walk_speed": 4.2,
	"sprint_speed": 6.4,
	"crouch_speed": 2.0,
	"ads_speed_mul": 0.6,
	"jump_velocity": 5.3,
	"gravity": 14.0,
	"accel": 12.0,
	"decel": 10.0,
	"air_control": 0.25,
	"health": 100.0,
	"regen_delay": 5.0,
	"regen_rate": 12.0,
	"mouse_sens": 0.0022,
	"peek_speed": 7.0,         # Q/E 歪头：过渡速度（越大越快，探出与探回一致）
	"peek_roll": 8.0,         # Q/E 歪头：镜头与瞄具的滚转（度，设置面板 0–12 可调）
	"fov": 75.0,
	"stand_height": 1.8,
	"crouch_height": 1.15,
	"eye_stand": 1.64,
	"eye_crouch": 1.02,
	"radius": 0.34,
}

const RIFLE := {
	"rpm": 700.0,
	"mag_size": 30,
	"reserve": 120,
	"damage": 34.0,
	"head_mul": 4.0,
	"limb_mul": 0.7,
	"falloff_start": 25.0,
	"falloff_end": 60.0,
	"falloff_min": 0.7,
	"range": 150.0,
	"recoil_pitch": 1.1,
	"recoil_yaw": 0.35,
	"recoil_growth": 0.12,
	"recoil_max_pitch": 9.0,
	"recover_delay": 0.22,
	"recover_rate": 7.0,
	"recover_keep": 0.3,
	"spread_hip": 1.4,
	"spread_ads": 0.06,
	"spread_move": 0.8,
	"spread_sprint": 2.0,
	"spread_air": 3.0,
	"spread_per_shot": 0.09,
	"spread_max": 1.8,
	"spread_recover": 6.0,
	"reload_time": 2.3,
	"ads_fov": 52.0,
	"ads_time": 0.18,
	"inspect_time": 2.8,        # 检视武器时长
	"suppressed": true,          # 消音器：无枪口焰、枪声闷、敌人听不远
	"suppress_recoil_mul": 0.85, # 消音后坐略小
}

const ENEMY := {
	"health": 100.0,
	"walk_speed": 1.5,
	"run_speed": 3.8,
	"view_distance": 42.0,
	"view_fov_deg": 110.0,
	"hear_distance": 32.0,
	"detect_time_near": 0.6,
	"detect_time_far": 2.6,
	"burst_min": 3,
	"burst_max": 5,
	"shot_interval": 0.105,
	"burst_pause_min": 0.7,
	"burst_pause_max": 1.5,
	"damage": 10.0,
	"aim_settle_time": 0.7,
	"hit_chance_base": 0.34,
	"hit_chance_far": 0.06,
	"reaction_time": 0.7,
	"suppressed_hear_scale": 0.4,   # 消音枪声：敌人听到的距离倍率
}

const COL := {
	"world": 1,
	"player": 2,
	"enemy": 4,
	"debris": 8,
	"soft": 16,        # 只挡人不挡弹：镂空货架/推车，视觉上有缝就该能打穿
}
