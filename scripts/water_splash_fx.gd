class_name WaterSplashFX
extends Node3D
## Crisp glassy water spray system — NO puffy smoke clouds!
## Uses fast outward-and-backward V-spray water streaks + fine ballistic droplets
## with TWO separate low-volume real WAV recordings:
##   car_tire_spray.wav (tires) & foot_splash.wav (footsteps).

const MAX_DROPS := 112
const MAX_SHEETS := 64

const CAR_SPLASH_SFX := "res://assets/audio/car_tire_spray.wav"
const FOOT_SPLASH_SFX := "res://assets/audio/foot_splash.wav"
const TEX_DROPS := "res://assets/splash/dirt_02.png"
const TEX_SHEET := "res://assets/splash/spark_06.png"

class Pool:
	var mm: MultiMesh
	var inst: MultiMeshInstance3D
	var pos: PackedVector3Array = []
	var vel: PackedVector3Array = []
	var life: PackedFloat32Array = []
	var max_life: PackedFloat32Array = []
	var scale_base: PackedFloat32Array = []
	var cursor: int = 0
	var count: int = 0
	func init_pool(parent: Node3D, p_count: int, quad_sz: Vector2, tex_path: String, use_additive: bool) -> void:
		count = p_count
		pos.resize(count); vel.resize(count); life.resize(count); max_life.resize(count); scale_base.resize(count)
		mm = MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.instance_count = count
		var q := QuadMesh.new()
		q.size = quad_sz
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		mat.vertex_color_use_as_albedo = true
		mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
		if use_additive:
			mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		if ResourceLoader.exists(tex_path):
			mat.albedo_texture = load(tex_path) as Texture2D
		q.material = mat
		mm.mesh = q
		for i in range(count):
			life[i] = 0.0
			max_life[i] = 0.25
			scale_base[i] = 1.0
			mm.set_instance_transform(i, Transform3D(Basis.IDENTITY.scaled(Vector3.ZERO), Vector3(0, -100, 0)))
			mm.set_instance_color(i, Color(1, 1, 1, 0))
		inst = MultiMeshInstance3D.new()
		inst.multimesh = mm
		inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		parent.add_child(inst)

var _drops: Pool
var _sheets: Pool
var _car_audio: AudioStreamPlayer3D
var _foot_audio: AudioStreamPlayer3D
var _car_cooldown: float = 0.0
var _foot_cooldown: float = 0.0

func _ready() -> void:
	name = "WaterSplashFX"
	# Fine crisp water droplet flecks (short lifetime, glassy highlight)
	_drops = Pool.new()
	_drops.init_pool(self, MAX_DROPS, Vector2(0.18, 0.26), TEX_DROPS, false)
	# Thin bright directional V-spray water sheets shooting outward/backward from tires
	_sheets = Pool.new()
	_sheets.init_pool(self, MAX_SHEETS, Vector2(0.16, 0.56), TEX_SHEET, true)

	_car_audio = AudioStreamPlayer3D.new()
	_car_audio.name = "CarSplashAudio"
	if ResourceLoader.exists(CAR_SPLASH_SFX):
		_car_audio.stream = load(CAR_SPLASH_SFX) as AudioStream
	_car_audio.max_distance = 22.0
	_car_audio.volume_db = -32.0
	add_child(_car_audio)

	_foot_audio = AudioStreamPlayer3D.new()
	_foot_audio.name = "FootSplashAudio"
	if ResourceLoader.exists(FOOT_SPLASH_SFX):
		_foot_audio.stream = load(FOOT_SPLASH_SFX) as AudioStream
	_foot_audio.max_distance = 14.0
	_foot_audio.volume_db = -34.0
	add_child(_foot_audio)

func emit_splash(world_pos: Vector3, dir_hint: Vector3, intensity: float, is_wake: bool = false, count: int = 5) -> void:
	emit_car_splash(world_pos, dir_hint, intensity, is_wake, count)

## Crisp low-angle V-shaped tire water spray fan (never hovering grey smoke!)
func emit_car_splash(world_pos: Vector3, dir_hint: Vector3, intensity: float, is_wake: bool = false, count: int = 6) -> void:
	if intensity <= 0.04:
		return
	var fwd := dir_hint.normalized() if dir_hint.length_squared() > 0.01 else Vector3.FORWARD
	var lat := Vector3(-fwd.z, 0.0, fwd.x).normalized()
	var sc := clampf(intensity, 0.35, 1.35)

	# Outward-and-backward V-spray water ribbons low near the asphalt/waterline
	for _i in range(clampi(int(ceil(count * 0.65)), 2, 6)):
		var idx := _sheets.cursor
		_sheets.cursor = (_sheets.cursor + 1) % _sheets.count
		var side := -1.0 if randf() < 0.5 else 1.0
		_sheets.pos[idx] = world_pos + lat * (side * randf_range(0.06, 0.20)) + Vector3.UP * 0.05
		_sheets.vel[idx] = lat * (side * randf_range(2.2, 4.4) * sc) + Vector3.UP * randf_range(1.1, 2.2) - fwd * (randf_range(2.4, 5.2) * sc)
		_sheets.max_life[idx] = randf_range(0.16, 0.28 if is_wake else 0.24)
		_sheets.life[idx] = _sheets.max_life[idx]
		_sheets.scale_base[idx] = randf_range(0.7, 1.15) * sc

	# Fine crisp splashing water droplets arcing off the tire contact patch
	for _i in range(clampi(count, 3, 10)):
		var idx := _drops.cursor
		_drops.cursor = (_drops.cursor + 1) % _drops.count
		var side := -1.0 if randf() < 0.5 else 1.0
		_drops.pos[idx] = world_pos + lat * (side * randf_range(0.05, 0.22)) + Vector3.UP * 0.06
		_drops.vel[idx] = lat * (side * randf_range(1.6, 3.8) * sc) + Vector3.UP * randf_range(1.8, 3.6) - fwd * (randf_range(1.4, 3.8) * sc)
		_drops.max_life[idx] = randf_range(0.20, 0.36)
		_drops.life[idx] = _drops.max_life[idx]
		_drops.scale_base[idx] = randf_range(0.65, 1.25)

	if _car_cooldown <= 0.0 and _car_audio != null and _car_audio.stream != null and is_inside_tree():
		_car_audio.global_position = world_pos
		_car_audio.pitch_scale = randf_range(0.88, 1.10)
		_car_audio.volume_db = lerpf(-34.0, -28.0, clampf(intensity, 0.0, 1.0))
		_car_audio.play()
		_car_cooldown = 0.52 if is_wake else 0.62

## Small crisp footstep puddle splash
func emit_foot_splash(world_pos: Vector3, dir_hint: Vector3, intensity: float = 0.65) -> void:
	if intensity <= 0.04:
		return
	var fwd := dir_hint.normalized() if dir_hint.length_squared() > 0.01 else Vector3.FORWARD
	var lat := Vector3(-fwd.z, 0.0, fwd.x).normalized()
	var sc := clampf(intensity * 0.55, 0.25, 0.65)

	for _i in range(5):
		var idx := _drops.cursor
		_drops.cursor = (_drops.cursor + 1) % _drops.count
		var side := -1.0 if randf() < 0.5 else 1.0
		_drops.pos[idx] = world_pos + lat * (side * randf_range(0.03, 0.12)) + Vector3.UP * 0.04
		_drops.vel[idx] = lat * (side * randf_range(0.7, 1.6) * sc) + Vector3.UP * randf_range(1.4, 2.5) - fwd * 0.4
		_drops.max_life[idx] = randf_range(0.18, 0.30)
		_drops.life[idx] = _drops.max_life[idx]
		_drops.scale_base[idx] = randf_range(0.45, 0.72)

	if _foot_cooldown <= 0.0 and _foot_audio != null and _foot_audio.stream != null and is_inside_tree():
		_foot_audio.global_position = world_pos
		_foot_audio.pitch_scale = randf_range(0.95, 1.18)
		_foot_audio.volume_db = lerpf(-36.0, -30.0, clampf(intensity, 0.0, 1.0))
		_foot_audio.play()
		_foot_cooldown = 0.38

func tick(dt: float, daylight: float) -> void:
	_car_cooldown = maxf(0.0, _car_cooldown - dt)
	_foot_cooldown = maxf(0.0, _foot_cooldown - dt)
	# Cool glassy cyan-white water tint (never muddy grey smoke!)
	var drop_col := Color(0.36, 0.48, 0.62).lerp(Color(0.86, 0.94, 1.0), daylight)
	var sheet_col := Color(0.28, 0.42, 0.58).lerp(Color(0.78, 0.90, 1.0), daylight)
	_tick_pool(_drops, dt, drop_col, -14.5, 0.75, 0.55, 0.85)
	_tick_pool(_sheets, dt, sheet_col, -12.0, 0.65, 1.05, 0.48)

func _tick_pool(p: Pool, dt: float, col: Color, grav_y: float, sc0: float, sc1: float, alpha_max: float) -> void:
	for i in range(p.count):
		if p.life[i] <= 0.0:
			continue
		p.life[i] -= dt
		if p.life[i] <= 0.0:
			p.mm.set_instance_transform(i, Transform3D(Basis.IDENTITY.scaled(Vector3.ZERO), Vector3(0, -100, 0)))
			p.mm.set_instance_color(i, Color(col.r, col.g, col.b, 0.0))
			continue
		p.vel[i].y += grav_y * dt
		p.pos[i] += p.vel[i] * dt
		var t := clampf(1.0 - (p.life[i] / maxf(p.max_life[i], 0.01)), 0.0, 1.0)
		var sc := p.scale_base[i] * lerpf(sc0, sc1, t)
		var alpha := (1.0 - t * t) * alpha_max
		p.mm.set_instance_transform(i, Transform3D(Basis.IDENTITY.scaled(Vector3(sc, sc, sc)), p.pos[i]))
		p.mm.set_instance_color(i, Color(col.r, col.g, col.b, alpha))
