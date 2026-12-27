extends RefCounted

const MODULE_NAME := "dynamic_reflections"
const TITLE := "Dynamic Real-Time Reflections"

const PROBE_NAME := "DynamicCarReflectionProbe"
const PROBE_SIZE := Vector3(18.0, 12.0, 18.0)
const PROBE_ORIGIN_OFFSET := Vector3(0.0, 1.0, 0.0)
const PROBE_MAX_DISTANCE := 75.0
const PROBE_BLEND_DISTANCE := 2.5
const PROBE_LOD_THRESHOLD := 2.5

const REFRESH_DISTANCE_SQ := 400.0 # Refresh once every ~20m traveled (never UPDATE_ALWAYS)
const IDLE_REFRESH_INTERVAL := 1.25
const ENV_CHANGE_THRESHOLD := 0.04
const WARMUP_FRAMES := 1

var _probe: ReflectionProbe = null
var _env: Environment = null
var _modified_ssr := false
var _prev_ssr_enabled := false
var _warmup_frames := 0
var _stationary_refresh_frames := 0
var _idle_refresh_timer := 0.0
var _last_wetness := -1.0
var _last_sun_amount := -1.0
var _last_probe_pos := Vector3.ZERO
var _has_last_pos := false


func init(ctx: Dictionary) -> void:
	dispose()
	_configure_environment(ctx)
	var car_root := ctx.get("car_root") as Node3D
	if car_root != null and is_instance_valid(car_root):
		_attach_probe(car_root, ctx)


func update(ctx: Dictionary, dt: float) -> void:
	if _env == null or not is_instance_valid(_env):
		_configure_environment(ctx)

	var car_root := ctx.get("car_root") as Node3D
	if _probe == null or not is_instance_valid(_probe):
		if car_root != null and is_instance_valid(car_root):
			_attach_probe(car_root, ctx)
		else:
			return

	var paused := bool(ctx.get("paused", false))
	if paused:
		if _probe.update_mode != ReflectionProbe.UPDATE_ONCE:
			_probe.update_mode = ReflectionProbe.UPDATE_ONCE
		return

	var wetness := clampf(float(ctx.get("weather", 0.0)), 0.0, 1.0)
	var sun_amount := clampf(float(ctx.get("sun_amount", 0.5)), 0.0, 1.0)
	var target_intensity := _compute_target_intensity(wetness, sun_amount)

	if dt > 0.0:
		var smooth := 1.0 - exp(-4.5 * dt)
		_probe.intensity = lerpf(_probe.intensity, target_intensity, smooth)
	else:
		_probe.intensity = target_intensity

	_update_probe_schedule(ctx, car_root, wetness, sun_amount, dt)


func dispose() -> void:
	if _probe != null and is_instance_valid(_probe):
		_probe.update_mode = ReflectionProbe.UPDATE_ONCE
		var parent := _probe.get_parent()
		if parent != null:
			parent.remove_child(_probe)
		_probe.queue_free()
	_probe = null

	if _modified_ssr and _env != null and is_instance_valid(_env):
		if _is_forward_plus():
			_env.ssr_enabled = _prev_ssr_enabled
	_env = null
	_modified_ssr = false
	_prev_ssr_enabled = false
	_warmup_frames = 0
	_stationary_refresh_frames = 0
	_idle_refresh_timer = 0.0
	_last_wetness = -1.0
	_last_sun_amount = -1.0
	_last_probe_pos = Vector3.ZERO
	_has_last_pos = false


func _attach_probe(car_root: Node3D, ctx: Dictionary) -> void:
	var existing := car_root.get_node_or_null(PROBE_NAME) as ReflectionProbe
	if existing != null:
		existing.queue_free()

	var probe := ReflectionProbe.new()
	probe.name = PROBE_NAME
	probe.size = PROBE_SIZE
	probe.origin_offset = PROBE_ORIGIN_OFFSET
	probe.max_distance = PROBE_MAX_DISTANCE
	probe.blend_distance = PROBE_BLEND_DISTANCE
	probe.mesh_lod_threshold = PROBE_LOD_THRESHOLD
	probe.enable_shadows = false
	probe.interior = false
	probe.box_projection = false
	probe.ambient_mode = ReflectionProbe.AMBIENT_ENVIRONMENT

	var wetness := clampf(float(ctx.get("weather", 0.0)), 0.0, 1.0)
	var sun_amount := clampf(float(ctx.get("sun_amount", 0.5)), 0.0, 1.0)
	probe.intensity = _compute_target_intensity(wetness, sun_amount)
	probe.update_mode = ReflectionProbe.UPDATE_ONCE

	car_root.add_child(probe)
	_probe = probe
	_warmup_frames = WARMUP_FRAMES
	_stationary_refresh_frames = 0
	_idle_refresh_timer = 0.0
	_last_wetness = wetness
	_last_sun_amount = sun_amount
	if car_root.is_inside_tree():
		_last_probe_pos = car_root.global_position
		_has_last_pos = true
	else:
		_last_probe_pos = car_root.position
		_has_last_pos = false


func _configure_environment(ctx: Dictionary) -> void:
	var env := _resolve_environment(ctx)
	if env == null or not is_instance_valid(env):
		return
	_env = env

	if env.reflected_light_source == Environment.REFLECTION_SOURCE_DISABLED:
		env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY

	if _is_forward_plus() and not _is_integrated_gpu():
		if not _modified_ssr:
			_prev_ssr_enabled = env.ssr_enabled
			_modified_ssr = true
		env.ssr_enabled = true
		env.ssr_max_steps = 20
		env.ssr_fade_in = 0.14
		env.ssr_fade_out = 2.0
		env.ssr_depth_tolerance = 0.40
	elif _is_forward_plus():
		env.ssr_enabled = false


func _resolve_environment(ctx: Dictionary) -> Environment:
	var env := ctx.get("environment") as Environment
	if env != null:
		return env
	var world_env := ctx.get("world_env") as WorldEnvironment
	if world_env != null and is_instance_valid(world_env):
		return world_env.environment
	return null


func _is_forward_plus() -> bool:
	return RenderingServer.get_current_rendering_method() == "forward_plus"

func _is_integrated_gpu() -> bool:
	var adapter := RenderingServer.get_video_adapter_name().to_lower()
	return adapter.contains("intel") or adapter.contains("iris") or adapter.contains("uhd") or adapter.contains("vega") or adapter.contains("llvmpipe") or adapter.contains("swiftshader")


func _compute_target_intensity(wetness: float, sun_amount: float) -> float:
	# Night dry: crisp subtle sheen (0.45); Day wet: bright mirror sheen (1.15).
	var base_intensity := lerpf(0.45, 0.85, sun_amount)
	var wet_boost := wetness * lerpf(0.25, 0.30, sun_amount)
	return clampf(base_intensity + wet_boost, 0.35, 1.25)


func _update_probe_schedule(
	ctx: Dictionary,
	car_root: Node3D,
	wetness: float,
	sun_amount: float,
	dt: float
) -> void:
	# Always stay on UPDATE_ONCE; re-bake only when moving far or environment shifts significantly.
	if _probe.update_mode != ReflectionProbe.UPDATE_ONCE:
		_probe.update_mode = ReflectionProbe.UPDATE_ONCE

	var moved_far := false
	var cur_pos := _last_probe_pos
	if car_root != null and is_instance_valid(car_root) and car_root.is_inside_tree():
		cur_pos = car_root.global_position
		moved_far = (not _has_last_pos) or (_last_probe_pos.distance_squared_to(cur_pos) >= REFRESH_DISTANCE_SQ)

	var env_shifted := (
		absf(wetness - _last_wetness) > ENV_CHANGE_THRESHOLD
		or absf(sun_amount - _last_sun_amount) > ENV_CHANGE_THRESHOLD
	)

	if _warmup_frames > 0:
		_warmup_frames -= 1
		_last_probe_pos = cur_pos
		_has_last_pos = true
		_last_wetness = wetness
		_last_sun_amount = sun_amount
		_probe.origin_offset = PROBE_ORIGIN_OFFSET
		return

	_idle_refresh_timer += maxf(dt, 0.0)
	if moved_far or (env_shifted and _idle_refresh_timer >= IDLE_REFRESH_INTERVAL):
		_last_probe_pos = cur_pos
		_has_last_pos = true
		_last_wetness = wetness
		_last_sun_amount = sun_amount
		_idle_refresh_timer = 0.0
		# Nudge origin_offset slightly to trigger a single cubemap refresh under UPDATE_ONCE
		_probe.origin_offset = PROBE_ORIGIN_OFFSET + Vector3(0.0, 0.001 if (_stationary_refresh_frames % 2 == 0) else 0.0, 0.0)
		_stationary_refresh_frames += 1
