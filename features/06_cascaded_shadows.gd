extends RefCounted

const MODULE_NAME := "cascaded_shadows"
const TITLE := "Cascaded Shadow Maps (CSM)"

const CSM_MAX_DISTANCE := 105.0
const CSM_SPLIT_1 := 0.14
const CSM_SPLIT_2 := 0.34
const CSM_SPLIT_3 := 0.62
const CSM_PANCAKE_SIZE := 20.0
const CSM_FADE_START := 0.82

const BASE_SHADOW_BIAS := 0.045
const BASE_SHADOW_NORMAL_BIAS := 1.2
const BASE_SHADOW_BLUR := 1.0

const NIGHT_SHADOW_CUTOFF := 0.08
const NIGHT_FADE_END := 0.22

var _sun: DirectionalLight3D = null
var _saved_sun_state: Dictionary = {}
var _atlas_configured := false
var _saved_atlas_size := 2048
var _saved_atlas_16bits := true
var _saved_soft_quality := RenderingServer.SHADOW_QUALITY_SOFT_MEDIUM


func init(ctx: Dictionary) -> void:
	_configure_shadow_atlas()

	var sun := ctx.get("sun") as DirectionalLight3D
	if sun == null or not is_instance_valid(sun):
		return

	_sun = sun
	_saved_sun_state = {
		"shadow_enabled": sun.shadow_enabled,
		"directional_shadow_mode": sun.directional_shadow_mode,
		"directional_shadow_max_distance": sun.directional_shadow_max_distance,
		"directional_shadow_split_1": sun.directional_shadow_split_1,
		"directional_shadow_split_2": sun.directional_shadow_split_2,
		"directional_shadow_split_3": sun.directional_shadow_split_3,
		"directional_shadow_blend_splits": sun.directional_shadow_blend_splits,
		"directional_shadow_pancake_size": sun.directional_shadow_pancake_size,
		"directional_shadow_fade_start": sun.directional_shadow_fade_start,
		"shadow_bias": sun.shadow_bias,
		"shadow_normal_bias": sun.shadow_normal_bias,
		"shadow_blur": sun.shadow_blur,
		"shadow_opacity": sun.shadow_opacity,
		"light_energy": sun.light_energy,
	}

	var integrated := _is_integrated_gpu()
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS if integrated else DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_max_distance = 85.0 if integrated else CSM_MAX_DISTANCE
	sun.directional_shadow_split_1 = 0.22 if integrated else CSM_SPLIT_1
	sun.directional_shadow_split_2 = CSM_SPLIT_2
	sun.directional_shadow_split_3 = CSM_SPLIT_3
	sun.directional_shadow_blend_splits = not integrated
	sun.directional_shadow_pancake_size = CSM_PANCAKE_SIZE
	sun.directional_shadow_fade_start = CSM_FADE_START

	sun.shadow_bias = BASE_SHADOW_BIAS
	sun.shadow_normal_bias = BASE_SHADOW_NORMAL_BIAS
	sun.shadow_blur = BASE_SHADOW_BLUR


func update(ctx: Dictionary, _dt: float) -> void:
	if ctx.get("paused", false):
		return

	var sun := ctx.get("sun") as DirectionalLight3D
	if sun == null or not is_instance_valid(sun):
		return

	var sun_amount := clampf(float(ctx.get("sun_amount", 1.0)), 0.0, 1.0)
	var weather := clampf(float(ctx.get("weather", 0.0)), 0.0, 1.0)

	# At deep night, disable shadow pass for GPU perf while preserving cool moonlit silhouette light.
	if sun_amount < NIGHT_SHADOW_CUTOFF:
		if sun.shadow_enabled:
			sun.shadow_enabled = false
		sun.shadow_opacity = 0.0
		sun.light_energy = 0.42
		sun.light_color = Color(0.55, 0.70, 0.96)
		sun.rotation_degrees = Vector3(-34.0, -28.0, 0.0)
		return

	if not sun.shadow_enabled:
		sun.shadow_enabled = true

	# Smoothly fade shadow opacity near dawn/dusk so cutoff at 0.08 never pops
	var night_fade := smoothstep(NIGHT_SHADOW_CUTOFF, NIGHT_FADE_END, sun_amount)

	# Keep shadows grounded even during overcast rain (floor 0.68 instead of 0.42)
	var target_opacity := lerpf(0.96, 0.68, weather) * night_fade
	var low_sun_soften := (1.0 - sun_amount) * 0.22
	var target_blur := lerpf(0.85, 1.75, weather) + low_sun_soften
	var target_energy := sun_amount * 2.75 * lerpf(1.0, 0.72, weather)

	sun.shadow_opacity = clampf(target_opacity, 0.0, 1.0)
	sun.shadow_blur = clampf(target_blur, 0.5, 2.5)
	sun.shadow_normal_bias = lerpf(1.35, BASE_SHADOW_NORMAL_BIAS, smoothstep(NIGHT_SHADOW_CUTOFF, 0.45, sun_amount))
	sun.light_energy = maxf(0.42, target_energy)


func dispose() -> void:
	if _sun != null and is_instance_valid(_sun) and not _saved_sun_state.is_empty():
		_sun.shadow_enabled = bool(_saved_sun_state.get("shadow_enabled", true))
		_sun.directional_shadow_mode = int(_saved_sun_state.get("directional_shadow_mode", DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS))
		_sun.directional_shadow_max_distance = float(_saved_sun_state.get("directional_shadow_max_distance", 110.0))
		_sun.directional_shadow_split_1 = float(_saved_sun_state.get("directional_shadow_split_1", 0.1))
		_sun.directional_shadow_split_2 = float(_saved_sun_state.get("directional_shadow_split_2", 0.2))
		_sun.directional_shadow_split_3 = float(_saved_sun_state.get("directional_shadow_split_3", 0.5))
		_sun.directional_shadow_blend_splits = bool(_saved_sun_state.get("directional_shadow_blend_splits", false))
		_sun.directional_shadow_pancake_size = float(_saved_sun_state.get("directional_shadow_pancake_size", 20.0))
		_sun.directional_shadow_fade_start = float(_saved_sun_state.get("directional_shadow_fade_start", 0.8))
		_sun.shadow_bias = float(_saved_sun_state.get("shadow_bias", 0.06))
		_sun.shadow_normal_bias = float(_saved_sun_state.get("shadow_normal_bias", 1.0))
		_sun.shadow_blur = float(_saved_sun_state.get("shadow_blur", 1.0))
		_sun.shadow_opacity = float(_saved_sun_state.get("shadow_opacity", 1.0))
		_sun.light_energy = float(_saved_sun_state.get("light_energy", 1.0))

	if _atlas_configured and RenderingServer != null:
		RenderingServer.directional_shadow_atlas_set_size(_saved_atlas_size, _saved_atlas_16bits)
		RenderingServer.directional_soft_shadow_filter_set_quality(_saved_soft_quality)

	_sun = null
	_saved_sun_state.clear()
	_atlas_configured = false


func _configure_shadow_atlas() -> void:
	if RenderingServer == null:
		return

	_saved_atlas_size = int(ProjectSettings.get_setting("rendering/lights_and_shadows/directional_shadow/size", 2048))
	_saved_atlas_16bits = bool(ProjectSettings.get_setting("rendering/lights_and_shadows/directional_shadow/16_bits", true))
	_saved_soft_quality = clampi(
		int(ProjectSettings.get_setting("rendering/lights_and_shadows/directional_shadow/soft_shadow_filter_quality", RenderingServer.SHADOW_QUALITY_SOFT_MEDIUM)),
		RenderingServer.SHADOW_QUALITY_HARD,
		RenderingServer.SHADOW_QUALITY_SOFT_ULTRA
	)

	var is_constrained := OS.has_feature("mobile") or OS.has_feature("web") or _is_integrated_gpu()
	var target_atlas_size := 2048
	var target_quality := RenderingServer.SHADOW_QUALITY_SOFT_LOW if is_constrained else RenderingServer.SHADOW_QUALITY_SOFT_MEDIUM

	RenderingServer.directional_shadow_atlas_set_size(target_atlas_size, true)
	RenderingServer.directional_soft_shadow_filter_set_quality(target_quality)
	_atlas_configured = true

func _is_integrated_gpu() -> bool:
	var adapter := RenderingServer.get_video_adapter_name().to_lower()
	return adapter.contains("intel") or adapter.contains("iris") or adapter.contains("uhd") or adapter.contains("vega") or adapter.contains("llvmpipe") or adapter.contains("swiftshader")
