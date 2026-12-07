extends RefCounted
## 材质库：PBR 贴图加载 + 世界三平面映射 + 程序化材质

var _cache: Dictionary = {}
var fx_dir := "res://assets/fx/"

func _tex(path: String) -> Texture2D:
	if ResourceLoader.exists(path):
		return load(path)
	return null

func tex(id: String, map: String) -> Texture2D:
	return _tex("res://assets/textures/%s/%s_%s.jpg" % [id, id, map])

func has_pbr(id: String) -> bool:
	return tex(id, "diff") != null

func pbr(id: String, tile: float, opts: Dictionary = {}) -> StandardMaterial3D:
	var key := "pbr|%s|%s|%s" % [id, str(tile), str(opts)]
	if _cache.has(key):
		return _cache[key]
	var m := StandardMaterial3D.new()
	var diff := tex(id, "diff")
	if diff == null:
		push_warning("缺少贴图: " + id)
		m.albedo_color = opts.get("fallback", Color(0.45, 0.45, 0.45))
		m.roughness = opts.get("roughness", 0.8)
	else:
		m.albedo_texture = diff
		m.albedo_color = opts.get("tint", Color.WHITE)
		var arm := tex(id, "arm")
		if arm != null:
			m.ao_enabled = true
			m.ao_texture = arm
			m.ao_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
			m.roughness_texture = arm
			m.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_GREEN
			m.metallic_texture = arm
			m.metallic_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_BLUE
			m.metallic = 1.0
		else:
			var r := tex(id, "rough")
			if r != null:
				m.roughness_texture = r
				m.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
			var ao := tex(id, "ao")
			if ao != null:
				m.ao_enabled = true
				m.ao_texture = ao
				m.ao_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
			m.metallic = opts.get("metallic", 0.0)
		m.roughness = opts.get("roughness", 1.0)
		var n := tex(id, "nor_gl")
		if n != null:
			m.normal_enabled = true
			m.normal_texture = n
			m.normal_scale = opts.get("normal_scale", 1.0)
		m.uv1_triplanar = true
		m.uv1_world_triplanar = true
		m.uv1_scale = Vector3.ONE / tile
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	_cache[key] = m
	return m

## 用特效目录里的程序化贴图做世界三平面材质（纸箱、警示条等）
func fx_world(file: String, tile: float, roughness: float, tint: Color = Color.WHITE, metallic: float = 0.0) -> StandardMaterial3D:
	var key := "fxw|%s|%s|%s|%s|%s" % [file, str(tile), str(roughness), str(tint), str(metallic)]
	if _cache.has(key):
		return _cache[key]
	var m := StandardMaterial3D.new()
	m.albedo_texture = fx_tex(file)
	m.albedo_color = tint
	m.roughness = roughness
	m.metallic = metallic
	m.uv1_triplanar = true
	m.uv1_world_triplanar = true
	m.uv1_scale = Vector3.ONE / tile
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	_cache[key] = m
	return m

## 刷漆金属：纯色 + 细微粗糙度/法线细节（世界三平面）
func painted_metal(color: Color, roughness: float, metallic: float = 0.3, tile: float = 1.0) -> StandardMaterial3D:
	var key := "pm|%s|%s|%s|%s" % [str(color), str(roughness), str(metallic), str(tile)]
	if _cache.has(key):
		return _cache[key]
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = roughness
	m.metallic = metallic
	var r: Texture2D = fx_tex("gun_rough.png")
	var n: Texture2D = fx_tex("gun_n.png")
	if r != null:
		m.roughness_texture = r
		m.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
	if n != null:
		m.normal_enabled = true
		m.normal_texture = n
		m.normal_scale = 0.22
	m.uv1_triplanar = true
	m.uv1_world_triplanar = true
	m.uv1_scale = Vector3.ONE / tile
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	_cache[key] = m
	return m

func flat(color: Color, roughness: float = 0.6, metallic: float = 0.0, key: String = "") -> StandardMaterial3D:
	var k := "flat|%s|%s|%s|%s" % [str(color), str(roughness), str(metallic), key]
	if _cache.has(k):
		return _cache[k]
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = roughness
	m.metallic = metallic
	_cache[k] = m
	return m

## 枪械/金属小件：带贴图细节的金属
func gun_metal(color: Color, roughness: float, metallic: float, tile: float = 0.12) -> StandardMaterial3D:
	var key := "gun|%s|%s|%s|%s" % [str(color), str(roughness), str(metallic), str(tile)]
	if _cache.has(key):
		return _cache[key]
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = roughness
	m.metallic = metallic
	var r: Texture2D = fx_tex("gun_rough.png")
	var n: Texture2D = fx_tex("gun_n.png")
	if r != null:
		m.roughness_texture = r
		m.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
	if n != null:
		m.normal_enabled = true
		m.normal_texture = n
		m.normal_scale = 0.35
	m.uv1_triplanar = true
	m.uv1_scale = Vector3.ONE / tile
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	_cache[key] = m
	return m

func emissive(color: Color, energy: float) -> StandardMaterial3D:
	var key := "em|%s|%s" % [str(color), str(energy)]
	if _cache.has(key):
		return _cache[key]
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.emission_enabled = true
	m.emission = color
	m.emission_energy_multiplier = energy
	_cache[key] = m
	return m

func fx_tex(file: String) -> Texture2D:
	return _tex(fx_dir + file)

## 叠加混合的无光照特效材质（枪口焰、火花、曳光）
func additive(file: String, color: Color, energy: float = 1.0) -> StandardMaterial3D:
	var key := "add|%s|%s|%s" % [file, str(color), str(energy)]
	if _cache.has(key):
		return _cache[key]
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.albedo_texture = fx_tex(file)
	m.albedo_color = color
	m.disable_receive_shadows = true
	_cache[key] = m
	return m

## 普通透明的无光照材质（烟、尘、血雾）
func alpha_unshaded(file: String, color: Color) -> StandardMaterial3D:
	var key := "au|%s|%s" % [file, str(color)]
	if _cache.has(key):
		return _cache[key]
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.albedo_texture = fx_tex(file)
	m.albedo_color = color
	m.disable_receive_shadows = true
	_cache[key] = m
	return m

## 受光的透明贴花材质（弹孔、血迹）
func decal_tex(file: String, color: Color = Color.WHITE) -> StandardMaterial3D:
	var key := "dc|%s|%s" % [file, str(color)]
	if _cache.has(key):
		return _cache[key]
	var m := StandardMaterial3D.new()
	m.albedo_texture = fx_tex(file)
	m.albedo_color = color
	m.roughness = 0.9
	_cache[key] = m
	return m
