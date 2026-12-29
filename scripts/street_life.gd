class_name StreetLife
extends Node3D
## Prompts #1, #4, #7, #8:
## - Basic procedural 3D car mesh (traffic) moving along RoadGraph avenues
## - Instanced pedestrians walking sidewalks via MultiMeshInstance3D
## - Instanced emissive neon shop signs on Midtown/Downtown buildings
## - Volumetric-style soft glowing light cones under street lamps at night

var _traffic_mm: MultiMesh
var _traffic_segs: Array = []
var _traffic_t: PackedFloat32Array = []
var _traffic_spd: PackedFloat32Array = []
var _traffic_dir: PackedFloat32Array = []

var _ped_mm: MultiMesh
var _ped_segs: Array = []
var _ped_t: PackedFloat32Array = []
var _ped_spd: PackedFloat32Array = []
var _ped_side: PackedFloat32Array = []

var _neon_mat: StandardMaterial3D
var _cone_mat: ShaderMaterial
var _time: float = 0.0

## Reusable basic procedural 3D car mesh with body, cabin, lights & 4 wheels (Prompt #1)
static func create_basic_car_mesh(paint_col: Color) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var add_box := func(center: Vector3, sz: Vector3, col: Color):
		var hx := sz.x * 0.5; var hy := sz.y * 0.5; var hz := sz.z * 0.5
		var p := [
			center + Vector3(-hx, -hy, -hz), center + Vector3(hx, -hy, -hz),
			center + Vector3(hx, hy, -hz), center + Vector3(-hx, hy, -hz),
			center + Vector3(-hx, -hy, hz), center + Vector3(hx, -hy, hz),
			center + Vector3(hx, hy, hz), center + Vector3(-hx, hy, hz),
		]
		var faces := [
			[0,1,2,3,Vector3.FORWARD], [5,4,7,6,Vector3.BACK],
			[4,0,3,7,Vector3.LEFT], [1,5,6,2,Vector3.RIGHT],
			[3,2,6,7,Vector3.UP], [4,5,1,0,Vector3.DOWN],
		]
		for f in faces:
			st.set_color(col); st.set_normal(f[4])
			st.add_vertex(p[f[0]]); st.add_vertex(p[f[1]]); st.add_vertex(p[f[2]])
			st.add_vertex(p[f[0]]); st.add_vertex(p[f[2]]); st.add_vertex(p[f[3]])
	add_box.call(Vector3(0, 0.58, 0), Vector3(1.88, 0.56, 4.35), paint_col)
	add_box.call(Vector3(0, 1.08, 0.15), Vector3(1.56, 0.52, 2.25), Color(0.14, 0.19, 0.26))
	# Headlights & taillights
	add_box.call(Vector3(-0.62, 0.62, -2.18), Vector3(0.42, 0.16, 0.08), Color(1.0, 0.95, 0.80))
	add_box.call(Vector3(0.62, 0.62, -2.18), Vector3(0.42, 0.16, 0.08), Color(1.0, 0.95, 0.80))
	add_box.call(Vector3(-0.62, 0.62, 2.18), Vector3(0.44, 0.16, 0.08), Color(0.95, 0.12, 0.16))
	add_box.call(Vector3(0.62, 0.62, 2.18), Vector3(0.44, 0.16, 0.08), Color(0.95, 0.12, 0.16))
	# 4 wheels
	for wx in [-0.90, 0.90]:
		for wz in [-1.35, 1.35]:
			add_box.call(Vector3(wx, 0.34, wz), Vector3(0.28, 0.64, 0.64), Color(0.09, 0.09, 0.11))
	return st.commit()

func populate(road_graph) -> void:
	name = "StreetLife"
	if road_graph == null or road_graph.segments.is_empty():
		return
	var town_segs := []
	for seg in road_graph.segments:
		if seg.has_sidewalks:
			town_segs.append(seg)
	if town_segs.is_empty():
		return

	var rng := RandomNumberGenerator.new()
	rng.seed = 777

	# 1) Instanced Traffic Cars (MultiMesh)
	var car_mesh := create_basic_car_mesh(Color(0.85, 0.87, 0.90))
	var car_mat := StandardMaterial3D.new()
	car_mat.vertex_color_use_as_albedo = true
	car_mat.metallic = 0.72
	car_mat.roughness = 0.24
	car_mesh.surface_set_material(0, car_mat)
	var car_count := mini(10, town_segs.size())
	_traffic_mm = MultiMesh.new()
	_traffic_mm.transform_format = MultiMesh.TRANSFORM_3D
	_traffic_mm.use_colors = true
	_traffic_mm.mesh = car_mesh
	_traffic_mm.instance_count = car_count
	var car_pal := [Color(0.86, 0.18, 0.20), Color(0.20, 0.45, 0.85), Color(0.90, 0.92, 0.94), Color(0.22, 0.62, 0.38), Color(0.88, 0.68, 0.18)]
	for i in range(car_count):
		_traffic_segs.append(town_segs[i % town_segs.size()])
		_traffic_t.append(rng.randf())
		_traffic_spd.append(rng.randf_range(0.14, 0.28))
		_traffic_dir.append(1.0 if i % 2 == 0 else -1.0)
		_traffic_mm.set_instance_color(i, car_pal[i % car_pal.size()])
	var traffic_inst := MultiMeshInstance3D.new()
	traffic_inst.multimesh = _traffic_mm
	traffic_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	traffic_inst.visibility_range_end = 260.0
	add_child(traffic_inst)

	# 2) Instanced Pedestrians walking sidewalks (MultiMesh)
	var ped_mesh := CapsuleMesh.new()
	ped_mesh.radius = 0.22
	ped_mesh.height = 1.68
	var ped_mat := StandardMaterial3D.new()
	ped_mat.vertex_color_use_as_albedo = true
	ped_mat.roughness = 0.82
	ped_mesh.material = ped_mat
	var ped_count := 18
	_ped_mm = MultiMesh.new()
	_ped_mm.transform_format = MultiMesh.TRANSFORM_3D
	_ped_mm.use_colors = true
	_ped_mm.mesh = ped_mesh
	_ped_mm.instance_count = ped_count
	var ped_pal := [Color(0.82, 0.34, 0.28), Color(0.26, 0.48, 0.72), Color(0.84, 0.74, 0.32), Color(0.38, 0.38, 0.42), Color(0.68, 0.36, 0.64)]
	for i in range(ped_count):
		_ped_segs.append(town_segs[rng.randi() % town_segs.size()])
		_ped_t.append(rng.randf())
		_ped_spd.append(rng.randf_range(0.03, 0.06))
		_ped_side.append(-1.0 if i % 2 == 0 else 1.0)
		_ped_mm.set_instance_color(i, ped_pal[i % ped_pal.size()])
	var ped_inst := MultiMeshInstance3D.new()
	ped_inst.multimesh = _ped_mm
	ped_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	ped_inst.visibility_range_end = 190.0
	add_child(ped_inst)

	# 3) Emissive Neon Shop Signs along Midtown/Downtown blocks (Prompt #7)
	_neon_mat = StandardMaterial3D.new()
	_neon_mat.vertex_color_use_as_albedo = true
	_neon_mat.emission_enabled = true
	_neon_mat.emission = Color(1.0, 1.0, 1.0)
	_neon_mat.emission_energy_multiplier = 0.0
	var sign_mesh := BoxMesh.new()
	sign_mesh.size = Vector3(3.2, 0.72, 0.22)
	sign_mesh.material = _neon_mat
	var neon_pal := [Color(0.05, 0.92, 1.0), Color(1.0, 0.18, 0.58), Color(1.0, 0.72, 0.14), Color(0.55, 0.32, 1.0)]
	var mm_n := MultiMesh.new()
	mm_n.transform_format = MultiMesh.TRANSFORM_3D
	mm_n.use_colors = true
	mm_n.mesh = sign_mesh
	mm_n.instance_count = mini(16, road_graph.building_lots.size())
	for i in range(mm_n.instance_count):
		var lot: Dictionary = road_graph.building_lots[i]
		var lp: Vector3 = lot["pos"]
		var dz: Vector3 = lot["dir_z"]
		var yaw := atan2(dz.x, dz.z)
		mm_n.set_instance_transform(i, Transform3D(Basis(Vector3.UP, yaw), lp + dz * 6.2 + Vector3.UP * 3.8))
		mm_n.set_instance_color(i, neon_pal[i % neon_pal.size()])
	var neon_inst := MultiMeshInstance3D.new()
	neon_inst.multimesh = mm_n
	neon_inst.visibility_range_end = 280.0
	add_child(neon_inst)

	# 4) Volumetric-style soft glowing light cones under street lamps (Prompt #8 — Fresnel + vertical fade, ZERO hard edges!)
	var cone_sh := Shader.new()
	cone_sh.code = """shader_type spatial;
render_mode blend_add, depth_draw_never, cull_disabled, unshaded;
uniform float strength = 0.0;
uniform vec3 lamp_col = vec3(1.0, 0.84, 0.52);
void fragment() {
	float v_fade = smoothstep(0.0, 0.65, 1.0 - UV.y) * smoothstep(1.0, 0.68, UV.y);
	float edge = pow(abs(dot(normalize(NORMAL), normalize(VIEW))), 2.4);
	ALBEDO = lamp_col;
	ALPHA = v_fade * edge * strength;
}
"""
	_cone_mat = ShaderMaterial.new()
	_cone_mat.shader = cone_sh
	_cone_mat.set_shader_parameter("strength", 0.0)
	var cone_mesh := CylinderMesh.new()
	cone_mesh.top_radius = 0.18
	cone_mesh.bottom_radius = 2.85
	cone_mesh.height = 5.1
	cone_mesh.radial_segments = 16
	cone_mesh.cap_top = false
	cone_mesh.cap_bottom = false
	cone_mesh.material = _cone_mat
	var lamp_n: int = road_graph.streetlight_positions.size()
	if lamp_n > 0:
		var mm_c := MultiMesh.new()
		mm_c.transform_format = MultiMesh.TRANSFORM_3D
		mm_c.mesh = cone_mesh
		mm_c.instance_count = lamp_n
		for i in range(lamp_n):
			var sp: Vector3 = road_graph.streetlight_positions[i]
			mm_c.set_instance_transform(i, Transform3D(Basis.IDENTITY, sp + Vector3.UP * 2.7))
		var cone_inst := MultiMeshInstance3D.new()
		cone_inst.multimesh = mm_c
		cone_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		cone_inst.visibility_range_end = 220.0
		add_child(cone_inst)

func tick(dt: float, night_factor: float) -> void:
	_time += dt
	if _neon_mat != null:
		_neon_mat.emission_energy_multiplier = night_factor * 2.4
	if _cone_mat != null:
		_cone_mat.set_shader_parameter("strength", night_factor * 0.16)
	if _traffic_mm != null:
		for i in range(_traffic_segs.size()):
			var seg = _traffic_segs[i]
			_traffic_t[i] = fposmod(_traffic_t[i] + _traffic_spd[i] * _traffic_dir[i] * dt + 1.0, 1.0)
			var delta: Vector3 = seg.b.pos - seg.a.pos
			var dir := delta.normalized() * _traffic_dir[i]
			var r_vec := Vector3(dir.z, 0.0, -dir.x).normalized()
			var p: Vector3 = seg.a.pos.lerp(seg.b.pos, _traffic_t[i]) + r_vec * -2.6 + Vector3.UP * 0.08
			var yaw := atan2(-dir.x, -dir.z)
			_traffic_mm.set_instance_transform(i, Transform3D(Basis(Vector3.UP, yaw), p))
	if _ped_mm != null:
		for i in range(_ped_segs.size()):
			var seg = _ped_segs[i]
			_ped_t[i] = fposmod(_ped_t[i] + _ped_spd[i] * dt, 1.0)
			var delta: Vector3 = seg.b.pos - seg.a.pos
			var dir := delta.normalized()
			var r_vec := Vector3(dir.z, 0.0, -dir.x).normalized()
			var p: Vector3 = seg.a.pos.lerp(seg.b.pos, _ped_t[i]) + r_vec * (_ped_side[i] * (seg.width * 0.5 + 1.25)) + Vector3.UP * (0.98 + absf(sin(_time * 7.5 + float(i))) * 0.05)
			_ped_mm.set_instance_transform(i, Transform3D(Basis.IDENTITY, p))
