extends RefCounted

const MODULE_NAME := "god_rays"
const TITLE := "Volumetric God Rays (Sunbeams)"
const SHADER_PATH := "res://shaders/god_rays.gdshader"

var _env: Environment = null
var _canvas_layer: CanvasLayer = null
var _ray_rect: ColorRect = null
var _material: ShaderMaterial = null
var _anim_time := 0.0

var _saved_fog_state := false
var _prev_volumetric_enabled := false
var _prev_volumetric_density := 0.05
var _prev_volumetric_anisotropy := 0.2
var _prev_volumetric_albedo := Color(1.0, 1.0, 1.0, 1.0)
var _prev_volumetric_emission := Color(0.0, 0.0, 0.0, 1.0)
var _prev_volumetric_length := 64.0


func init(ctx: Dictionary) -> void:
	_anim_time = 0.0
	_setup_volumetric_fog(ctx)
	_setup_screen_rays(ctx)
	_apply_atmosphere(ctx)


func update(ctx: Dictionary, dt: float) -> void:
	if not bool(ctx.get("paused", false)):
		_anim_time += maxf(dt, 0.0)
	_apply_atmosphere(ctx)


func dispose() -> void:
	if is_instance_valid(_env) and _saved_fog_state:
		_env.volumetric_fog_enabled = _prev_volumetric_enabled
		_env.volumetric_fog_density = _prev_volumetric_density
		_env.volumetric_fog_anisotropy = _prev_volumetric_anisotropy
		_env.volumetric_fog_albedo = _prev_volumetric_albedo
		_env.volumetric_fog_emission = _prev_volumetric_emission
		_env.volumetric_fog_length = _prev_volumetric_length
	_saved_fog_state = false
	_env = null

	if is_instance_valid(_canvas_layer):
		_canvas_layer.queue_free()
	_canvas_layer = null
	_ray_rect = null
	_material = null


func _is_integrated_gpu() -> bool:
	var adapter := RenderingServer.get_video_adapter_name().to_lower()
	return adapter.contains("intel") or adapter.contains("iris") or adapter.contains("uhd") or adapter.contains("vega") or adapter.contains("llvmpipe") or adapter.contains("swiftshader")

func _setup_volumetric_fog(ctx: Dictionary) -> void:
	var env := ctx.get("environment") as Environment
	if not is_instance_valid(env):
		return
	_env = env
	if not _saved_fog_state:
		_prev_volumetric_enabled = env.volumetric_fog_enabled
		_prev_volumetric_density = env.volumetric_fog_density
		_prev_volumetric_anisotropy = env.volumetric_fog_anisotropy
		_prev_volumetric_albedo = env.volumetric_fog_albedo
		_prev_volumetric_emission = env.volumetric_fog_emission
		_prev_volumetric_length = env.volumetric_fog_length
		_saved_fog_state = true

	if _is_integrated_gpu():
		env.volumetric_fog_enabled = false
		return
	env.volumetric_fog_enabled = true
	env.volumetric_fog_anisotropy = 0.65
	env.volumetric_fog_emission = Color(0.0, 0.0, 0.0, 1.0)
	env.volumetric_fog_length = 120.0
	env.volumetric_fog_density = 0.0025
	env.volumetric_fog_albedo = Color(0.84, 0.89, 0.94, 1.0)


func _setup_screen_rays(ctx: Dictionary) -> void:
	if not ResourceLoader.exists(SHADER_PATH):
		return
	var shader := ResourceLoader.load(SHADER_PATH) as Shader
	if shader == null:
		return

	var parent_node: Node = ctx.get("main") as Node
	if not is_instance_valid(parent_node):
		var world_node := ctx.get("world") as Node
		if is_instance_valid(world_node):
			parent_node = world_node.get_parent()
	if not is_instance_valid(parent_node):
		var hud_node := ctx.get("hud_layer") as Node
		if is_instance_valid(hud_node):
			parent_node = hud_node.get_parent()
	if not is_instance_valid(parent_node):
		return

	_material = ShaderMaterial.new()
	_material.shader = shader

	_canvas_layer = CanvasLayer.new()
	_canvas_layer.name = "VolumetricGodRaysLayer"
	_canvas_layer.layer = 0

	_ray_rect = ColorRect.new()
	_ray_rect.name = "GodRaysOverlay"
	_ray_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_ray_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ray_rect.color = Color(1.0, 1.0, 1.0, 1.0)
	_ray_rect.material = _material
	_ray_rect.visible = false

	_canvas_layer.add_child(_ray_rect)
	parent_node.add_child(_canvas_layer)


func _apply_atmosphere(ctx: Dictionary) -> void:
	var weather := clampf(float(ctx.get("weather", 0.0)), 0.0, 1.0)
	var sun_amount := clampf(float(ctx.get("sun_amount", 0.0)), 0.0, 1.0)
	var time_of_day := clampf(float(ctx.get("time_of_day", 0.55)), 0.0, 1.0)

	var golden_factor := 1.0 - smoothstep(0.16, 0.65, sun_amount)
	var dawn_tint := Color(1.0, 0.64, 0.42)
	var dusk_tint := Color(1.0, 0.53, 0.48)
	var warm_tint := dawn_tint.lerp(dusk_tint, smoothstep(0.45, 0.65, time_of_day))
	var noon_tint := Color(0.95, 0.97, 1.0)
	var rain_tint := Color(0.74, 0.82, 0.92)

	var beam_color := noon_tint.lerp(warm_tint, golden_factor)
	beam_color = beam_color.lerp(rain_tint, weather * 0.55)

	if is_instance_valid(_env) and not _is_integrated_gpu():
		var night_albedo := Color(0.28, 0.35, 0.48)
		var day_albedo := Color(0.84, 0.90, 0.95).lerp(Color(0.96, 0.78, 0.60), golden_factor * 0.85)
		day_albedo = day_albedo.lerp(Color(0.68, 0.75, 0.83), weather * 0.65)
		_env.volumetric_fog_enabled = true
		_env.volumetric_fog_anisotropy = 0.65
		_env.volumetric_fog_emission = Color(0.0, 0.0, 0.0, 1.0)
		_env.volumetric_fog_length = 120.0
		_env.volumetric_fog_density = 0.0018 + weather * 0.0042
		_env.volumetric_fog_albedo = night_albedo.lerp(day_albedo, sun_amount)
	elif is_instance_valid(_env):
		_env.volumetric_fog_enabled = false

	if not is_instance_valid(_material) or not is_instance_valid(_ray_rect):
		return

	if sun_amount < 0.08:
		_material.set_shader_parameter("intensity", 0.0)
		_ray_rect.visible = false
		return

	var sun := ctx.get("sun") as DirectionalLight3D
	var camera := ctx.get("camera") as Camera3D
	if not is_instance_valid(sun) or not is_instance_valid(camera):
		_material.set_shader_parameter("intensity", 0.0)
		_ray_rect.visible = false
		return
	if not sun.is_inside_tree() or not camera.is_inside_tree():
		_material.set_shader_parameter("intensity", 0.0)
		_ray_rect.visible = false
		return

	var viewport := camera.get_viewport()
	if viewport == null:
		_material.set_shader_parameter("intensity", 0.0)
		_ray_rect.visible = false
		return

	var vp_size := viewport.get_visible_rect().size
	if vp_size.x <= 1.0 or vp_size.y <= 1.0:
		_material.set_shader_parameter("intensity", 0.0)
		_ray_rect.visible = false
		return

	var to_sun := sun.global_transform.basis.z.normalized()
	var cam_forward := -camera.global_transform.basis.z.normalized()
	var sun_facing := cam_forward.dot(to_sun)
	var look_fade := smoothstep(-0.08, 0.55, sun_facing)
	if look_fade <= 0.001:
		_material.set_shader_parameter("intensity", 0.0)
		_ray_rect.visible = false
		return

	var sun_fade := smoothstep(0.08, 0.24, sun_amount)
	var rain_atten := lerpf(1.0, 0.42, weather)
	var golden_boost := lerpf(0.90, 1.25, golden_factor)
	var total_intensity := clampf(sun_fade * look_fade * rain_atten * golden_boost, 0.0, 1.15)

	if total_intensity <= 0.001:
		_material.set_shader_parameter("intensity", 0.0)
		_ray_rect.visible = false
		return

	var sun_screen_pos := camera.unproject_position(camera.global_position + to_sun * 500.0)
	var sun_uv := sun_screen_pos / vp_size

	_ray_rect.visible = true
	_material.set_shader_parameter("sun_uv", sun_uv)
	_material.set_shader_parameter("ray_color", Vector3(beam_color.r, beam_color.g, beam_color.b))
	_material.set_shader_parameter("intensity", total_intensity)
	_material.set_shader_parameter("diffusion", weather)
	_material.set_shader_parameter("sky_threshold", lerpf(0.24, 0.18, weather))
	_material.set_shader_parameter("time", _anim_time)
