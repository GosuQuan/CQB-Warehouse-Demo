extends Node
## 画质与音频设置：存 user://settings.cfg，改动即时生效

const PATH := "user://settings.cfg"
## 配置版本：改默认值时 +1，老配置在 _load() 里做迁移，避免旧默认值一直生效
const CONFIG_VERSION := 3

## 每行：key / 显示名 / 可选值 / 默认序号；可选 fmt（格式化）、labels（自定义显示）
const ROWS := [
	{"key": "preset", "name": "画质预设", "opts": ["低", "中", "高", "自定义"], "def": 1},
	{"key": "render_scale", "name": "渲染缩放", "opts": [50, 60, 70, 80, 90, 100], "def": 3, "fmt": "%d%%"},
	{"key": "msaa", "name": "抗锯齿", "opts": [0, 1, 2, 3], "def": 1, "labels": ["关闭", "2x", "4x", "8x"]},
	{"key": "shadows", "name": "阴影", "opts": [0, 1, 2, 3], "def": 1, "labels": ["关闭", "低", "中", "高"]},
	{"key": "fog", "name": "体积雾", "opts": [true, false], "def": 0, "labels": ["开", "关"]},
	{"key": "ssao", "name": "环境光遮蔽", "opts": [true, false], "def": 1, "labels": ["开", "关"]},
	{"key": "glow", "name": "辉光", "opts": [true, false], "def": 0, "labels": ["开", "关"]},
	{"key": "reflections", "name": "反射探针", "opts": [true, false], "def": 1, "labels": ["开", "关"]},
	{"key": "decals", "name": "弹孔贴花", "opts": [true, false], "def": 0, "labels": ["开", "关"]},
	{"key": "max_fps", "name": "帧率上限", "opts": [0, 30, 60, 120, 144], "def": 0, "labels": ["不限", "30", "60", "120", "144"]},
	{"key": "fov", "name": "视野", "opts": [70, 75, 80, 85, 90], "def": 1, "fmt": "%d°"},
	{"key": "peek_deg", "name": "歪头角度", "opts": [0, 4, 6, 8, 10, 12], "def": 3, "fmt": "%d°"},
	{"key": "volume", "name": "音量", "opts": [0, 25, 50, 75, 100], "def": 4, "labels": ["0", "25", "50", "75", "100"]},
	{"key": "show_fps", "name": "显示帧率", "opts": [true, false], "def": 0, "labels": ["开", "关"]},
]

## 预设：低/中/高。改动这里等于改一键画质档
const PRESETS := {
	0: {"render_scale": 60, "msaa": 0, "shadows": 0, "fog": false, "ssao": false, "glow": false, "reflections": false, "decals": false},
	1: {"render_scale": 80, "msaa": 1, "shadows": 1, "fog": true, "ssao": false, "glow": true, "reflections": false, "decals": true},
	2: {"render_scale": 100, "msaa": 1, "shadows": 2, "fog": true, "ssao": true, "glow": true, "reflections": true, "decals": true},
}

var data := {}
var world_env: Environment
var sun_light: DirectionalLight3D
var reflection_probe: ReflectionProbe
var player
var hud
var fx
var _probe_base := Vector3.ZERO
var _probe_nudge := 0.0

func _ready() -> void:
	for r in ROWS:
		data[r["key"]] = r["opts"][r["def"]]
	_load()

func bind(e, s, p, pl, h, fx_node) -> void:
	world_env = e
	sun_light = s
	reflection_probe = p
	player = pl
	hud = h
	fx = fx_node
	if reflection_probe != null:
		_probe_base = reflection_probe.position
	apply()

func _load() -> void:
	var cf := ConfigFile.new()
	if cf.load(PATH) != OK:
		return
	var ver: int = int(cf.get_value("settings", "version", 1))
	for r in ROWS:
		var k: String = r["key"]
		if cf.has_section_key("settings", k):
			data[k] = cf.get_value("settings", k)
	# v1 -> v2：探头角度的默认值从 30° 改成 15°，老存档里存的正是旧默认值，迁移掉
	if ver < 2 and int(data["peek_deg"]) == 30:
		data["peek_deg"] = 15
	# v3：探头不再偏转视线，这个值改成歪头滚转角，旧的 10–45° 偏准角收成 8°
	if ver < 3:
		data["peek_deg"] = 8

func save() -> void:
	var cf := ConfigFile.new()
	cf.set_value("settings", "version", CONFIG_VERSION)
	for k in data.keys():
		cf.set_value("settings", k, data[k])
	cf.save(PATH)

func row_index(r: Dictionary) -> int:
	var opts: Array = r["opts"]
	return maxi(opts.find(data[r["key"]]), 0)

func row_text(r: Dictionary) -> String:
	var v = data[r["key"]]
	if r.has("labels"):
		return str(r["labels"][row_index(r)])
	if r.has("fmt"):
		return str(r["fmt"]) % v
	return str(v)

## 左右切换某一项的取值
func cycle(r: Dictionary, dir: int) -> void:
	var opts: Array = r["opts"]
	var i := (row_index(r) + dir + opts.size()) % opts.size()
	data[r["key"]] = opts[i]
	if r["key"] == "preset":
		_apply_preset(i)
	else:
		data["preset"] = "自定义"
	apply()
	save()

func _apply_preset(i: int) -> void:
	if not PRESETS.has(i):
		return
	for k in PRESETS[i].keys():
		data[k] = PRESETS[i][k]

func apply() -> void:
	var vp := get_viewport()
	vp.scaling_3d_scale = float(int(data["render_scale"])) / 100.0
	var msaa := int(data["msaa"])
	vp.msaa_3d = msaa
	vp.screen_space_aa = 1 if msaa > 0 else 0
	var sh := int(data["shadows"])
	if sun_light != null:
		sun_light.shadow_enabled = sh > 0
		if sh > 0:
			sun_light.directional_shadow_mode = int([0, 1, 2, 3][sh])
			sun_light.directional_shadow_max_distance = float([0.0, 35.0, 55.0, 70.0][sh])
	# 只对允许投影的那几盏生效：全部 24 盏都投影会有 24 张阴影图逐帧重绘
	for l in get_tree().get_nodes_in_group("lamps_shadow"):
		var sp := l as SpotLight3D
		if sp == null:
			continue
		sp.shadow_enabled = sh > 0
	if world_env != null:
		world_env.volumetric_fog_enabled = bool(data["fog"])
		world_env.ssao_enabled = bool(data["ssao"])
		world_env.ssil_enabled = bool(data["ssao"])
		world_env.glow_enabled = bool(data["glow"])
	if reflection_probe != null:
		# Godot 4.7 的 ReflectionProbe 只剩 UPDATE_ONCE / UPDATE_ALWAYS，没有禁用档；
		# 关闭就隐藏探针并把强度归零，开启时轻微挪动位置强制重新烘一次立方体贴图
		var on_ref: bool = bool(data["reflections"])
		reflection_probe.visible = on_ref
		reflection_probe.intensity = 0.8 if on_ref else 0.0
		if on_ref:
			_probe_nudge = -_probe_nudge if _probe_nudge != 0.0 else 0.002
			reflection_probe.position = _probe_base + Vector3(_probe_nudge, 0.0, 0.0)
	Engine.max_fps = int(data["max_fps"])
	AudioServer.set_bus_volume_db(0, linear_to_db(maxf(float(int(data["volume"])) / 100.0, 0.001)))
	if player != null:
		player.base_fov = float(int(data["fov"]))
		player.peek_roll_deg = float(int(data["peek_deg"]))
	if hud != null:
		hud.show_fps = bool(data["show_fps"])
	if fx != null:
		fx.decals_enabled = bool(data["decals"])
