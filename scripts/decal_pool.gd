class_name DecalPool
extends Node3D
## Pooled PBR Decal manager for persistent mud/sand footprints and off-road tire tracks.
## Uses normal-mapped Decal nodes (never flat sprites) with bounded pool for steady FPS.

const MAX_FOOTPRINTS := 48
const MAX_TIRE_TRACKS := 72

var _footprint_pool: Array[Decal] = []
var _footprint_idx: int = 0
var _tire_pool: Array[Decal] = []
var _tire_idx: int = 0
var _foot_albedo: ImageTexture
var _foot_normal: ImageTexture
var _tire_albedo: ImageTexture
var _tire_normal: ImageTexture

func _ready() -> void:
	name = "DecalPool"
	_generate_textures()
	_preallocate()

func _generate_textures() -> void:
	# Boot footprint albedo + subtle bevel normal map (32x48)
	var fw := 32
	var fh := 48
	var f_img := Image.create(fw, fh, false, Image.FORMAT_RGBA8)
	var f_nrm := Image.create(fw, fh, false, Image.FORMAT_RGBA8)
	for y in range(fh):
		for x in range(fw):
			var u := (float(x) / float(fw - 1)) * 2.0 - 1.0
			var v := (float(y) / float(fh - 1)) * 2.0 - 1.0
			# Forefoot oval + heel oval
			var d_fore := Vector2(u * 1.15, (v + 0.34) * 1.9).length()
			var d_heel := Vector2(u * 1.35, (v - 0.56) * 2.5).length()
			var tread := 0.85 + 0.15 * sin(v * 28.0)
			var mask := clampf(maxf(1.0 - smoothstep(0.55, 0.92, d_fore), 1.0 - smoothstep(0.45, 0.85, d_heel)) * tread, 0.0, 1.0)
			f_img.set_pixel(x, y, Color(0.16, 0.11, 0.07, mask * 0.72))
			var nx := clampf(0.5 + u * 0.25 * mask, 0.0, 1.0)
			var ny := clampf(0.5 + sin(v * 28.0) * 0.18 * mask, 0.0, 1.0)
			f_nrm.set_pixel(x, y, Color(nx, ny, 0.92, mask))
	_foot_albedo = ImageTexture.create_from_image(f_img)
	_foot_normal = ImageTexture.create_from_image(f_nrm)

	# Tire tread track albedo + normal map (32x64)
	var tw := 32
	var th := 64
	var t_img := Image.create(tw, th, false, Image.FORMAT_RGBA8)
	var t_nrm := Image.create(tw, th, false, Image.FORMAT_RGBA8)
	for y in range(th):
		for x in range(tw):
			var u := (float(x) / float(tw - 1)) * 2.0 - 1.0
			var v := float(y) / float(th - 1)
			var edge := 1.0 - smoothstep(0.72, 0.98, absf(u))
			var rib: float = 0.65 + 0.35 * (1.0 if absf(fposmod(u * 3.0, 1.0) - 0.5) >= 0.12 else 0.0)
			var chevron := 0.72 + 0.28 * sin((v * 14.0 + absf(u) * 1.4) * TAU)
			var alpha := clampf(edge * rib * chevron * 0.58, 0.0, 0.68)
			t_img.set_pixel(x, y, Color(0.14, 0.10, 0.06, alpha))
			var nx := clampf(0.5 + sin(u * 18.0) * 0.18 * edge, 0.0, 1.0)
			var ny := clampf(0.5 + cos(v * 28.0) * 0.16 * edge, 0.0, 1.0)
			t_nrm.set_pixel(x, y, Color(nx, ny, 0.92, alpha))
	_tire_albedo = ImageTexture.create_from_image(t_img)
	_tire_normal = ImageTexture.create_from_image(t_nrm)

func _preallocate() -> void:
	for i in range(MAX_FOOTPRINTS):
		var d := Decal.new()
		d.name = "FootprintDecal_%d" % i
		d.size = Vector3(0.28, 0.45, 0.42)
		d.texture_albedo = _foot_albedo
		d.texture_normal = _foot_normal
		d.normal_fade = 0.35
		d.upper_fade = 0.3
		d.lower_fade = 0.3
		d.visible = false
		add_child(d)
		_footprint_pool.append(d)
	for i in range(MAX_TIRE_TRACKS):
		var d := Decal.new()
		d.name = "TireTrackDecal_%d" % i
		d.size = Vector3(0.38, 0.55, 1.35)
		d.texture_albedo = _tire_albedo
		d.texture_normal = _tire_normal
		d.normal_fade = 0.35
		d.upper_fade = 0.3
		d.lower_fade = 0.3
		d.visible = false
		add_child(d)
		_tire_pool.append(d)

func stamp_footprint(world_pos: Vector3, yaw: float, is_left: bool, surface_id: String) -> void:
	if _footprint_pool.is_empty():
		return
	var d := _footprint_pool[_footprint_idx]
	_footprint_idx = (_footprint_idx + 1) % _footprint_pool.size()
	var side := -0.14 if is_left else 0.14
	var right_v := Vector3(cos(yaw), 0.0, -sin(yaw))
	d.global_position = world_pos + right_v * side + Vector3.UP * 0.06
	d.rotation = Vector3(0.0, yaw + (0.06 if is_left else -0.06), 0.0)
	d.modulate = Color(0.22, 0.15, 0.09, 0.85) if surface_id == "mud" else (Color(0.54, 0.44, 0.28, 0.72) if surface_id == "sand" else Color(0.34, 0.24, 0.15, 0.65))
	d.visible = true

func stamp_tire_track(world_pos: Vector3, yaw: float, surface_id: String) -> void:
	if _tire_pool.is_empty():
		return
	var d := _tire_pool[_tire_idx]
	_tire_idx = (_tire_idx + 1) % _tire_pool.size()
	d.global_position = world_pos + Vector3.UP * 0.08
	d.rotation = Vector3(0.0, yaw, 0.0)
	d.modulate = Color(0.18, 0.12, 0.07, 0.82) if surface_id == "mud" else (Color(0.48, 0.39, 0.25, 0.68) if surface_id == "sand" else Color(0.28, 0.20, 0.12, 0.58))
	d.visible = true

func clear_all() -> void:
	for d in _footprint_pool:
		d.visible = false
	for d in _tire_pool:
		d.visible = false
