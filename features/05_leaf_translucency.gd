extends RefCounted

const MODULE_NAME := "leaf_translucency"
const TITLE := "Leaf & Foliage Translucency"

const SHADER_PATH := "res://shaders/leaf_translucency.gdshader"

const FOLIAGE_TOKENS := ["tree", "fir", "foliage", "twig", "leaf", "leaves", "needle", "fern", "pine", "bush", "shrub"]
const SKIP_TOKENS := ["bark", "trunk", "dead", "branch", "wood", "stem", "road", "rail", "car", "rock", "moss", "terrain", "water", "post", "guard"]

var _shader: Shader = null
var _material_cache: Dictionary = {} # int(orig_mat.get_instance_id()) -> ShaderMaterial
var _materials: Array[ShaderMaterial] = []
var _restorations: Array[Dictionary] = []

var _sun_amount: float = 1.0
var _wetness: float = 0.0
var _warmth: float = 0.0
var _scanned: bool = false


func init(ctx: Dictionary) -> void:
	dispose()
	if not ResourceLoader.exists(SHADER_PATH):
		return
	_shader = load(SHADER_PATH) as Shader
	if _shader == null:
		return

	_sun_amount = clampf(float(ctx.get("sun_amount", 1.0)), 0.0, 1.0)
	_wetness = clampf(float(ctx.get("weather", 0.0)), 0.0, 1.0)
	_warmth = _compute_warmth(_sun_amount)

	_scan_and_apply(ctx)
	_apply_frame_uniforms(ctx, 1.0)


func update(ctx: Dictionary, dt: float) -> void:
	if _shader == null:
		return
	if bool(ctx.get("paused", false)):
		return
	if not _scanned and _materials.is_empty():
		_scan_and_apply(ctx)
	if _materials.is_empty():
		return

	var target_sun := clampf(float(ctx.get("sun_amount", 1.0)), 0.0, 1.0)
	var target_wet := clampf(float(ctx.get("weather", 0.0)), 0.0, 1.0)
	var target_warmth := _compute_warmth(target_sun)

	var blend := minf(1.0, maxf(dt, 0.0) * 5.0)
	_sun_amount = lerpf(_sun_amount, target_sun, blend)
	_wetness = lerpf(_wetness, target_wet, blend)
	_warmth = lerpf(_warmth, target_warmth, blend)

	_apply_frame_uniforms(ctx, dt)


func dispose() -> void:
	for entry in _restorations:
		var node: Variant = entry.get("node")
		if node == null or not is_instance_valid(node):
			continue
		var kind: String = entry.get("kind", "")
		if kind == "surface_override" and node is MeshInstance3D:
			var mi := node as MeshInstance3D
			var surf: int = int(entry.get("surface", 0))
			var mesh := mi.mesh
			if mesh != null and surf >= 0 and surf < mesh.get_surface_count():
				mi.set_surface_override_material(surf, entry.get("prev") as Material)
		elif kind == "material_override" and node is GeometryInstance3D:
			(node as GeometryInstance3D).material_override = entry.get("prev") as Material
		elif kind == "mesh_surface" and node is MultiMeshInstance3D:
			var mmi := node as MultiMeshInstance3D
			if mmi.multimesh != null and mmi.multimesh.mesh != null:
				var surf: int = int(entry.get("surface", 0))
				var mesh := mmi.multimesh.mesh
				if surf >= 0 and surf < mesh.get_surface_count():
					mesh.surface_set_material(surf, entry.get("prev") as Material)

	_restorations.clear()
	_materials.clear()
	_material_cache.clear()
	_shader = null
	_scanned = false


func _scan_and_apply(ctx: Dictionary) -> void:
	var visited := {}
	var roots: Array[Node] = []

	_collect_nodes(ctx.get("foliage_nodes"), roots)

	var world_var: Variant = ctx.get("world")
	var world_node: Node = world_var as Node if world_var is Node else null
	if world_node != null and is_instance_valid(world_node):
		_collect_nodes(world_node.get("foliage_nodes"), roots)
		_collect_nodes(world_node.get("forest_nodes"), roots)
		_collect_nodes(world_node.get("scan_nodes"), roots)
		roots.append(world_node)

	var car_root: Node = ctx.get("car_root") as Node
	var car_visual: Node = ctx.get("car_visual") as Node
	for root in roots:
		if root != null and is_instance_valid(root):
			_traverse_node(root, false, visited, world_var, car_root, car_visual)

	_scanned = true


func _collect_nodes(source: Variant, out: Array[Node]) -> void:
	if source is Node:
		out.append(source as Node)
	elif source is Array:
		for item in source:
			if item is Node:
				out.append(item as Node)


func _traverse_node(node: Node, ancestor_foliage: bool, visited: Dictionary, world_var: Variant, car_root: Node, car_visual: Node) -> void:
	if node == null or not is_instance_valid(node):
		return
	if (car_root != null and node == car_root) or (car_visual != null and node == car_visual):
		return

	var nid := node.get_instance_id()
	if visited.has(nid):
		return
	visited[nid] = true

	var lower_name := node.name.to_lower()
	var has_foliage_name := _has_any_token(lower_name, FOLIAGE_TOKENS)
	if not has_foliage_name and _has_any_token(lower_name, ["road", "rail", "car", "rock", "terrain", "water", "headlight", "rain"]):
		return

	var is_foliage_hint := ancestor_foliage or has_foliage_name

	if node is MeshInstance3D:
		_process_mesh_instance(node as MeshInstance3D, is_foliage_hint, world_var)
	elif node is MultiMeshInstance3D:
		_process_multimesh_instance(node as MultiMeshInstance3D, is_foliage_hint, world_var)

	for child in node.get_children():
		_traverse_node(child, is_foliage_hint, visited, world_var, car_root, car_visual)


func _process_mesh_instance(mi: MeshInstance3D, is_foliage_hint: bool, world_var: Variant) -> void:
	var mesh := mi.mesh
	if mesh == null:
		return

	var mat_override := mi.material_override
	if mat_override != null and _is_world_non_foliage_mat(mat_override, world_var):
		return

	var mi_name := mi.name.to_lower()
	if _has_any_token(mi_name, SKIP_TOKENS) and not _has_any_token(mi_name, FOLIAGE_TOKENS):
		return

	var surface_count := mesh.get_surface_count()
	for s in range(surface_count):
		var prev_override := mi.get_surface_override_material(s)
		var active_mat: Material = prev_override if prev_override != null else mesh.surface_get_material(s)
		if active_mat == null or _is_world_non_foliage_mat(active_mat, world_var):
			continue
		if not _should_convert_surface(mi_name, active_mat, is_foliage_hint):
			continue

		var shader_mat := _get_or_create_shader_material(active_mat)
		if shader_mat == null:
			continue
		mi.set_surface_override_material(s, shader_mat)
		_restorations.append({
			"node": mi,
			"kind": "surface_override",
			"surface": s,
			"prev": prev_override,
		})


func _process_multimesh_instance(mmi: MultiMeshInstance3D, is_foliage_hint: bool, world_var: Variant) -> void:
	var mm := mmi.multimesh
	if mm == null or mm.mesh == null:
		return

	var mesh := mm.mesh
	# Skip guardrail BoxMesh and puddle PlaneMesh
	if mesh is BoxMesh or mesh is PlaneMesh:
		return

	var prev_override := mmi.material_override
	if prev_override != null and _is_world_non_foliage_mat(prev_override, world_var):
		return

	var surf_count := mesh.get_surface_count()
	if surf_count == 0:
		return

	# Check whether this MultiMesh is procedural forest foliage (ArrayMesh with vertex-colored StandardMaterial3D)
	var first_mat: Material = prev_override if prev_override != null else mesh.surface_get_material(0)
	var is_procedural_tree := (
		mesh is ArrayMesh
		and first_mat is StandardMaterial3D
		and (first_mat as StandardMaterial3D).vertex_color_use_as_albedo
	)

	var mmi_name := mmi.name.to_lower()
	if surf_count == 1:
		if first_mat == null or _is_world_non_foliage_mat(first_mat, world_var):
			return
		if not is_procedural_tree and not _should_convert_surface(mmi_name, first_mat, is_foliage_hint):
			return
		var shader_mat := _get_or_create_shader_material(first_mat)
		if shader_mat == null:
			return
		mmi.material_override = shader_mat
		_restorations.append({
			"node": mmi,
			"kind": "material_override",
			"prev": prev_override,
		})
	else:
		for s in range(surf_count):
			var smat := mesh.surface_get_material(s)
			if smat == null or _is_world_non_foliage_mat(smat, world_var):
				continue
			if not is_procedural_tree and not _should_convert_surface(mmi_name, smat, is_foliage_hint):
				continue
			var shader_mat := _get_or_create_shader_material(smat)
			if shader_mat == null:
				continue
			mesh.surface_set_material(s, shader_mat)
			_restorations.append({
				"node": mmi,
				"kind": "mesh_surface",
				"surface": s,
				"prev": smat,
			})


func _should_convert_surface(node_name: String, mat: Material, is_foliage_hint: bool) -> bool:
	if mat is ShaderMaterial:
		var sm := mat as ShaderMaterial
		if sm.shader == _shader:
			return false
		# Do not overwrite unrelated custom shaders
		return false

	var mat_name := mat.resource_name.to_lower()
	# Explicit skip tokens on material name always win (e.g., fir_tree_01_bark, fir_tree_01_trunk_a, fir_tree_01_dead_branches)
	if _has_any_token(mat_name, SKIP_TOKENS):
		return false

	if _has_any_token(mat_name, FOLIAGE_TOKENS):
		return true

	# If ancestor/node indicates foliage and material is not skipped, convert only if single-surface or transparent/vertex-colored foliage
	if is_foliage_hint:
		if mat is StandardMaterial3D:
			var std := mat as StandardMaterial3D
			if std.vertex_color_use_as_albedo or std.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
				return true
			if _has_any_token(node_name, FOLIAGE_TOKENS) and mat_name.is_empty():
				return true
	return false


func _is_world_non_foliage_mat(mat: Material, world_var: Variant) -> bool:
	if world_var == null or not (world_var is Object):
		return false
	var obj := world_var as Object
	if mat == obj.get("terrain_mat") or mat == obj.get("road_mat") or mat == obj.get("water_mat"):
		return true
	return false


func _get_or_create_shader_material(orig_mat: Material) -> ShaderMaterial:
	if _shader == null or orig_mat == null:
		return null

	var key := orig_mat.get_instance_id()
	if _material_cache.has(key):
		return _material_cache[key] as ShaderMaterial

	var sm := ShaderMaterial.new()
	sm.shader = _shader

	if orig_mat is StandardMaterial3D:
		var std := orig_mat as StandardMaterial3D
		sm.set_shader_parameter("base_color", std.albedo_color)
		sm.set_shader_parameter("use_vertex_color", std.vertex_color_use_as_albedo)
		sm.set_shader_parameter("base_roughness", std.roughness)

		if std.albedo_texture != null:
			sm.set_shader_parameter("albedo_tex", std.albedo_texture)
			sm.set_shader_parameter("has_albedo_tex", true)
		else:
			sm.set_shader_parameter("has_albedo_tex", false)

		if std.normal_enabled and std.normal_texture != null:
			sm.set_shader_parameter("normal_tex", std.normal_texture)
			sm.set_shader_parameter("has_normal_tex", true)
			sm.set_shader_parameter("normal_scale", std.normal_scale)
		else:
			sm.set_shader_parameter("has_normal_tex", false)

		if std.roughness_texture != null:
			sm.set_shader_parameter("roughness_tex", std.roughness_texture)
			sm.set_shader_parameter("has_roughness_tex", true)
			sm.set_shader_parameter("roughness_channel", _channel_to_int(std.roughness_texture_channel))
		else:
			sm.set_shader_parameter("has_roughness_tex", false)
	else:
		sm.set_shader_parameter("base_color", Color(1.0, 1.0, 1.0, 1.0))
		sm.set_shader_parameter("use_vertex_color", true)
		sm.set_shader_parameter("has_albedo_tex", false)
		sm.set_shader_parameter("has_normal_tex", false)
		sm.set_shader_parameter("has_roughness_tex", false)

	sm.set_shader_parameter("alpha_scissor", 0.42)
	sm.set_shader_parameter("backlight_color", Color(0.32, 0.56, 0.14))
	sm.set_shader_parameter("wind_direction", Vector2(0.85, 0.52))
	sm.set_shader_parameter("sway_height_start", 1.6)

	_material_cache[key] = sm
	_materials.append(sm)
	return sm


func _apply_frame_uniforms(ctx: Dictionary, _dt: float) -> void:
	var sun_dir := Vector3(0.0, 0.7, 0.7)
	var sun := ctx.get("sun") as DirectionalLight3D
	if sun != null and is_instance_valid(sun):
		var sun_basis := sun.global_basis if sun.is_inside_tree() else sun.basis
		sun_dir = sun_basis.z.normalized()

	var strength := lerpf(0.24, 0.12, _wetness)
	var wind_amp := lerpf(0.06, 0.12, _wetness)
	var wind_spd := lerpf(1.25, 1.80, _wetness)

	for sm in _materials:
		if sm == null or not is_instance_valid(sm):
			continue
		sm.set_shader_parameter("sun_amount", _sun_amount)
		sm.set_shader_parameter("sun_elevation_warmth", _warmth)
		sm.set_shader_parameter("sun_direction", sun_dir)
		sm.set_shader_parameter("backlight_strength", strength)
		sm.set_shader_parameter("wetness", _wetness)
		sm.set_shader_parameter("wind_strength", wind_amp)
		sm.set_shader_parameter("wind_speed", wind_spd)


func _compute_warmth(sun_amt: float) -> float:
	if sun_amt <= 0.02:
		return 0.0
	return clampf(1.0 - absf(sun_amt - 0.28) / 0.28, 0.0, 1.0)


func _channel_to_int(ch: BaseMaterial3D.TextureChannel) -> int:
	match ch:
		BaseMaterial3D.TEXTURE_CHANNEL_RED:
			return 0
		BaseMaterial3D.TEXTURE_CHANNEL_GREEN:
			return 1
		BaseMaterial3D.TEXTURE_CHANNEL_BLUE:
			return 2
		BaseMaterial3D.TEXTURE_CHANNEL_ALPHA:
			return 3
	return 1


func _has_any_token(text: String, tokens: Array) -> bool:
	for t in tokens:
		if text.contains(String(t)):
			return true
	return false
