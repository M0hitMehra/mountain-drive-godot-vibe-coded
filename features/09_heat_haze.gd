extends RefCounted

const MODULE_NAME := "heat_haze"
const TITLE := "Heat Haze Distortion Post-Process"

const SHADER_PATH := "res://shaders/heat_haze.gdshader"
const EXHAUST_LOCAL_POS := Vector3(0.0, 0.04, 3.35)
const HOOD_LOCAL_POS := Vector3(0.0, 0.82, -1.82)
const LOW_HEALTH_THRESHOLD := 35.0

var _canvas_layer: CanvasLayer = null
var _rect: ColorRect = null
var _material: ShaderMaterial = null
var _exhaust_strength: float = 0.0
var _hood_strength: float = 0.0
var _haze_time: float = 0.0
var _initialized: bool = false


func init(ctx: Dictionary) -> void:
	dispose()

	var main_node := ctx.get("main") as Node
	if main_node == null or not is_instance_valid(main_node):
		return
	if not ResourceLoader.exists(SHADER_PATH):
		return

	var shader := load(SHADER_PATH) as Shader
	if shader == null:
		return

	_material = ShaderMaterial.new()
	_material.shader = shader
	_material.set_shader_parameter("exhaust_uv", Vector2(0.5, 0.65))
	_material.set_shader_parameter("hood_uv", Vector2(0.5, 0.52))
	_material.set_shader_parameter("exhaust_strength", 0.0)
	_material.set_shader_parameter("hood_strength", 0.0)
	_material.set_shader_parameter("time_val", 0.0)
	_material.set_shader_parameter("aspect", 16.0 / 9.0)

	_canvas_layer = CanvasLayer.new()
	_canvas_layer.name = "HeatHazeLayer"
	var hud_layer = ctx.get("hud_layer")
	if hud_layer is CanvasLayer and is_instance_valid(hud_layer):
		_canvas_layer.layer = (hud_layer as CanvasLayer).layer - 1
	else:
		_canvas_layer.layer = 0

	_rect = ColorRect.new()
	_rect.name = "HeatHazeRect"
	_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rect.color = Color(1.0, 1.0, 1.0, 1.0)
	_rect.material = _material
	_rect.visible = false

	_canvas_layer.add_child(_rect)
	main_node.add_child(_canvas_layer)
	_initialized = true


func update(ctx: Dictionary, dt: float) -> void:
	if not _initialized or _material == null or not is_instance_valid(_rect):
		return

	if bool(ctx.get("paused", false)):
		_set_disabled()
		return

	var camera := ctx.get("camera") as Camera3D
	var car_node := ctx.get("car_visual") as Node3D
	if car_node == null or not is_instance_valid(car_node):
		car_node = ctx.get("car_root") as Node3D
	if camera == null or not is_instance_valid(camera) or not camera.is_inside_tree() or car_node == null or not is_instance_valid(car_node) or not car_node.is_inside_tree():
		_set_disabled()
		return

	var safe_dt := maxf(dt, 0.0)
	_haze_time += safe_dt

	var vp_size := _get_viewport_size(camera)
	var aspect := vp_size.x / maxf(vp_size.y, 1.0)

	var speed := absf(float(ctx.get("speed", 0.0)))
	var throttle := clampf(float(ctx.get("throttle", 0.0)), 0.0, 1.0)
	var health := clampf(float(ctx.get("health", 100.0)), 0.0, 100.0)
	var weather := clampf(float(ctx.get("weather", 0.0)), 0.0, 1.0)

	var speed_factor := clampf((speed - 5.0) / 28.0, 0.0, 1.0)
	var target_exhaust := clampf(maxf(throttle * 0.85, speed_factor) + throttle * speed_factor * 0.30, 0.0, 1.0)
	target_exhaust *= (1.0 - weather * 0.20)

	var target_hood := 0.0
	if health < LOW_HEALTH_THRESHOLD:
		var damage_ratio := clampf((LOW_HEALTH_THRESHOLD - health) / LOW_HEALTH_THRESHOLD, 0.0, 1.0)
		var flicker := 0.90 + 0.10 * sin(_haze_time * 17.0)
		target_hood = (0.48 + 0.77 * pow(damage_ratio, 0.75)) * flicker

	var blend := minf(1.0, safe_dt * 8.0) if safe_dt > 0.0 else 1.0
	_exhaust_strength = lerpf(_exhaust_strength, target_exhaust, blend)
	_hood_strength = lerpf(_hood_strength, target_hood, blend)

	var car_xform := car_node.global_transform
	var exhaust_proj := _project_point(camera, car_xform * EXHAUST_LOCAL_POS, vp_size)
	var hood_proj := _project_point(camera, car_xform * HOOD_LOCAL_POS, vp_size)

	var final_exhaust := _exhaust_strength if exhaust_proj.visible else 0.0
	var final_hood := _hood_strength if hood_proj.visible else 0.0

	if final_exhaust <= 0.002 and final_hood <= 0.002:
		_set_disabled()
		return

	_rect.visible = true
	_material.set_shader_parameter("exhaust_uv", exhaust_proj.uv)
	_material.set_shader_parameter("hood_uv", hood_proj.uv)
	_material.set_shader_parameter("exhaust_strength", final_exhaust)
	_material.set_shader_parameter("hood_strength", final_hood)
	_material.set_shader_parameter("time_val", _haze_time)
	_material.set_shader_parameter("aspect", aspect)


func dispose() -> void:
	if is_instance_valid(_rect):
		_rect.queue_free()
	if is_instance_valid(_canvas_layer):
		_canvas_layer.queue_free()
	_rect = null
	_canvas_layer = null
	_material = null
	_exhaust_strength = 0.0
	_hood_strength = 0.0
	_haze_time = 0.0
	_initialized = false


func _set_disabled() -> void:
	if is_instance_valid(_rect):
		_rect.visible = false
	if _material != null:
		_material.set_shader_parameter("exhaust_strength", 0.0)
		_material.set_shader_parameter("hood_strength", 0.0)


func _get_viewport_size(camera: Camera3D) -> Vector2:
	var vp := camera.get_viewport()
	if vp != null:
		var rect_size := vp.get_visible_rect().size
		if rect_size.x > 1.0 and rect_size.y > 1.0:
			return rect_size
	return Vector2(1600.0, 900.0)


func _project_point(camera: Camera3D, world_pos: Vector3, vp_size: Vector2) -> Dictionary:
	if camera.is_position_behind(world_pos):
		return {"visible": false, "uv": Vector2(-1.0, -1.0)}
	var screen_pos := camera.unproject_position(world_pos)
	var uv := Vector2(screen_pos.x / vp_size.x, screen_pos.y / vp_size.y)
	var in_bounds := uv.x >= -0.4 and uv.x <= 1.4 and uv.y >= -0.4 and uv.y <= 1.5
	return {"visible": in_bounds, "uv": uv}
