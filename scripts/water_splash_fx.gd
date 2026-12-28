class_name WaterSplashFX
extends Node3D
## Layered photorealistic water splash system using downloaded CC0 transparent particle textures
## (mist aerosol plume + scattered droplet bursts + directional spray streaks)
## and TWO distinct real WAV recordings: car_splash.wav (tires) & foot_splash.wav (footsteps).

const MAX_MIST := 56
const MAX_DROPS := 96
const MAX_STREAKS := 48

const CAR_SPLASH_SFX := "res://assets/audio/car_tire_spray.wav"
const FOOT_SPLASH_SFX := "res://assets/audio/foot_splash.wav"
const TEX_MIST := "res://assets/splash/smoke_04.png"
const TEX_DROPS := "res://assets/splash/dirt_02.png"
const TEX_STREAK := "res://assets/splash/spark_06.png"

class ParticlePool:
	var mm: MultiMesh
	var inst: MultiMeshInstance3D
	var pos: PackedVector3Array = []
	var vel: PackedVector3Array = []
	var life: PackedFloat32Array = []
	var max_life: PackedFloat32Array = []
	var scale_base: PackedFloat32Array = []
	var cursor: int = 0
	var count: int = 0
	func init_pool(parent: Node3D, p_count: int, quad_sz: Vector2, tex_path: String, base_alpha: float) -> void:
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
		mat.albedo_color = Color(0.88, 0.94, 1.0, base_alpha)
		if ResourceLoader.exists(tex_path):
			mat.albedo_texture = load(tex_path) as Texture2D
		q.material = mat
		mm.mesh = q
		for i in range(count):
			life[i] = 0.0
			max_life[i] = 0.5
			scale_base[i] = 1.0
			mm.set_instance_transform(i, Transform3D(Basis.IDENTITY.scaled(Vector3.ZERO), Vector3(0, -100, 0)))
			mm.set_instance_color(i, Color(1, 1, 1, 0))
		inst = MultiMeshInstance3D.new()
		inst.multimesh = mm
		inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		parent.add_child(inst)

var _mist: ParticlePool
var _drops: ParticlePool
var _streaks: ParticlePool
var _car_audio: AudioStreamPlayer3D
var _foot_audio: AudioStreamPlayer3D
var _car_cooldown: float = 0.0
var _foot_cooldown: float = 0.0

func _ready() -> void:
	name = "WaterSplashFX"
	_mist = ParticlePool.new()
	_mist.init_pool(self, MAX_MIST, Vector2(0.88, 0.88), TEX_MIST, 0.55)
	_drops = ParticlePool.new()
	_drops.init_pool(self, MAX_DROPS, Vector2(0.46, 0.58), TEX_DROPS, 0.82)
	_streaks = ParticlePool.new()
	_streaks.init_pool(self, MAX_STREAKS, Vector2(0.28, 0.72), TEX_STREAK, 0.76)

	_car_audio = AudioStreamPlayer3D.new()
	_car_audio.name = "CarSplashAudio"
	if ResourceLoader.exists(CAR_SPLASH_SFX):
		_car_audio.stream = load(CAR_SPLASH_SFX) as AudioStream
	_car_audio.max_distance = 32.0
	_car_audio.volume_db = -14.0
	add_child(_car_audio)

	_foot_audio = AudioStreamPlayer3D.new()
	_foot_audio.name = "FootSplashAudio"
	if ResourceLoader.exists(FOOT_SPLASH_SFX):
		_foot_audio.stream = load(FOOT_SPLASH_SFX) as AudioStream
	_foot_audio.max_distance = 18.0
	_foot_audio.volume_db = -16.0
	add_child(_foot_audio)

## Backward-compatible generic wrapper (routes to car splash)
func emit_splash(world_pos: Vector3, dir_hint: Vector3, intensity: float, is_wake: bool = false, count: int = 5) -> void:
	emit_car_splash(world_pos, dir_hint, intensity, is_wake, count)

## Heavy vehicle tire splash: aerosol mist plume + scattered droplet burst + spray streaks + car_splash.wav
func emit_car_splash(world_pos: Vector3, dir_hint: Vector3, intensity: float, is_wake: bool = false, count: int = 5) -> void:
	if intensity <= 0.04:
		return
	var lat := Vector3(-dir_hint.z, 0.0, dir_hint.x)
	lat = lat.normalized() if lat.length_squared() > 0.01 else Vector3.RIGHT
	var sc := clampf(intensity, 0.35, 1.45)

	# 1) Aerosol mist puffs
	for _i in range(clampi(int(ceil(count * 0.5)), 1, 5)):
		var idx := _mist.cursor
		_mist.cursor = (_mist.cursor + 1) % _mist.count
		var side := -1.0 if randf() < 0.5 else 1.0
		_mist.pos[idx] = world_pos + lat * (side * randf_range(0.10, 0.35)) + Vector3.UP * 0.16
		_mist.vel[idx] = lat * (side * randf_range(0.7, 2.2) * sc) + Vector3.UP * (randf_range(0.9, 2.1) * sc) - dir_hint * randf_range(0.5, 1.8)
		_mist.max_life[idx] = randf_range(0.45, 0.82 if is_wake else 0.62)
		_mist.life[idx] = _mist.max_life[idx]
		_mist.scale_base[idx] = randf_range(0.85, 1.45) * sc

	# 2) High-detail scattered water droplets
	for _i in range(clampi(count, 2, 10)):
		var idx := _drops.cursor
		_drops.cursor = (_drops.cursor + 1) % _drops.count
		var side := -1.0 if randf() < 0.5 else 1.0
		_drops.pos[idx] = world_pos + lat * (side * randf_range(0.06, 0.28)) + Vector3.UP * 0.10
		_drops.vel[idx] = lat * (side * randf_range(1.1, 3.6) * sc) + Vector3.UP * (randf_range(2.2, 4.8) * sc) - dir_hint * randf_range(0.8, 2.8)
		_drops.max_life[idx] = randf_range(0.32, 0.58)
		_drops.life[idx] = _drops.max_life[idx]
		_drops.scale_base[idx] = randf_range(0.7, 1.35) * sc

	# 3) Fast directional spray streaks
	for _i in range(clampi(int(ceil(count * 0.5)), 1, 4)):
		var idx := _streaks.cursor
		_streaks.cursor = (_streaks.cursor + 1) % _streaks.count
		var side := -1.0 if randf() < 0.5 else 1.0
		_streaks.pos[idx] = world_pos + lat * (side * randf_range(0.08, 0.26)) + Vector3.UP * 0.14
		_streaks.vel[idx] = lat * (side * randf_range(1.4, 3.8) * sc) + Vector3.UP * (randf_range(2.6, 5.2) * sc) - dir_hint * randf_range(0.6, 2.4)
		_streaks.max_life[idx] = randf_range(0.22, 0.38)
		_streaks.life[idx] = _streaks.max_life[idx]
		_streaks.scale_base[idx] = randf_range(0.8, 1.3) * sc

	if _car_cooldown <= 0.0 and _car_audio != null and _car_audio.stream != null and is_inside_tree():
		_car_audio.global_position = world_pos
		_car_audio.pitch_scale = randf_range(0.88, 1.10)
		_car_audio.volume_db = lerpf(-22.0, -13.5, clampf(intensity, 0.0, 1.0))
		_car_audio.play()
		_car_cooldown = 0.48 if is_wake else 0.56

## Crisp smaller on-foot puddle splash: light droplet burst + subtle mist + foot_splash.wav
func emit_foot_splash(world_pos: Vector3, dir_hint: Vector3, intensity: float = 0.65) -> void:
	if intensity <= 0.04:
		return
	var lat := Vector3(-dir_hint.z, 0.0, dir_hint.x)
	lat = lat.normalized() if lat.length_squared() > 0.01 else Vector3.RIGHT
	var sc := clampf(intensity * 0.58, 0.25, 0.72)

	for _i in range(4):
		var idx := _drops.cursor
		_drops.cursor = (_drops.cursor + 1) % _drops.count
		var side := -1.0 if randf() < 0.5 else 1.0
		_drops.pos[idx] = world_pos + lat * (side * randf_range(0.04, 0.16)) + Vector3.UP * 0.06
		_drops.vel[idx] = lat * (side * randf_range(0.6, 1.7) * sc) + Vector3.UP * (randf_range(1.6, 3.0) * sc) - dir_hint * 0.3
		_drops.max_life[idx] = randf_range(0.24, 0.42)
		_drops.life[idx] = _drops.max_life[idx]
		_drops.scale_base[idx] = randf_range(0.45, 0.75)

	for _i in range(2):
		var idx := _mist.cursor
		_mist.cursor = (_mist.cursor + 1) % _mist.count
		_mist.pos[idx] = world_pos + Vector3(randf_range(-0.12, 0.12), 0.10, randf_range(-0.12, 0.12))
		_mist.vel[idx] = Vector3(randf_range(-0.4, 0.4), randf_range(0.6, 1.3), randf_range(-0.4, 0.4))
		_mist.max_life[idx] = randf_range(0.32, 0.52)
		_mist.life[idx] = _mist.max_life[idx]
		_mist.scale_base[idx] = randf_range(0.42, 0.68)

	if _foot_cooldown <= 0.0 and _foot_audio != null and _foot_audio.stream != null and is_inside_tree():
		_foot_audio.global_position = world_pos
		_foot_audio.pitch_scale = randf_range(0.95, 1.18)
		_foot_audio.volume_db = lerpf(-24.0, -15.5, clampf(intensity, 0.0, 1.0))
		_foot_audio.play()
		_foot_cooldown = 0.34

func tick(dt: float, daylight: float) -> void:
	_car_cooldown = maxf(0.0, _car_cooldown - dt)
	_foot_cooldown = maxf(0.0, _foot_cooldown - dt)
	var base_col := Color(0.28, 0.34, 0.42).lerp(Color(0.92, 0.96, 1.0), daylight)
	_tick_pool(_mist, dt, base_col, -2.2, 0.65, 1.75)
	_tick_pool(_drops, dt, base_col, -11.8, 0.85, 0.95)
	_tick_pool(_streaks, dt, base_col, -9.5, 0.75, 1.15)

func _tick_pool(p: ParticlePool, dt: float, col: Color, grav_y: float, grow_start: float, grow_end: float) -> void:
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
		var sc := p.scale_base[i] * lerpf(grow_start, grow_end, t)
		var alpha := sin(clampf(t * 1.15, 0.0, 1.0) * PI * 0.5) * (1.0 - t) * 0.78
		p.mm.set_instance_transform(i, Transform3D(Basis.IDENTITY.scaled(Vector3(sc, sc, sc)), p.pos[i]))
		p.mm.set_instance_color(i, Color(col.r, col.g, col.b, alpha))
