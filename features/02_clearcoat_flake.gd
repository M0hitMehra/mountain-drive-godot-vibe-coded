extends RefCounted

const MODULE_NAME := "clearcoat_flake"
const TITLE := "Clearcoat Metallic Flake Shader"

const SHADER_PATH := "res://shaders/clearcoat_flake.gdshader"

const EXCLUDED_MATERIAL_TOKENS := [
	"glass", "window", "tire", "rim", "wheel", "brake", "disc",
	"headlight", "brakelight", "signallight", "taillight", "turnsignal",
	"interior", "floormat", "dashboard", "panel sides", "seat",
	"steering", "pedal", "mechanical", "hardware", "license",
	"chrome", "mirror", "gasket", "wiper", "axle", "engine", "cage",
]

const EXCLUDED_NODE_TOKENS := [
	"glass", "window", "tire", "rim", "wheel", "brake", "disc",
	"headlight", "brakelight", "signallight", "taillight", "turnsignal",
	"interior", "floormat", "dash", "seat", "steering", "pedal",
	"license", "gasket", "wiper", "axle", "engine", "cage",
	"underside", "handle01", "hoodinterior", "hoodunder",
]

var _paint_shader: Shader = null
var _primary_mat: ShaderMaterial = null
var _secondary_mat: ShaderMaterial = null
var _applied_surfaces: Array[Dictionary] = []
var _wetness := 0.0
var _damage := 0.0


func init(ctx: Dictionary) -> void:
	dispose()

	if not ResourceLoader.exists(SHADER_PATH):
		push_warning("[%s] Missing shader: %s" % [MODULE_NAME, SHADER_PATH])
		return

	_paint_shader = load(SHADER_PATH) as Shader
	if _paint_shader == null:
		push_warning("[%s] Failed to load shader: %s" % [MODULE_NAME, SHADER_PATH])
		return

	var car_visual := ctx.get("car_visual") as Node3D
	if car_visual == null or not is_instance_valid(car_visual):
		return

	_primary_mat = ShaderMaterial.new()
	_primary_mat.shader = _paint_shader
	_primary_mat.set_shader_parameter("base_color", Color(0.84, 0.87, 0.92))
	_primary_mat.set_shader_parameter("flake_color", Color(0.98, 0.99, 1.0))
	_primary_mat.set_shader_parameter("iridescence_color_a", Color(0.66, 0.88, 1.0))
	_primary_mat.set_shader_parameter("iridescence_color_b", Color(1.0, 0.85, 0.74))
	_primary_mat.set_shader_parameter("iridescence_strength", 0.30)
	_primary_mat.set_shader_parameter("metallic_base", 0.42)
	_primary_mat.set_shader_parameter("roughness_base", 0.22)
	_primary_mat.set_shader_parameter("flake_density", 240.0)
	_primary_mat.set_shader_parameter("flake_strength", 0.46)

	_secondary_mat = ShaderMaterial.new()
	_secondary_mat.shader = _paint_shader
	_secondary_mat.set_shader_parameter("base_color", Color(0.055, 0.062, 0.075))
	_secondary_mat.set_shader_parameter("flake_color", Color(0.76, 0.82, 0.90))
	_secondary_mat.set_shader_parameter("iridescence_color_a", Color(0.48, 0.70, 0.92))
	_secondary_mat.set_shader_parameter("iridescence_color_b", Color(0.75, 0.78, 0.85))
	_secondary_mat.set_shader_parameter("iridescence_strength", 0.18)
	_secondary_mat.set_shader_parameter("metallic_base", 0.56)
	_secondary_mat.set_shader_parameter("roughness_base", 0.20)
	_secondary_mat.set_shader_parameter("flake_density", 280.0)
	_secondary_mat.set_shader_parameter("flake_strength", 0.38)

	_apply_recursive(car_visual)

	_wetness = clampf(float(ctx.get("weather", 0.0)), 0.0, 1.0)
	if bool(ctx.get("in_puddle", false)):
		_wetness = maxf(_wetness, 0.9)
	_damage = clampf(1.0 - float(ctx.get("health", 100.0)) / 100.0, 0.0, 1.0)
	_sync_uniforms()


func update(ctx: Dictionary, dt: float) -> void:
	if _primary_mat == null and _secondary_mat == null:
		return
	if bool(ctx.get("paused", false)):
		return

	var target_wet := clampf(float(ctx.get("weather", 0.0)), 0.0, 1.0)
	if bool(ctx.get("in_puddle", false)):
		target_wet = maxf(target_wet, 0.95)
	var target_dmg := clampf(1.0 - float(ctx.get("health", 100.0)) / 100.0, 0.0, 1.0)

	var step := minf(1.0, maxf(dt, 0.0) * 6.0)
	_wetness = lerpf(_wetness, target_wet, step)
	_damage = lerpf(_damage, target_dmg, step)
	_sync_uniforms()


func dispose() -> void:
	for entry in _applied_surfaces:
		var raw_mi: Variant = entry.get("mesh")
		if raw_mi == null or not is_instance_valid(raw_mi):
			continue
		var mi := raw_mi as MeshInstance3D
		var surf_idx := int(entry.get("surface", 0))
		if mi != null and mi.mesh != null and surf_idx >= 0 and surf_idx < mi.mesh.get_surface_count():
			mi.set_surface_override_material(surf_idx, entry.get("prev_override") as Material)
	_applied_surfaces.clear()
	_primary_mat = null
	_secondary_mat = null
	_paint_shader = null


func _apply_recursive(node: Node) -> void:
	if node == null or not is_instance_valid(node):
		return

	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		if mi.mesh != null:
			var surf_count := mi.mesh.get_surface_count()
			for i in range(surf_count):
				var active_mat := mi.get_active_material(i)
				var paint_slot := _classify_paint_surface(mi, i, active_mat)
				if paint_slot == 0:
					continue
				var prev_override := mi.get_surface_override_material(i)
				var target_mat := _secondary_mat if paint_slot == 2 else _primary_mat
				if target_mat != null:
					mi.set_surface_override_material(i, target_mat)
					_applied_surfaces.append({
						"mesh": mi,
						"surface": i,
						"prev_override": prev_override,
					})

	for child in node.get_children():
		_apply_recursive(child)


func _classify_paint_surface(mi: MeshInstance3D, _surf_idx: int, mat: Material) -> int:
	var node_name := mi.name.to_lower()
	var mat_name := mat.resource_name.to_lower() if mat != null else ""

	for token in EXCLUDED_MATERIAL_TOKENS:
		if token in mat_name:
			return 0

	for token in EXCLUDED_NODE_TOKENS:
		if token in node_name:
			return 0

	# Preserve mirror glass mesh while allowing painted mirror housing (Color1/Color2)
	if node_name.ends_with("mirror") and not ("color" in node_name):
		return 0

	# Explicit automotive paint slots (e.g., Paint 1 Carmine / Paint 2 Carmine)
	if "paint 2" in mat_name or "color2" in node_name or "roof" in node_name or "topgrill" in node_name:
		return 2
	if "paint" in mat_name or "carpaint" in mat_name or "clearcoat" in mat_name:
		return 1

	# Heuristic fallback for unlabeled exterior body panels
	if mat is BaseMaterial3D:
		var base_mat := mat as BaseMaterial3D
		if base_mat.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED or base_mat.emission_enabled:
			return 0
	if node_name.begins_with("body") and mi.mesh != null:
		var diag := mi.mesh.get_aabb().size.length()
		if diag >= 0.45:
			return 1

	return 0


func _sync_uniforms() -> void:
	if _primary_mat != null:
		_primary_mat.set_shader_parameter("wetness", _wetness)
		_primary_mat.set_shader_parameter("damage", _damage)
	if _secondary_mat != null:
		_secondary_mat.set_shader_parameter("wetness", _wetness)
		_secondary_mat.set_shader_parameter("damage", _damage)
