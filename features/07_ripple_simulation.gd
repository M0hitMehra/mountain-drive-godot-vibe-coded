extends RefCounted

const MODULE_NAME := "ripple_simulation"
const TITLE := "Water Puddle Ripple Simulation"

const SHADER_PATH := "res://shaders/water_ripples.gdshader"

const WHEEL_NAMES := ["WheelFrontL", "WheelFrontR", "WheelRearL", "WheelRearR"]
const WHEEL_FALLBACK_LOCAL := [
	Vector3(-0.98, 0.06, -1.48),
	Vector3(0.98, 0.06, -1.48),
	Vector3(-0.98, 0.06, 1.31),
	Vector3(0.98, 0.06, 1.31),
]

const SPLASH_SHADER_CODE := """shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, unshaded, skip_vertex_transform;

uniform float daylight = 0.75;
varying vec4 v_color;

float hash21(vec2 p) {
	p = fract(p * vec2(127.1, 311.7));
	p += dot(p, p + 34.2);
	return fract(p.x * p.y);
}

float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(
		mix(hash21(i), hash21(i + vec2(1.0, 0.0)), u.x),
		mix(hash21(i + vec2(0.0, 1.0)), hash21(i + vec2(1.0, 1.0)), u.x),
		u.y
	);
}

void vertex() {
	v_color = COLOR;
	vec3 origin_v = (MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	vec3 vel_v = (MODELVIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz;
	float len_y = length(vel_v);
	float len_x = length((MODELVIEW_MATRIX * vec4(1.0, 0.0, 0.0, 0.0)).xyz);
	vec3 up_v = len_y > 0.0001 ? vel_v / len_y : vec3(0.0, 1.0, 0.0);
	vec3 to_cam_v = length(origin_v) > 0.0001 ? normalize(-origin_v) : vec3(0.0, 0.0, 1.0);
	vec3 side_v = cross(up_v, to_cam_v);
	side_v = length(side_v) > 0.001 ? normalize(side_v) : vec3(1.0, 0.0, 0.0);
	VERTEX = origin_v + side_v * (VERTEX.x * len_x) + up_v * (VERTEX.y * len_y);
	NORMAL = to_cam_v;
}

void fragment() {
	// Soft misty tire spray wake (blends smoothly without harsh bright dashes at night).
	float x_centered = abs(UV.x * 2.0 - 1.0);
	float x_profile = pow(max(0.0, 1.0 - x_centered), 1.55);
	float y_profile = smoothstep(0.0, 0.30, UV.y) * smoothstep(1.0, 0.22, UV.y);
	float streak_noise = noise(vec2(UV.x * 5.2, UV.y * 8.5 + v_color.a * 3.0));
	float droplets = smoothstep(0.08, 0.96, streak_noise * 0.62 + x_profile * 0.60);
	float opacity_scale = mix(0.20, 0.28, clamp(daylight, 0.0, 1.0));
	float alpha = x_profile * y_profile * droplets * v_color.a * opacity_scale;
	if (alpha <= 0.004) {
		discard;
	}
	vec3 night_tint = vec3(0.065, 0.085, 0.115);
	vec3 day_tint = vec3(0.86, 0.88, 0.90);
	ALBEDO = mix(night_tint, day_tint, clamp(daylight, 0.0, 1.0)) * v_color.rgb;
	ALPHA = alpha;
}
"""

var _water_mat: ShaderMaterial = null
var _original_water_shader: Shader = null
var _ripple_shader: Shader = null
var _splash_shader: Shader = null
var _splash_mat: ShaderMaterial = null

var _puddles: Array[Dictionary] = []
var _wheel_nodes: Array[Node3D] = []
var _wheel_strength: PackedFloat32Array = PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
var _tire_ripples: PackedVector3Array = PackedVector3Array([
	Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO
])

var _splash_left: GPUParticles3D = null
var _splash_right: GPUParticles3D = null
var _splash_proc_left: ParticleProcessMaterial = null
var _splash_proc_right: ParticleProcessMaterial = null

var _in_puddle: bool = false
var _initialized: bool = false


func init(ctx: Dictionary) -> void:
	dispose()

	var world_node := ctx.get("world", null) as Node3D
	if world_node != null:
		var mat_variant: Variant = world_node.get("water_mat")
		if mat_variant is ShaderMaterial:
			_water_mat = mat_variant as ShaderMaterial

	if _water_mat != null and ResourceLoader.exists(SHADER_PATH):
		var loaded := ResourceLoader.load(SHADER_PATH)
		if loaded is Shader:
			_ripple_shader = loaded as Shader
			_original_water_shader = _water_mat.shader
			_water_mat.shader = _ripple_shader
			_init_water_uniforms(ctx)

	_cache_puddles(world_node)
	_cache_wheels(ctx)
	_create_tire_splashes(ctx)
	_initialized = true


func update(ctx: Dictionary, dt: float) -> void:
	if not _initialized:
		return

	var paused := bool(ctx.get("paused", false))
	if paused:
		_set_splash_paused(true)
		return
	_set_splash_paused(false)

	var safe_dt := clampf(dt, 0.0, 0.1)
	var weather := clampf(float(ctx.get("weather", 0.75)), 0.0, 1.0)
	var puddle_level := clampf(float(ctx.get("puddle_level", weather)), 0.0, 1.0)
	var rain_target := bool(ctx.get("rain_target", false))
	var speed := float(ctx.get("speed", 0.0))
	var steering := clampf(float(ctx.get("steering", 0.0)), -1.0, 1.0)
	var drift := bool(ctx.get("drift", false))
	var daylight := _resolve_daylight(ctx)

	var rain_intensity := clampf(weather, 0.0, 1.0) if not rain_target else clampf(maxf(weather, 0.65), 0.0, 1.0)

	var car_root := ctx.get("car_root", null) as Node3D
	var car_pos := Vector3.ZERO
	var car_fwd := Vector2(0.0, -1.0)
	var any_wheel_in_puddle := false

	if car_root != null and is_instance_valid(car_root):
		var car_xf := car_root.global_transform if car_root.is_inside_tree() else car_root.transform
		car_pos = car_xf.origin
		var fwd_3d := -car_xf.basis.z
		var fwd_2d := Vector2(fwd_3d.x, fwd_3d.z)
		if fwd_2d.length_squared() > 0.0001:
			car_fwd = fwd_2d.normalized()

		var puddles_active := puddle_level > 0.05 and not _puddles.is_empty()
		for i in range(4):
			var wheel_world := _get_wheel_world_pos(car_root, car_xf, i)
			var rel_xz := Vector2(wheel_world.x - car_pos.x, wheel_world.z - car_pos.z)
			var wheel_wet := puddles_active and _is_point_in_puddle(wheel_world.x, wheel_world.z, 0.26)
			if wheel_wet:
				any_wheel_in_puddle = true
				var speed_factor := clampf(absf(speed) / 14.0, 0.22, 1.0)
				if drift and absf(speed) > 4.0:
					speed_factor = minf(1.25, speed_factor * 1.25)
				_wheel_strength[i] = lerpf(_wheel_strength[i], speed_factor, minf(1.0, safe_dt * 14.0))
			else:
				_wheel_strength[i] = move_toward(_wheel_strength[i], 0.0, safe_dt * 2.2)

			_tire_ripples[i] = Vector3(rel_xz.x, rel_xz.y, _wheel_strength[i])

	_in_puddle = any_wheel_in_puddle
	ctx["in_puddle"] = _in_puddle

	if _water_mat != null and is_instance_valid(_water_mat):
		_water_mat.set_shader_parameter("wetness", puddle_level)
		_water_mat.set_shader_parameter("rain_intensity", rain_intensity)
		_water_mat.set_shader_parameter("daylight", daylight)
		_water_mat.set_shader_parameter("car_pos", car_pos)
		_water_mat.set_shader_parameter("car_forward", car_fwd)
		_water_mat.set_shader_parameter("car_speed", speed)
		_water_mat.set_shader_parameter("tire_ripples", _tire_ripples)

	if _splash_mat != null and is_instance_valid(_splash_mat):
		_splash_mat.set_shader_parameter("daylight", daylight)

	_update_tire_splashes(speed, steering, drift)


func dispose() -> void:
	if _splash_left != null and is_instance_valid(_splash_left):
		_splash_left.queue_free()
	if _splash_right != null and is_instance_valid(_splash_right):
		_splash_right.queue_free()
	_splash_left = null
	_splash_right = null
	_splash_proc_left = null
	_splash_proc_right = null
	_splash_mat = null
	_splash_shader = null

	if _water_mat != null and is_instance_valid(_water_mat) and _original_water_shader != null:
		_water_mat.shader = _original_water_shader
	_water_mat = null
	_original_water_shader = null
	_ripple_shader = null

	_puddles.clear()
	_wheel_nodes.clear()
	_wheel_strength = PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
	_tire_ripples = PackedVector3Array([
		Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO
	])
	_in_puddle = false
	_initialized = false


func _init_water_uniforms(ctx: Dictionary) -> void:
	if _water_mat == null:
		return
	var weather := clampf(float(ctx.get("weather", 0.75)), 0.0, 1.0)
	var daylight := _resolve_daylight(ctx)
	_water_mat.set_shader_parameter("wetness", weather)
	_water_mat.set_shader_parameter("rain_intensity", weather)
	_water_mat.set_shader_parameter("daylight", daylight)
	_water_mat.set_shader_parameter("car_pos", Vector3.ZERO)
	_water_mat.set_shader_parameter("car_forward", Vector2(0.0, -1.0))
	_water_mat.set_shader_parameter("car_speed", 0.0)
	_water_mat.set_shader_parameter("tire_ripples", _tire_ripples)


func _resolve_daylight(ctx: Dictionary) -> float:
	if ctx.has("sun_amount"):
		return clampf(float(ctx.get("sun_amount", 0.75)), 0.0, 1.0)
	var tod := float(ctx.get("time_of_day", 0.56))
	var elevation := sin((tod - 0.25) * TAU)
	return clampf((elevation + 0.12) / 1.12, 0.0, 1.0)


func _cache_puddles(world_node: Node3D) -> void:
	_puddles.clear()
	if world_node == null or not is_instance_valid(world_node):
		return

	var found_multimesh := false
	for child in world_node.get_children():
		if not (child is MultiMeshInstance3D):
			continue
		var mm_inst := child as MultiMeshInstance3D
		var mm := mm_inst.multimesh
		if mm == null or mm.instance_count <= 0 or not (mm.mesh is PlaneMesh):
			continue
		var plane := mm.mesh as PlaneMesh
		if _water_mat != null and plane.material != _water_mat and plane.surface_get_material(0) != _water_mat:
			continue

		var base_xf := mm_inst.global_transform if mm_inst.is_inside_tree() else mm_inst.transform
		for i in range(mm.instance_count):
			var xf := base_xf * mm.get_instance_transform(i)
			_append_puddle_entry(xf)
		found_multimesh = true
		break

	if found_multimesh:
		return

	# Deterministic fallback if puddles were not attached as a standard MultiMeshInstance3D.
	var road_variant: Variant = world_node.get("road")
	if not (road_variant is Array):
		return
	var road_pts := road_variant as Array
	if road_pts.size() < 2:
		return

	var rng := RandomNumberGenerator.new()
	rng.seed = 147
	for i in range(0, road_pts.size(), 4):
		var prev_pt := road_pts[(i - 1 + road_pts.size()) % road_pts.size()] as Vector3
		var next_pt := road_pts[(i + 1) % road_pts.size()] as Vector3
		var cur_pt := road_pts[i] as Vector3
		var tang := (next_pt - prev_pt).normalized()
		var right_vec := Vector3(tang.z, 0.0, -tang.x).normalized()
		var p := cur_pt + right_vec * rng.randf_range(-3.5, 3.5) + Vector3.UP * 0.075
		var sx := rng.randf_range(1.2, 2.4)
		var sz := rng.randf_range(2.0, 4.2)
		var basis := Basis(Vector3.UP, atan2(tang.x, tang.z)).scaled_local(Vector3(sx, 1.0, sz))
		_append_puddle_entry(Transform3D(basis, p))


func _append_puddle_entry(xf: Transform3D) -> void:
	var sx := maxf(xf.basis.x.length(), 0.1)
	var sz := maxf(xf.basis.z.length(), 0.1)
	var max_half := 0.5 * maxf(sx, sz) + 0.65
	_puddles.append({
		"inv": xf.affine_inverse(),
		"cx": xf.origin.x,
		"cy": xf.origin.y,
		"cz": xf.origin.z,
		"sx": sx,
		"sz": sz,
		"r_sq": max_half * max_half,
	})


func _is_point_in_puddle(wx: float, wz: float, margin_m: float = 0.26) -> bool:
	for puddle in _puddles:
		var dx: float = wx - float(puddle["cx"])
		var dz: float = wz - float(puddle["cz"])
		if dx * dx + dz * dz > float(puddle["r_sq"]):
			continue
		var inv: Transform3D = puddle["inv"]
		var local: Vector3 = inv * Vector3(wx, float(puddle["cy"]), wz)
		var mx: float = margin_m / float(puddle["sx"])
		var mz: float = margin_m / float(puddle["sz"])
		var nx: float = maxf(0.0, absf(local.x) - mx)
		var nz: float = maxf(0.0, absf(local.z) - mz)
		if nx <= 0.42 and nz <= 0.42 and (nx * nx + nz * nz) <= 0.17:
			return true
	return false


func _cache_wheels(ctx: Dictionary) -> void:
	_wheel_nodes.clear()
	_wheel_nodes.resize(4)
	var car_visual := ctx.get("car_visual", null) as Node3D
	if car_visual == null or not is_instance_valid(car_visual):
		return

	for i in range(4):
		var found := car_visual.find_child(WHEEL_NAMES[i], true, false)
		if found is Node3D:
			_wheel_nodes[i] = found as Node3D


func _get_wheel_world_pos(car_root: Node3D, car_xf: Transform3D, index: int) -> Vector3:
	if index >= 0 and index < _wheel_nodes.size():
		var w := _wheel_nodes[index]
		if w != null and is_instance_valid(w) and w.is_inside_tree() and car_root.is_inside_tree():
			var w_pos := w.global_position
			if w_pos.distance_squared_to(car_xf.origin) > 0.25:
				return w_pos
	return car_xf * WHEEL_FALLBACK_LOCAL[index]


func _create_tire_splashes(ctx: Dictionary) -> void:
	var car_root := ctx.get("car_root", null) as Node3D
	if car_root == null or not is_instance_valid(car_root):
		return

	_splash_shader = Shader.new()
	_splash_shader.code = SPLASH_SHADER_CODE

	_splash_mat = ShaderMaterial.new()
	_splash_mat.shader = _splash_shader
	_splash_mat.set_shader_parameter("daylight", _resolve_daylight(ctx))

	var left_offset := _rear_splash_offset(car_root, 2)
	var right_offset := _rear_splash_offset(car_root, 3)

	var left_pair := _build_splash_emitter("RearLeftTireSplash", left_offset, -1.0)
	_splash_left = left_pair[0] as GPUParticles3D
	_splash_proc_left = left_pair[1] as ParticleProcessMaterial
	car_root.add_child(_splash_left)

	var right_pair := _build_splash_emitter("RearRightTireSplash", right_offset, 1.0)
	_splash_right = right_pair[0] as GPUParticles3D
	_splash_proc_right = right_pair[1] as ParticleProcessMaterial
	car_root.add_child(_splash_right)


func _rear_splash_offset(car_root: Node3D, wheel_idx: int) -> Vector3:
	if wheel_idx < _wheel_nodes.size():
		var w := _wheel_nodes[wheel_idx]
		if w != null and is_instance_valid(w) and w.is_inside_tree() and car_root.is_inside_tree():
			var local := car_root.to_local(w.global_position)
			if local.length_squared() > 0.25:
				return Vector3(local.x, 0.04, local.z + 0.26)
	var fb: Vector3 = WHEEL_FALLBACK_LOCAL[wheel_idx]
	return Vector3(fb.x, 0.04, fb.z + 0.26)


func _build_splash_emitter(node_name: String, local_pos: Vector3, side_sign: float) -> Array:
	var particles := GPUParticles3D.new()
	particles.name = node_name
	particles.position = local_pos
	particles.amount = 120
	particles.lifetime = 0.46
	particles.local_coords = false
	particles.emitting = false
	particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	particles.visibility_aabb = AABB(Vector3(-3.0, -1.0, -2.0), Vector3(6.0, 4.0, 10.0))

	var proc := ParticleProcessMaterial.new()
	proc.particle_flag_align_y = true
	proc.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	proc.emission_box_extents = Vector3(0.14, 0.05, 0.18)
	proc.direction = Vector3(0.24 * side_sign, 0.34, 0.90).normalized()
	proc.spread = 22.0
	proc.initial_velocity_min = 3.0
	proc.initial_velocity_max = 5.5
	proc.gravity = Vector3(0.0, -13.5, 0.0)
	proc.damping_min = 1.8
	proc.damping_max = 3.5
	proc.scale_min = 0.85
	proc.scale_max = 1.65

	var grad := Gradient.new()
	grad.set_offset(0, 0.0)
	grad.set_color(0, Color(0.92, 0.96, 1.0, 0.0))
	grad.add_point(0.15, Color(0.92, 0.96, 1.0, 0.92))
	grad.add_point(0.55, Color(0.84, 0.90, 0.96, 0.55))
	grad.set_offset(grad.get_point_count() - 1, 1.0)
	grad.set_color(grad.get_point_count() - 1, Color(0.78, 0.86, 0.94, 0.0))
	var grad_tex := GradientTexture1D.new()
	grad_tex.gradient = grad
	proc.color_ramp = grad_tex

	var quad := QuadMesh.new()
	quad.size = Vector2(0.16, 0.28)
	quad.material = _splash_mat

	particles.process_material = proc
	particles.draw_pass_1 = quad
	return [particles, proc]


func _update_tire_splashes(speed: float, steering: float, drift: bool) -> void:
	var active := _in_puddle and speed > 2.5
	var ratio := clampf((speed - 2.5) / 22.0, 0.28, 1.0) if active else 0.0
	var vel_min := clampf(speed * 0.28, 2.2, 10.5)
	var vel_max := clampf(speed * 0.46, 3.6, 15.5)
	var drift_boost := 1.25 if drift else 1.0
	var steer_bias := steering * 0.16

	if _splash_left != null and is_instance_valid(_splash_left):
		_splash_left.emitting = active
		if active:
			_splash_left.amount_ratio = ratio
		if _splash_proc_left != null:
			_splash_proc_left.direction = Vector3(-0.24 - steer_bias, 0.40 * drift_boost, 0.88).normalized()
			_splash_proc_left.initial_velocity_min = vel_min
			_splash_proc_left.initial_velocity_max = vel_max * drift_boost

	if _splash_right != null and is_instance_valid(_splash_right):
		_splash_right.emitting = active
		if active:
			_splash_right.amount_ratio = ratio
		if _splash_proc_right != null:
			_splash_proc_right.direction = Vector3(0.24 - steer_bias, 0.40 * drift_boost, 0.88).normalized()
			_splash_proc_right.initial_velocity_min = vel_min
			_splash_proc_right.initial_velocity_max = vel_max * drift_boost


func _set_splash_paused(paused: bool) -> void:
	var spd := 0.0 if paused else 1.0
	if _splash_left != null and is_instance_valid(_splash_left):
		_splash_left.speed_scale = spd
	if _splash_right != null and is_instance_valid(_splash_right):
		_splash_right.speed_scale = spd
