extends RefCounted

const MODULE_NAME := "motion_blur"
const TITLE := "Per-Object Motion Blur"

const SHADER_PATH := "res://shaders/motion_blur.gdshader"
const MIN_SPEED_KMH := 28.0
const MAX_SPEED_KMH := 150.0
const MAX_BLUR_STRENGTH := 0.26
const SAMPLE_COUNT := 6
const DEFAULT_CENTER_UV := Vector2(0.5, 0.62)
const DEFAULT_CAR_RADIUS := Vector2(0.14, 0.13)

var _canvas_layer: CanvasLayer = null
var _overlay: ColorRect = null
var _material: ShaderMaterial = null

var _car_local_aabb: AABB = AABB(Vector3(-1.05, 0.0, -2.2), Vector3(2.1, 1.45, 4.4))
var _has_mesh_aabb: bool = false

var _current_blur: float = 0.0
var _current_steer_bias: float = 0.0
var _current_center_uv: Vector2 = DEFAULT_CENTER_UV
var _current_car_radius: Vector2 = DEFAULT_CAR_RADIUS


func init(ctx: Dictionary) -> void:
	dispose()

	if not ResourceLoader.exists(SHADER_PATH):
		push_warning("[%s] Shader not found: %s" % [MODULE_NAME, SHADER_PATH])
		return

	var shader := ResourceLoader.load(SHADER_PATH) as Shader
	if shader == null:
		push_warning("[%s] Failed to load shader: %s" % [MODULE_NAME, SHADER_PATH])
		return

	var parent_node: Node = ctx.get("main", null) as Node
	if parent_node == null or not is_instance_valid(parent_node):
		parent_node = ctx.get("world", null) as Node
	if parent_node == null or not is_instance_valid(parent_node):
		push_warning("[%s] No valid parent node in ctx" % MODULE_NAME)
		return

	_material = ShaderMaterial.new()
	_material.shader = shader
	_material.set_shader_parameter("blur_strength", 0.0)
	_material.set_shader_parameter("center_uv", DEFAULT_CENTER_UV)
	_material.set_shader_parameter("car_radius", DEFAULT_CAR_RADIUS)
	_material.set_shader_parameter("steer_bias", 0.0)
	_material.set_shader_parameter("samples", SAMPLE_COUNT)

	_canvas_layer = CanvasLayer.new()
	_canvas_layer.name = "MotionBlurLayer"
	_canvas_layer.layer = 0
	parent_node.add_child(_canvas_layer)

	_overlay = ColorRect.new()
	_overlay.name = "MotionBlurOverlay"
	_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overlay.color = Color(1.0, 1.0, 1.0, 1.0)
	_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_overlay.material = _material
	_overlay.visible = false
	_canvas_layer.add_child(_overlay)

	var car_visual := ctx.get("car_visual", null) as Node3D
	_refresh_car_aabb(car_visual)
	_update_projection(ctx, 1.0)


func update(ctx: Dictionary, dt: float) -> void:
	if _material == null or _overlay == null or not is_instance_valid(_overlay):
		return

	if bool(ctx.get("paused", false)):
		_set_blur_disabled()
		return

	var speed_mps := float(ctx.get("speed", 0.0))
	var speed_kmh := absf(speed_mps) * 3.6
	if speed_kmh < MIN_SPEED_KMH:
		_set_blur_disabled()
		return

	if not _has_mesh_aabb:
		var car_visual := ctx.get("car_visual", null) as Node3D
		_refresh_car_aabb(car_visual)

	var speed_t := clampf((speed_kmh - MIN_SPEED_KMH) / (MAX_SPEED_KMH - MIN_SPEED_KMH), 0.0, 1.0)
	var smooth_t := speed_t * speed_t * (3.0 - 2.0 * speed_t)
	var target_blur := smooth_t * MAX_BLUR_STRENGTH

	var steer := float(ctx.get("steering", 0.0))
	var drift := bool(ctx.get("drift", false))
	var target_steer_bias := clampf(steer * (1.2 if drift else 0.85), -1.0, 1.0)

	var safe_dt := maxf(dt, 0.0)
	var lerp_alpha := 1.0 if safe_dt <= 0.0 else minf(1.0, safe_dt * 10.0)
	_current_blur = lerpf(_current_blur, target_blur, lerp_alpha)
	_current_steer_bias = lerpf(_current_steer_bias, target_steer_bias, lerp_alpha)

	_update_projection(ctx, lerp_alpha)

	_material.set_shader_parameter("blur_strength", _current_blur)
	_material.set_shader_parameter("steer_bias", _current_steer_bias)
	_material.set_shader_parameter("center_uv", _current_center_uv)
	_material.set_shader_parameter("car_radius", _current_car_radius)
	_overlay.visible = _current_blur > 0.001


func dispose() -> void:
	if _overlay != null and is_instance_valid(_overlay):
		_overlay.queue_free()
	_overlay = null

	if _canvas_layer != null and is_instance_valid(_canvas_layer):
		_canvas_layer.queue_free()
	_canvas_layer = null

	_material = null
	_has_mesh_aabb = false
	_current_blur = 0.0
	_current_steer_bias = 0.0
	_current_center_uv = DEFAULT_CENTER_UV
	_current_car_radius = DEFAULT_CAR_RADIUS


func _set_blur_disabled() -> void:
	_current_blur = 0.0
	_current_steer_bias = 0.0
	if _material != null:
		_material.set_shader_parameter("blur_strength", 0.0)
		_material.set_shader_parameter("steer_bias", 0.0)
	if _overlay != null and is_instance_valid(_overlay):
		_overlay.visible = false


func _update_projection(ctx: Dictionary, lerp_alpha: float) -> void:
	var camera := ctx.get("camera", null) as Camera3D
	if camera == null or not is_instance_valid(camera):
		return

	var viewport := camera.get_viewport()
	if viewport == null:
		return

	var view_rect := viewport.get_visible_rect()
	var view_size := view_rect.size
	if view_size.x <= 1.0 or view_size.y <= 1.0:
		return

	var target_node := ctx.get("car_visual", null) as Node3D
	if target_node == null or not is_instance_valid(target_node):
		target_node = ctx.get("car_root", null) as Node3D
	if target_node == null or not is_instance_valid(target_node):
		return

	var car_xform := target_node.global_transform
	var world_center := car_xform * _car_local_aabb.get_center()
	if camera.is_position_behind(world_center):
		return

	var center_px := camera.unproject_position(world_center)
	var target_center_uv := ((center_px - view_rect.position) / view_size).clamp(Vector2(0.1, 0.1), Vector2(0.9, 0.9))

	var min_uv := target_center_uv
	var max_uv := target_center_uv
	for i in range(8):
		var corner_world := car_xform * _car_local_aabb.get_endpoint(i)
		if not camera.is_position_behind(corner_world):
			var corner_px := camera.unproject_position(corner_world)
			var corner_uv := (corner_px - view_rect.position) / view_size
			min_uv = min_uv.min(corner_uv)
			max_uv = max_uv.max(corner_uv)

	var half_ext := (max_uv - min_uv) * 0.5
	var target_radius := Vector2(
		clampf(half_ext.x * 1.18 + 0.018, 0.08, 0.35),
		clampf(half_ext.y * 1.22 + 0.022, 0.08, 0.35)
	)

	_current_center_uv = _current_center_uv.lerp(target_center_uv, lerp_alpha)
	_current_car_radius = _current_car_radius.lerp(target_radius, lerp_alpha)


func _refresh_car_aabb(car_visual: Node3D) -> void:
	if car_visual == null or not is_instance_valid(car_visual):
		return

	var accum := {
		"has_aabb": false,
		"aabb": AABB()
	}
	for child in car_visual.get_children():
		_collect_mesh_aabb(child, Transform3D.IDENTITY, accum)

	if bool(accum["has_aabb"]):
		var found: AABB = accum["aabb"]
		if found.size.length_squared() > 0.01:
			_car_local_aabb = found
			_has_mesh_aabb = true


func _collect_mesh_aabb(node: Node, parent_xform: Transform3D, accum: Dictionary) -> void:
	var current_xform := parent_xform
	if node is Node3D:
		current_xform = parent_xform * (node as Node3D).transform

	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		if mi.mesh != null:
			var local_aabb := mi.get_aabb()
			var transformed_aabb := current_xform * local_aabb
			if not bool(accum["has_aabb"]):
				accum["aabb"] = transformed_aabb
				accum["has_aabb"] = true
			else:
				accum["aabb"] = (accum["aabb"] as AABB).merge(transformed_aabb)

	for child in node.get_children():
		_collect_mesh_aabb(child, current_xform, accum)
