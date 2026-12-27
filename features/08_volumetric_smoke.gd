extends RefCounted

const MODULE_NAME := "volumetric_smoke"
const TITLE := "Volumetric Lit Smoke Plumes"

const SHADER_PATH := "res://shaders/volumetric_smoke.gdshader"

const DEFAULT_HOOD_OFFSET := Vector3(0.0, 0.80, -1.80)
const DEFAULT_REAR_WHEEL_L := Vector3(-0.98, 0.14, 1.56)
const DEFAULT_REAR_WHEEL_R := Vector3(0.98, 0.14, 1.56)
const DEFAULT_TAILLIGHT_OFFSET := Vector3(0.0, 0.96, 1.62)

var _shader: Shader = null

var _hood_smoke: GPUParticles3D = null
var _hood_process: ParticleProcessMaterial = null
var _hood_mat: ShaderMaterial = null

var _ember_particles: GPUParticles3D = null
var _ember_process: ParticleProcessMaterial = null
var _ember_mat: StandardMaterial3D = null

var _tire_smoke_l: GPUParticles3D = null
var _tire_smoke_r: GPUParticles3D = null
var _tire_process_l: ParticleProcessMaterial = null
var _tire_process_r: ParticleProcessMaterial = null
var _tire_mat: ShaderMaterial = null

var _last_car_pos := Vector3.ZERO
var _has_last_pos := false
var _was_paused := false


func init(ctx: Dictionary) -> void:
	dispose()

	var car_root := ctx.get("car_root") as Node3D
	var car_visual := ctx.get("car_visual") as Node3D
	var hood_parent: Node3D = car_visual if is_instance_valid(car_visual) else car_root
	var tire_parent: Node3D = car_root if is_instance_valid(car_root) else car_visual
	if not is_instance_valid(hood_parent) or not is_instance_valid(tire_parent):
		return

	if ResourceLoader.exists(SHADER_PATH):
		_shader = ResourceLoader.load(SHADER_PATH) as Shader
	if _shader == null:
		return

	var hood_pos := _resolve_hood_position(hood_parent)
	var rear_l_pos := _resolve_wheel_smoke_position(car_visual, tire_parent, "WheelRearL", DEFAULT_REAR_WHEEL_L)
	var rear_r_pos := _resolve_wheel_smoke_position(car_visual, tire_parent, "WheelRearR", DEFAULT_REAR_WHEEL_R)

	_setup_hood_smoke(hood_parent, hood_pos)
	_setup_ember_particles(hood_parent, hood_pos + Vector3(0.0, -0.03, 0.02))
	_setup_tire_smoke(tire_parent, rear_l_pos, rear_r_pos)

	if is_instance_valid(car_root) and car_root.is_inside_tree():
		_last_car_pos = car_root.global_position
		_has_last_pos = true

	update(ctx, 0.0)


func update(ctx: Dictionary, _dt: float) -> void:
	var paused := bool(ctx.get("paused", false))
	if paused:
		if not _was_paused:
			_set_particles_speed_scale(0.0)
			_was_paused = true
		return
	elif _was_paused:
		_set_particles_speed_scale(1.0)
		_was_paused = false

	var car_root := ctx.get("car_root") as Node3D
	var car_in_tree := is_instance_valid(car_root) and car_root.is_inside_tree()
	if car_in_tree:
		var cur_pos := car_root.global_position
		if _has_last_pos and cur_pos.distance_squared_to(_last_car_pos) > 400.0:
			_restart_all()
		_last_car_pos = cur_pos
		_has_last_pos = true

	var sun := ctx.get("sun") as DirectionalLight3D
	var sun_amount := clampf(float(ctx.get("sun_amount", 1.0)), 0.0, 1.0)
	var weather := clampf(float(ctx.get("weather", 0.0)), 0.0, 1.0)
	var elapsed := float(ctx.get("elapsed", 0.0))
	var health := clampf(float(ctx.get("health", 100.0)), 0.0, 100.0)
	var speed := float(ctx.get("speed", 0.0))
	var steering := clampf(float(ctx.get("steering", 0.0)), -1.0, 1.0)
	var drift := bool(ctx.get("drift", false))
	var brake := clampf(float(ctx.get("brake", 0.0)), 0.0, 1.0)

	var sun_dir := Vector3(0.3, 0.8, 0.4).normalized()
	var raw_sun_color := Color(0.95, 0.96, 1.0)
	if is_instance_valid(sun) and sun.is_inside_tree():
		sun_dir = sun.global_basis.z.normalized()
		raw_sun_color = sun.light_color

	var night_moon := Color(0.18, 0.26, 0.44)
	var eff_sun_color := night_moon.lerp(raw_sun_color, clampf(sun_amount * 1.35, 0.0, 1.0))
	var night_shadow := Color(0.06, 0.09, 0.16)
	var day_shadow := Color(0.28, 0.35, 0.46).lerp(Color(0.36, 0.40, 0.46), weather * 0.5)
	var eff_shadow := night_shadow.lerp(day_shadow, sun_amount)
	var eff_sss := lerpf(0.95, 0.55, weather * 0.65)

	var taillight_world := DEFAULT_TAILLIGHT_OFFSET
	if car_in_tree:
		taillight_world = car_root.to_global(DEFAULT_TAILLIGHT_OFFSET)

	var night_factor := clampf(1.0 - sun_amount, 0.0, 1.0)
	var brake_active := brake if speed >= -0.4 else maxf(brake, 0.6)
	var taillight_glow := night_factor * 0.45 + brake_active * lerpf(0.45, 2.35, night_factor)

	_apply_lighting_uniforms(_hood_mat, sun_dir, eff_sun_color, sun_amount, eff_shadow, eff_sss, taillight_world, taillight_glow)
	_apply_lighting_uniforms(_tire_mat, sun_dir, eff_sun_color, sun_amount, eff_shadow, eff_sss, taillight_world, taillight_glow)

	_update_hood_damage(health, speed, elapsed)
	_update_tire_drift(drift, speed, steering, weather)


func dispose() -> void:
	for node in [_hood_smoke, _ember_particles, _tire_smoke_l, _tire_smoke_r]:
		if is_instance_valid(node):
			node.queue_free()
	_hood_smoke = null
	_hood_process = null
	_hood_mat = null
	_ember_particles = null
	_ember_process = null
	_ember_mat = null
	_tire_smoke_l = null
	_tire_smoke_r = null
	_tire_process_l = null
	_tire_process_r = null
	_tire_mat = null
	_shader = null
	_has_last_pos = false
	_was_paused = false


func _setup_hood_smoke(parent: Node3D, local_pos: Vector3) -> void:
	_hood_mat = ShaderMaterial.new()
	_hood_mat.shader = _shader
	_hood_mat.set_shader_parameter("base_tint", Color(0.92, 0.95, 0.98))
	_hood_mat.set_shader_parameter("density_scale", 0.9)
	_hood_mat.set_shader_parameter("fbm_scale", 2.35)
	_hood_mat.set_shader_parameter("fbm_speed", 0.36)

	_hood_process = ParticleProcessMaterial.new()
	_hood_process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	_hood_process.emission_box_extents = Vector3(0.36, 0.05, 0.22)
	_hood_process.direction = Vector3(0.0, 0.85, 0.45)
	_hood_process.spread = 28.0
	_hood_process.initial_velocity_min = 1.2
	_hood_process.initial_velocity_max = 2.6
	_hood_process.gravity = Vector3(0.0, 2.4, 0.0)
	_hood_process.damping_min = 1.1
	_hood_process.damping_max = 1.9
	_hood_process.angle_min = -180.0
	_hood_process.angle_max = 180.0
	_hood_process.angular_velocity_min = -28.0
	_hood_process.angular_velocity_max = 28.0
	_hood_process.anim_offset_min = 0.0
	_hood_process.anim_offset_max = 1.0
	_hood_process.scale_min = 0.75
	_hood_process.scale_max = 1.25
	_hood_process.scale_curve = _make_scale_curve(0.45, 2.15)
	_hood_process.color_ramp = _make_smoke_alpha_ramp(0.88)

	var quad := QuadMesh.new()
	quad.size = Vector2(0.75, 0.75)
	quad.material = _hood_mat

	_hood_smoke = GPUParticles3D.new()
	_hood_smoke.name = "VolumetricHoodSmoke"
	_hood_smoke.position = local_pos
	_hood_smoke.amount = 140
	_hood_smoke.lifetime = 1.55
	_hood_smoke.local_coords = false
	_hood_smoke.emitting = false
	_hood_smoke.amount_ratio = 0.0
	_hood_smoke.visibility_aabb = AABB(Vector3(-24.0, -10.0, -24.0), Vector3(48.0, 32.0, 48.0))
	_hood_smoke.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_hood_smoke.process_material = _hood_process
	_hood_smoke.draw_pass_1 = quad
	parent.add_child(_hood_smoke)


func _setup_ember_particles(parent: Node3D, local_pos: Vector3) -> void:
	_ember_mat = StandardMaterial3D.new()
	_ember_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_ember_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	_ember_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_ember_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	_ember_mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	_ember_mat.billboard_keep_scale = true
	_ember_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_ember_mat.vertex_color_use_as_albedo = true
	_ember_mat.albedo_texture = _make_ember_texture()

	_ember_process = ParticleProcessMaterial.new()
	_ember_process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	_ember_process.emission_box_extents = Vector3(0.32, 0.05, 0.18)
	_ember_process.direction = Vector3(0.0, 0.92, 0.35)
	_ember_process.spread = 38.0
	_ember_process.initial_velocity_min = 1.8
	_ember_process.initial_velocity_max = 4.4
	_ember_process.gravity = Vector3(0.0, 1.8, 0.0)
	_ember_process.damping_min = 1.2
	_ember_process.damping_max = 2.4
	_ember_process.scale_min = 0.08
	_ember_process.scale_max = 0.24
	_ember_process.scale_curve = _make_scale_curve(1.0, 0.2)
	_ember_process.color_ramp = _make_ember_ramp()

	var quad := QuadMesh.new()
	quad.size = Vector2(0.45, 0.45)
	quad.material = _ember_mat

	_ember_particles = GPUParticles3D.new()
	_ember_particles.name = "HoodDamageEmbers"
	_ember_particles.position = local_pos
	_ember_particles.amount = 72
	_ember_particles.lifetime = 0.55
	_ember_particles.local_coords = false
	_ember_particles.emitting = false
	_ember_particles.amount_ratio = 0.0
	_ember_particles.visibility_aabb = AABB(Vector3(-16.0, -8.0, -16.0), Vector3(32.0, 24.0, 32.0))
	_ember_particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_ember_particles.process_material = _ember_process
	_ember_particles.draw_pass_1 = quad
	parent.add_child(_ember_particles)


func _setup_tire_smoke(parent: Node3D, left_pos: Vector3, right_pos: Vector3) -> void:
	_tire_mat = ShaderMaterial.new()
	_tire_mat.shader = _shader
	_tire_mat.set_shader_parameter("base_tint", Color(0.90, 0.92, 0.95))
	_tire_mat.set_shader_parameter("density_scale", 1.15)
	_tire_mat.set_shader_parameter("fbm_scale", 2.65)
	_tire_mat.set_shader_parameter("fbm_speed", 0.42)

	_tire_process_l = _make_tire_process_material()
	_tire_process_r = _make_tire_process_material()

	var quad := QuadMesh.new()
	quad.size = Vector2(0.76, 0.76)
	quad.material = _tire_mat

	_tire_smoke_l = _create_tire_emitter("TireSmokeL", left_pos, _tire_process_l, quad, parent)
	_tire_smoke_r = _create_tire_emitter("TireSmokeR", right_pos, _tire_process_r, quad, parent)


func _create_tire_emitter(emitter_name: String, local_pos: Vector3, proc: ParticleProcessMaterial, quad: QuadMesh, parent: Node3D) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.name = emitter_name
	p.position = local_pos
	p.amount = 110
	p.lifetime = 1.65
	p.local_coords = false
	p.emitting = false
	p.amount_ratio = 0.0
	p.visibility_aabb = AABB(Vector3(-24.0, -8.0, -24.0), Vector3(48.0, 24.0, 48.0))
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.process_material = proc
	p.draw_pass_1 = quad
	parent.add_child(p)
	return p


func _make_tire_process_material() -> ParticleProcessMaterial:
	var p := ParticleProcessMaterial.new()
	p.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	p.emission_box_extents = Vector3(0.16, 0.07, 0.16)
	p.direction = Vector3(0.0, 0.34, 0.94)
	p.spread = 24.0
	p.initial_velocity_min = 1.6
	p.initial_velocity_max = 3.6
	p.gravity = Vector3(0.0, 1.35, 0.0)
	p.damping_min = 2.0
	p.damping_max = 3.4
	p.angle_min = -180.0
	p.angle_max = 180.0
	p.angular_velocity_min = -36.0
	p.angular_velocity_max = 36.0
	p.anim_offset_min = 0.0
	p.anim_offset_max = 1.0
	p.scale_min = 0.75
	p.scale_max = 1.2
	p.scale_curve = _make_scale_curve(0.42, 2.45)
	p.color_ramp = _make_smoke_alpha_ramp(0.82)
	return p


func _update_hood_damage(health: float, speed: float, elapsed: float) -> void:
	if not is_instance_valid(_hood_smoke) or _hood_process == null or _hood_mat == null:
		return

	if health > 72.0:
		_hood_smoke.emitting = false
		_hood_smoke.amount_ratio = 0.0
	else:
		_hood_smoke.emitting = true
		var tint: Color
		var ratio: float
		var density: float
		var buoyancy: float
		var scale_lo: float
		var scale_hi: float

		if health >= 45.0:
			# 72% -> 45%: light white steam
			var t := clampf((72.0 - health) / 27.0, 0.0, 1.0)
			tint = Color(0.95, 0.97, 1.0).lerp(Color(0.82, 0.85, 0.88), t)
			ratio = lerpf(0.18, 0.52, t)
			density = lerpf(0.70, 0.95, t)
			buoyancy = lerpf(2.8, 2.3, t)
			scale_lo = lerpf(0.55, 0.72, t)
			scale_hi = lerpf(0.90, 1.15, t)
		elif health >= 18.0:
			# 45% -> 18%: dense grey smoke
			var t := clampf((45.0 - health) / 27.0, 0.0, 1.0)
			tint = Color(0.60, 0.62, 0.65).lerp(Color(0.30, 0.31, 0.33), t)
			ratio = lerpf(0.52, 0.82, t)
			density = lerpf(1.05, 1.35, t)
			buoyancy = lerpf(2.2, 1.85, t)
			scale_lo = lerpf(0.75, 0.92, t)
			scale_hi = lerpf(1.18, 1.45, t)
		else:
			# < 18%: billowing dark black smoke
			var t := clampf((18.0 - health) / 18.0, 0.0, 1.0)
			tint = Color(0.16, 0.16, 0.17).lerp(Color(0.05, 0.05, 0.06), t)
			ratio = lerpf(0.82, 1.0, t)
			density = lerpf(1.40, 1.65, t)
			buoyancy = lerpf(1.85, 2.25, t)
			scale_lo = lerpf(0.95, 1.15, t)
			scale_hi = lerpf(1.50, 1.85, t)

		var airflow := clampf(absf(speed) * 0.04, 0.0, 1.4)
		_hood_smoke.amount_ratio = ratio
		_hood_mat.set_shader_parameter("base_tint", tint)
		_hood_mat.set_shader_parameter("density_scale", density)
		_hood_process.gravity = Vector3(0.0, buoyancy, 0.0)
		_hood_process.initial_velocity_min = 1.1 + airflow * 0.5
		_hood_process.initial_velocity_max = 2.4 + airflow
		_hood_process.scale_min = scale_lo
		_hood_process.scale_max = scale_hi

	if is_instance_valid(_ember_particles) and _ember_process != null:
		if health < 16.0:
			var sev := clampf((16.0 - health) / 16.0, 0.0, 1.0)
			var flicker := 0.72 + 0.28 * sin(elapsed * 23.0) * cos(elapsed * 13.0)
			_ember_particles.emitting = true
			_ember_particles.amount_ratio = clampf(lerpf(0.28, 1.0, sev) * flicker, 0.15, 1.0)
			_ember_process.scale_min = lerpf(0.07, 0.12, sev) * (0.85 + 0.3 * flicker)
			_ember_process.scale_max = lerpf(0.20, 0.34, sev) * (0.85 + 0.3 * flicker)
		else:
			_ember_particles.emitting = false
			_ember_particles.amount_ratio = 0.0


func _update_tire_drift(drift: bool, speed: float, steering: float, weather: float) -> void:
	if not is_instance_valid(_tire_smoke_l) or not is_instance_valid(_tire_smoke_r):
		return

	var active := drift and absf(speed) > 4.0
	if not active:
		_tire_smoke_l.emitting = false
		_tire_smoke_r.emitting = false
		_tire_smoke_l.amount_ratio = 0.0
		_tire_smoke_r.amount_ratio = 0.0
		return

	var slip := clampf((absf(speed) - 4.0) / 18.0 + absf(steering) * 0.45, 0.45, 1.0)
	var lat_kick := -steering * 0.55
	if _tire_process_l != null:
		_tire_process_l.direction = Vector3(lat_kick - 0.24, 0.44, 0.88).normalized()
		_tire_process_l.initial_velocity_min = 1.6 + slip * 1.4
		_tire_process_l.initial_velocity_max = 3.2 + slip * 2.2
	if _tire_process_r != null:
		_tire_process_r.direction = Vector3(lat_kick + 0.24, 0.44, 0.88).normalized()
		_tire_process_r.initial_velocity_min = 1.6 + slip * 1.4
		_tire_process_r.initial_velocity_max = 3.2 + slip * 2.2

	if _tire_mat != null:
		# Slightly mistier/softer on wet roads, denser white rubber smoke on dry asphalt
		var tire_tint := Color(0.92, 0.94, 0.96).lerp(Color(0.84, 0.88, 0.93), weather * 0.45)
		_tire_mat.set_shader_parameter("base_tint", tire_tint)
		_tire_mat.set_shader_parameter("density_scale", lerpf(0.88, 0.66, weather * 0.5))

	_tire_smoke_l.emitting = true
	_tire_smoke_r.emitting = true
	_tire_smoke_l.amount_ratio = slip
	_tire_smoke_r.amount_ratio = slip


func _apply_lighting_uniforms(
	mat: ShaderMaterial,
	sun_dir: Vector3,
	sun_color: Color,
	sun_amount: float,
	shadow_tint: Color,
	sss_strength: float,
	taillight_world: Vector3,
	taillight_glow: float
) -> void:
	if mat == null:
		return
	mat.set_shader_parameter("sun_dir", sun_dir)
	mat.set_shader_parameter("sun_color", sun_color)
	mat.set_shader_parameter("sun_amount", sun_amount)
	mat.set_shader_parameter("shadow_tint", shadow_tint)
	mat.set_shader_parameter("sss_strength", sss_strength)
	mat.set_shader_parameter("taillight_world_pos", taillight_world)
	mat.set_shader_parameter("taillight_glow", taillight_glow)


func _set_particles_speed_scale(val: float) -> void:
	for node in [_hood_smoke, _ember_particles, _tire_smoke_l, _tire_smoke_r]:
		if is_instance_valid(node):
			node.speed_scale = val


func _restart_all() -> void:
	for node in [_hood_smoke, _ember_particles, _tire_smoke_l, _tire_smoke_r]:
		if is_instance_valid(node):
			node.restart()


func _resolve_hood_position(hood_parent: Node3D) -> Vector3:
	var grill := _find_node_recursive(hood_parent, "BodyHoodTopgrill") as MeshInstance3D
	if is_instance_valid(grill) and hood_parent.is_inside_tree() and grill.is_inside_tree():
		var local_center := hood_parent.to_local(grill.to_global(grill.get_aabb().get_center()))
		return local_center + Vector3(0.0, 0.04, 0.0)
	return DEFAULT_HOOD_OFFSET


func _resolve_wheel_smoke_position(car_visual: Node3D, tire_parent: Node3D, node_name: String, fallback: Vector3) -> Vector3:
	if is_instance_valid(car_visual) and is_instance_valid(tire_parent):
		var wheel := _find_node_recursive(car_visual, node_name) as Node3D
		if is_instance_valid(wheel) and wheel.is_inside_tree() and tire_parent.is_inside_tree():
			var p := tire_parent.to_local(wheel.global_position)
			return p + Vector3(0.0, -0.24, 0.25)
	return fallback


func _find_node_recursive(root: Node, target_name: String) -> Node:
	if not is_instance_valid(root):
		return null
	if root.name == target_name:
		return root
	for ch in root.get_children():
		var found := _find_node_recursive(ch, target_name)
		if found != null:
			return found
	return null


func _make_scale_curve(start_scale: float, end_scale: float) -> CurveTexture:
	var curve := Curve.new()
	curve.min_value = 0.0
	curve.max_value = maxf(start_scale, end_scale) + 0.1
	curve.add_point(Vector2(0.0, start_scale))
	curve.add_point(Vector2(0.28, lerpf(start_scale, end_scale, 0.48)))
	curve.add_point(Vector2(1.0, end_scale))
	var tex := CurveTexture.new()
	tex.curve = curve
	return tex


func _make_smoke_alpha_ramp(peak_alpha: float) -> GradientTexture1D:
	var grad := Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 0.14, 0.52, 1.0])
	grad.colors = PackedColorArray([
		Color(1.0, 1.0, 1.0, 0.0),
		Color(1.0, 1.0, 1.0, peak_alpha),
		Color(0.95, 0.96, 0.98, peak_alpha * 0.65),
		Color(0.90, 0.92, 0.95, 0.0)
	])
	var tex := GradientTexture1D.new()
	tex.gradient = grad
	return tex


func _make_ember_ramp() -> GradientTexture1D:
	var grad := Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 0.2, 0.65, 1.0])
	grad.colors = PackedColorArray([
		Color(3.2, 2.2, 0.9, 0.0),
		Color(3.5, 1.65, 0.35, 1.0),
		Color(2.2, 0.45, 0.06, 0.75),
		Color(0.8, 0.12, 0.02, 0.0)
	])
	var tex := GradientTexture1D.new()
	tex.gradient = grad
	return tex


func _make_ember_texture() -> GradientTexture2D:
	var grad := Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 0.35, 0.75, 1.0])
	grad.colors = PackedColorArray([
		Color(1.0, 1.0, 1.0, 1.0),
		Color(1.0, 0.92, 0.75, 0.85),
		Color(1.0, 0.55, 0.15, 0.22),
		Color(1.0, 0.2, 0.0, 0.0)
	])
	var tex := GradientTexture2D.new()
	tex.width = 64
	tex.height = 64
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(0.5, 0.0)
	tex.gradient = grad
	return tex
