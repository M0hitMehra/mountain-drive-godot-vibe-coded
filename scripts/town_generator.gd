class_name TownGenerator
extends Node3D
## Procedural town & skyscraper generator anchored strictly on RoadGraph BuildingLots.
## Outskirts (1-2 story), Midtown (3-8 story), Downtown (10-40 story skyscrapers).
## Uses skyscraper_facade.gdshader (reflective day / emissive night), BoxShape3D colliders
## on layer 16 for chase-camera building collision avoidance, and MultiMesh streetlights.

const FacadeShader = preload("res://shaders/skyscraper_facade.gdshader")
const RoadGraph = preload("res://scripts/road_graph.gd")

var _facade_mats: Array[ShaderMaterial] = []
var _lamp_bulb_mat: StandardMaterial3D
var _lamp_lights: Array[OmniLight3D] = []
var building_boxes: Array[AABB] = []
var _building_count: int = 0

func build_town(road_graph: RoadGraph) -> void:
	name = "TownGenerator"
	_facade_mats.clear()
	_lamp_lights.clear()
	building_boxes.clear()
	_building_count = 0

	if road_graph == null or road_graph.building_lots.is_empty():
		return

	var rng := RandomNumberGenerator.new()
	rng.seed = 4096

	var concrete_pal := [
		Color(0.32, 0.34, 0.38),
		Color(0.42, 0.40, 0.37),
		Color(0.24, 0.27, 0.32),
		Color(0.36, 0.37, 0.39),
	]
	var glass_pal := [
		Color(0.10, 0.20, 0.32),
		Color(0.14, 0.26, 0.34),
		Color(0.18, 0.20, 0.26),
		Color(0.08, 0.16, 0.24),
	]

	for i in range(road_graph.building_lots.size()):
		var lot: Dictionary = road_graph.building_lots[i]
		var zone: String = str(lot["zone"])
		var pos: Vector3 = lot["pos"]
		var sx: float = float(lot["size_x"]) * rng.randf_range(0.76, 0.96)
		var sz: float = float(lot["size_z"]) * rng.randf_range(0.76, 0.96)
		var stories: int = 2
		match zone:
			"Outskirts": stories = rng.randi_range(1, 2)
			"Midtown": stories = rng.randi_range(3, 8)
			"Downtown": stories = rng.randi_range(12, 34)
		var height := float(stories) * 3.4

		var mat := ShaderMaterial.new()
		mat.shader = FacadeShader
		mat.set_shader_parameter("concrete_color", concrete_pal[rng.randi() % concrete_pal.size()])
		mat.set_shader_parameter("glass_tint", glass_pal[rng.randi() % glass_pal.size()])
		mat.set_shader_parameter("lit_density", rng.randf_range(0.28, 0.62))
		mat.set_shader_parameter("building_seed", float(i + 1))
		mat.set_shader_parameter("daylight", 0.8)
		mat.set_shader_parameter("wetness", 0.3)
		_facade_mats.append(mat)

		# Primary massing box
		var b_mesh := BoxMesh.new()
		b_mesh.size = Vector3(sx, height, sz)
		var b_inst := MeshInstance3D.new()
		b_inst.name = "%s_Bldg_%d" % [zone, i]
		b_inst.mesh = b_mesh
		b_inst.material_override = mat
		b_inst.position = pos + Vector3.UP * (height * 0.5)
		b_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		b_inst.visibility_range_end = 520.0 if zone == "Downtown" else 340.0
		add_child(b_inst)

		# Outskirts small houses: add pitched roof & small yard tree for a natural forest -> town transition!
		if zone == "Outskirts":
			var roof := MeshInstance3D.new()
			var rm := PrismMesh.new()
			rm.size = Vector3(sx + 0.8, 2.2, sz + 0.8)
			var rmat := StandardMaterial3D.new()
			rmat.albedo_color = Color(0.38, 0.22, 0.16) if i % 2 == 0 else Color(0.26, 0.28, 0.31)
			rmat.roughness = 0.88
			rm.material = rmat
			roof.mesh = rm
			roof.position = pos + Vector3.UP * (height + 1.1)
			roof.visibility_range_end = 340.0
			add_child(roof)

		# Downtown skyscraper architectural details: upper setback + rooftop spire/AC unit
		if zone == "Downtown" and stories >= 16:
			var top_h := height * 0.28
			var setback := MeshInstance3D.new()
			var sm := BoxMesh.new()
			sm.size = Vector3(sx * 0.66, top_h, sz * 0.66)
			setback.mesh = sm
			setback.material_override = mat
			setback.position = pos + Vector3.UP * (height + top_h * 0.5)
			setback.visibility_range_end = 520.0
			add_child(setback)

			var spire := MeshInstance3D.new()
			var spm := CylinderMesh.new()
			spm.top_radius = 0.08
			spm.bottom_radius = 0.24
			spm.height = 10.0
			var sp_mat := StandardMaterial3D.new()
			sp_mat.albedo_color = Color(0.65, 0.68, 0.72)
			sp_mat.metallic = 0.8
			sp_mat.roughness = 0.3
			spm.material = sp_mat
			spire.mesh = spm
			spire.position = pos + Vector3.UP * (height + top_h + 5.0)
			spire.visibility_range_end = 540.0
			add_child(spire)

		# Simple BoxShape3D collision per building on Layer 16 (camera collision avoidance!)
		var sb := StaticBody3D.new()
		sb.collision_layer = 16
		sb.collision_mask = 0
		sb.set_meta("surface", "concrete")
		var cs := CollisionShape3D.new()
		var bx := BoxShape3D.new()
		bx.size = Vector3(sx, height, sz)
		cs.shape = bx
		sb.add_child(cs)
		sb.position = pos + Vector3.UP * (height * 0.5)
		add_child(sb)
		building_boxes.append(AABB(pos - Vector3(sx * 0.5, 0.0, sz * 0.5), Vector3(sx, height, sz)))
		_building_count += 1

	_build_streetlights(road_graph)
	print("[TownGenerator] Built %d buildings (Outskirts/Midtown/Downtown) & %d streetlight poles" % [
		_building_count, road_graph.streetlight_positions.size()
	])

func _build_streetlights(road_graph: RoadGraph) -> void:
	if road_graph.streetlight_positions.is_empty():
		return
	var pole_mat := StandardMaterial3D.new()
	pole_mat.albedo_color = Color(0.20, 0.22, 0.25)
	pole_mat.metallic = 0.78
	pole_mat.roughness = 0.38
	var pole_mesh := CylinderMesh.new()
	pole_mesh.top_radius = 0.06
	pole_mesh.bottom_radius = 0.09
	pole_mesh.height = 5.4
	pole_mesh.radial_segments = 6
	pole_mesh.material = pole_mat

	_lamp_bulb_mat = StandardMaterial3D.new()
	_lamp_bulb_mat.albedo_color = Color(1.0, 0.88, 0.64)
	_lamp_bulb_mat.emission_enabled = true
	_lamp_bulb_mat.emission = Color(1.0, 0.82, 0.48)
	_lamp_bulb_mat.emission_energy_multiplier = 0.0
	var bulb_mesh := BoxMesh.new()
	bulb_mesh.size = Vector3(0.45, 0.14, 0.24)
	bulb_mesh.material = _lamp_bulb_mat

	var n := road_graph.streetlight_positions.size()
	var mm_p := MultiMesh.new()
	mm_p.transform_format = MultiMesh.TRANSFORM_3D
	mm_p.mesh = pole_mesh
	mm_p.instance_count = n
	var mm_b := MultiMesh.new()
	mm_b.transform_format = MultiMesh.TRANSFORM_3D
	mm_b.mesh = bulb_mesh
	mm_b.instance_count = n
	for i in range(n):
		var p: Vector3 = road_graph.streetlight_positions[i]
		mm_p.set_instance_transform(i, Transform3D(Basis.IDENTITY, p + Vector3.UP * 2.7))
		mm_b.set_instance_transform(i, Transform3D(Basis.IDENTITY, p + Vector3.UP * 5.45))
		# Add selective real OmniLight3D only every 8th pole to keep Intel Iris Xe FPS smooth
		if i % 8 == 0 and _lamp_lights.size() < 6:
			var ol := OmniLight3D.new()
			ol.position = p + Vector3.UP * 5.1
			ol.omni_range = 24.0
			ol.light_color = Color(1.0, 0.84, 0.54)
			ol.light_energy = 0.0
			ol.shadow_enabled = false
			add_child(ol)
			_lamp_lights.append(ol)

	var ip := MultiMeshInstance3D.new()
	ip.multimesh = mm_p
	ip.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ip.visibility_range_end = 280.0
	add_child(ip)
	var ib := MultiMeshInstance3D.new()
	ib.multimesh = mm_b
	ib.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ib.visibility_range_end = 340.0
	add_child(ib)

func update_lighting(daylight: float, wetness: float, streetlights_on: float) -> void:
	for mat in _facade_mats:
		mat.set_shader_parameter("daylight", daylight)
		mat.set_shader_parameter("wetness", wetness)
	if _lamp_bulb_mat != null:
		_lamp_bulb_mat.emission_energy_multiplier = streetlights_on * 4.5
	for ol in _lamp_lights:
		ol.light_energy = streetlights_on * 3.8
