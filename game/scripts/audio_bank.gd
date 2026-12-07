extends Node
## 音频库：加载合成音效、混响总线、3D 声源

var streams: Dictionary = {}
var _rng := RandomNumberGenerator.new()
var _ui_players: Array[AudioStreamPlayer] = []
var _ui_idx := 0

## 枪声/弹着/脚步全部换成真实录音（许可见 docs/技术方案.md §9）
const VARIANTS := {
	"rifle_shot": ["rifle_shot_1"],
	"rifle_shot_far": ["rifle_shot_1"],
	"rifle_shot_suppressed": ["rifle_shot_suppressed_1", "rifle_shot_suppressed_2"],
	"footstep": ["footstep_1", "footstep_2", "footstep_3", "footstep_4"],
	"impact_concrete": ["impact_concrete_1", "impact_concrete_2", "impact_concrete_3"],
	"impact_metal": ["impact_metal_1", "impact_metal_2", "impact_metal_3"],
	"impact_wood": ["impact_wood_1", "impact_wood_2"],
	"impact_flesh": ["impact_flesh_1", "impact_flesh_2"],
	"whiz": ["whiz_1", "whiz_2", "whiz_3"],
	"shell": ["shell_1", "shell_2", "shell_3"],
	"player_hit": ["player_hit_1", "player_hit_2"],
}
const SINGLE := ["dry_fire", "mag_out", "mag_in", "bolt_rack", "ads_in", "land", "jump_takeoff", "hitmarker", "kill_confirm"]

func _ready() -> void:
	_rng.randomize()
	_setup_buses()
	for key in VARIANTS.keys():
		for n in VARIANTS[key]:
			_load(n)
	for n in SINGLE:
		_load(n)
	_load("amb_warehouse_loop")
	_load("music_tension_loop")
	for i in range(12):
		var p := AudioStreamPlayer.new()
		p.bus = "SFX"
		add_child(p)
		_ui_players.append(p)
	start_loop("amb_warehouse_loop", "Amb", -10.0)
	start_loop("music_tension_loop", "Amb", -16.0)

func _setup_buses() -> void:
	if AudioServer.get_bus_index("SFX") == -1:
		AudioServer.add_bus()
		var i := AudioServer.bus_count - 1
		AudioServer.set_bus_name(i, "SFX")
		AudioServer.set_bus_send(i, "Master")
		var rev := AudioEffectReverb.new()
		rev.room_size = 0.72
		rev.damping = 0.55
		rev.spread = 0.9
		rev.wet = 0.08
		rev.dry = 1.0
		rev.hipass = 0.15
		AudioServer.add_bus_effect(i, rev)
	if AudioServer.get_bus_index("World") == -1:
		AudioServer.add_bus()
		var i2 := AudioServer.bus_count - 1
		AudioServer.set_bus_name(i2, "World")
		AudioServer.set_bus_send(i2, "Master")
		var rev2 := AudioEffectReverb.new()
		rev2.room_size = 0.85
		rev2.damping = 0.5
		rev2.spread = 1.0
		rev2.wet = 0.16
		rev2.dry = 1.0
		rev2.hipass = 0.1
		AudioServer.add_bus_effect(i2, rev2)
	if AudioServer.get_bus_index("Amb") == -1:
		AudioServer.add_bus()
		var i3 := AudioServer.bus_count - 1
		AudioServer.set_bus_name(i3, "Amb")
		AudioServer.set_bus_send(i3, "Master")
	if AudioServer.get_bus_index("UI") == -1:
		AudioServer.add_bus()
		var i4 := AudioServer.bus_count - 1
		AudioServer.set_bus_name(i4, "UI")
		AudioServer.set_bus_send(i4, "Master")
	# 消音枪声：低通 + 轻混响，听感是闷响而不是爆裂
	if AudioServer.get_bus_index("SUB") == -1:
		AudioServer.add_bus()
		var i5 := AudioServer.bus_count - 1
		AudioServer.set_bus_name(i5, "SUB")
		AudioServer.set_bus_send(i5, "Master")
		var lp := AudioEffectLowPassFilter.new()
		# 消音枪走低通总线：录音本身已经是闷响，这里再压一点就够，别压死
		lp.cutoff_hz = 1200.0
		lp.resonance = 0.15
		AudioServer.add_bus_effect(i5, lp)
		var rev3 := AudioEffectReverb.new()
		rev3.room_size = 0.5
		rev3.damping = 0.8
		rev3.spread = 0.9
		rev3.wet = 0.14
		rev3.dry = 1.0
		rev3.hipass = 0.05
		AudioServer.add_bus_effect(i5, rev3)

func _load(n: String) -> void:
	# 同一个键可能是 wav 也可能是 ogg，按顺序找
	for ext in [".wav", ".ogg", ".mp3"]:
		var p := "res://assets/audio/%s%s" % [n, ext]
		if ResourceLoader.exists(p):
			streams[n] = load(p)
			return

func pick(key: String) -> AudioStream:
	var arr: Array = VARIANTS.get(key, [key])
	# 只在真实存在的变体里挑，缺文件就跳过，不要随机到空
	var avail: Array = []
	for n in arr:
		if streams.has(n):
			avail.append(n)
	if avail.is_empty():
		return null
	var n: String = avail[_rng.randi() % avail.size()]
	return streams[n]

func play_ui(key: String, volume_db: float = 0.0, pitch: float = 1.0, bus: String = "SFX") -> void:
	var s := pick(key)
	if s == null:
		return
	var p := _ui_players[_ui_idx]
	_ui_idx = (_ui_idx + 1) % _ui_players.size()
	p.stream = s
	p.volume_db = volume_db
	p.pitch_scale = pitch * _rng.randf_range(0.97, 1.03)
	p.bus = bus
	p.play()

## 空间音效：返回播放器，播放后自动回收
func play_at(key: String, pos: Vector3, volume_db: float = 0.0, pitch: float = 1.0, max_dist: float = 60.0) -> void:
	var s := pick(key)
	if s == null:
		return
	var p := AudioStreamPlayer3D.new()
	p.stream = s
	p.volume_db = volume_db
	p.pitch_scale = pitch * _rng.randf_range(0.95, 1.05)
	p.unit_size = 6.0
	p.max_distance = max_dist
	p.bus = "World"
	p.attenuation_filter_cutoff_hz = 9000.0
	add_child(p)
	p.global_position = pos
	p.finished.connect(p.queue_free)
	p.play()

func start_loop(n: String, bus: String, volume_db: float) -> void:
	if not streams.has(n):
		return
	var s: AudioStream = streams[n]
	if s is AudioStreamWAV:
		s.loop_mode = AudioStreamWAV.LOOP_FORWARD
		s.loop_begin = 0
		var bytes_per_frame := (2 if s.format == AudioStreamWAV.FORMAT_16_BITS else 1) * (2 if s.stereo else 1)
		s.loop_end = s.data.size() / bytes_per_frame
	var p := AudioStreamPlayer.new()
	p.stream = s
	p.bus = bus
	p.volume_db = volume_db
	add_child(p)
	p.play()
