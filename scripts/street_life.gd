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

## Hard-surface sculpted GT coupe mesh (Prompt #1 & #2: paint, glass, rubber, alloy PBR vertex-colored surfaces)
static func create_basic_car_mesh(paint_col: Color) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var add_tapered_box := func(center: Vector3, sz_bot: Vector3, sz_top: Vector3, col: Color, top_offset: Vector3 = Vector3.ZERO):
		var hxb := sz_bot.x * 0.5; var hzb := sz_bot.z * 0.5; var hy := sz_bot.y * 0.5
		var hxt := sz_top.x * 0.5; var hzt := sz_top.z * 0.5
		var p := [
			center + Vector3(-hxb, -hy, -hzb), center + Vector3(hxb, -hy, -hzb),
			center + top_offset + Vector3(hxt, hy, -hzt), center + top_offset + Vector3(-hxt, hy, -hzt),
			center + Vector3(-hxb, -hy, hzb), center + Vector3(hxb, -hy, hzb),
			center + top_offset + Vector3(hxt, hy, hzt), center + top_offset + Vector3(-hxt, hy, hzt),
		]
		var faces := [
			[0,1,2,3], [5,4,7,6], [4,0,3,7], [1,5,6,2], [3,2,6,7], [4,5,1,0],
		]
		for f in faces:
			var p0: Vector3 = p[int(f[0])]
			var p1: Vector3 = p[int(f[1])]
			var p2: Vector3 = p[int(f[2])]
			var p3: Vector3 = p[int(f[3])]
			var n: Vector3 = (p2 - p0).cross(p1 - p0).normalized()
			st.set_color(col); st.set_normal(n)
			st.add_vertex(p0); st.add_vertex(p1); st.add_vertex(p2)
			st.add_vertex(p0); st.add_vertex(p2); st.add_vertex(p3)

	var dark_trim := Color(0.08, 0.09, 0.11)
	var glass_col := Color(0.10, 0.16, 0.24)
	var rubber_col := Color(0.06, 0.06, 0.07)
	var alloy_col := Color(0.76, 0.79, 0.84)

	# Sculpted lower chassis + tapered nose hood + rear deck
	add_tapered_box.call(Vector3(0, 0.52, 0.0), Vector3(1.94, 0.42, 4.48), Vector3(1.86, 0.42, 4.22), paint_col)
	add_tapered_box.call(Vector3(0, 0.72, -1.28), Vector3(1.82, 0.22, 1.72), Vector3(1.66, 0.22, 1.48), paint_col, Vector3(0, 0, 0.18))
	add_tapered_box.call(Vector3(0, 0.74, 1.32), Vector3(1.86, 0.24, 1.62), Vector3(1.74, 0.24, 1.38), paint_col, Vector3(0, 0, -0.10))
	# Flared wheel fenders (4 corners)
	for fx in [-0.88, 0.88]:
		for fz in [-1.32, 1.30]:
			add_tapered_box.call(Vector3(fx, 0.62, fz), Vector3(0.28, 0.34, 0.96), Vector3(0.22, 0.34, 0.82), paint_col)
	# Raked fastback greenhouse / tinted glass cabin
	add_tapered_box.call(Vector3(0, 1.02, 0.12), Vector3(1.56, 0.46, 2.30), Vector3(1.24, 0.46, 1.32), glass_col, Vector3(0, 0, 0.22))
	add_tapered_box.call(Vector3(0, 1.24, 0.24), Vector3(1.24, 0.07, 1.26), Vector3(1.18, 0.07, 1.18), paint_col)
	# Aero: front splitter, side skirts, rear diffuser & dual exhaust tips
	add_tapered_box.call(Vector3(0, 0.26, -2.18), Vector3(1.96, 0.07, 0.38), Vector3(1.90, 0.07, 0.32), dark_trim)
	add_tapered_box.call(Vector3(-0.95, 0.30, 0.0), Vector3(0.14, 0.10, 2.15), Vector3(0.12, 0.10, 2.05), dark_trim)
	add_tapered_box.call(Vector3(0.95, 0.30, 0.0), Vector3(0.14, 0.10, 2.15), Vector3(0.12, 0.10, 2.05), dark_trim)
	add_tapered_box.call(Vector3(0, 0.32, 2.20), Vector3(1.68, 0.20, 0.28), Vector3(1.54, 0.20, 0.22), dark_trim)
	add_tapered_box.call(Vector3(-0.46, 0.34, 2.30), Vector3(0.14, 0.12, 0.16), Vector3(0.14, 0.12, 0.16), alloy_col)
	add_tapered_box.call(Vector3(0.46, 0.34, 2.30), Vector3(0.14, 0.12, 0.16), Vector3(0.14, 0.12, 0.16), alloy_col)
	# Rear GT wing spoiler + pylons
	add_tapered_box.call(Vector3(-0.56, 0.98, 1.98), Vector3(0.06, 0.30, 0.28), Vector3(0.05, 0.30, 0.20), dark_trim)
	add_tapered_box.call(Vector3(0.56, 0.98, 1.98), Vector3(0.06, 0.30, 0.28), Vector3(0.05, 0.30, 0.20), dark_trim)
	add_tapered_box.call(Vector3(0, 1.14, 2.02), Vector3(1.82, 0.06, 0.34), Vector3(1.86, 0.06, 0.28), dark_trim)
	# Recessed headlights & full-width taillight bar
	add_tapered_box.call(Vector3(-0.62, 0.64, -2.18), Vector3(0.44, 0.11, 0.08), Vector3(0.38, 0.11, 0.06), Color(1.0, 0.96, 0.84))
	add_tapered_box.call(Vector3(0.62, 0.64, -2.18), Vector3(0.44, 0.11, 0.08), Vector3(0.38, 0.11, 0.06), Color(1.0, 0.96, 0.84))
	add_tapered_box.call(Vector3(0.0, 0.66, 2.22), Vector3(1.58, 0.09, 0.06), Vector3(1.52, 0.09, 0.06), Color(1.0, 0.14, 0.18))
	# Rubber tires + bright alloy inner rims (4 wheels)
	for wx in [-0.90, 0.90]:
		for wz in [-1.34, 1.32]:
			add_tapered_box.call(Vector3(wx, 0.34, wz), Vector3(0.28, 0.66, 0.66), Vector3(0.26, 0.66, 0.62), rubber_col)
			add_tapered_box.call(Vector3(wx + signf(wx) * 0.09, 0.34, wz), Vector3(0.14, 0.42, 0.42), Vector3(0.14, 0.42, 0.38), alloy_col)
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

	# 5) Prompt #3: 400 Instanced Palm Trees lining town boulevards & perimeter (2 MultiMesh draw calls!)
	_build_palm_trees(road_graph, town_segs)

func _build_palm_trees(road_graph, town_segs: Array) -> void:
	const PALM_COUNT := 400
	var trunk_mesh := CylinderMesh.new()
	trunk_mesh.top_radius = 0.14
	trunk_mesh.bottom_radius = 0.28
	trunk_mesh.height = 8.4
	trunk_mesh.radial_segments = 6
	var trunk_mat := StandardMaterial3D.new()
	trunk_mat.albedo_color = Color(0.42, 0.31, 0.21)
	trunk_mat.roughness = 0.94
	trunk_mesh.material = trunk_mat

	# Arched multi-frond palm crown
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for f_i in range(7):
		var yaw := TAU * float(f_i) / 7.0
		var dir := Vector3(cos(yaw), 0.0, sin(yaw))
		var side := Vector3(-dir.z, 0.0, dir.x) * 0.42
		var p0 := Vector3(0, 0.1, 0)
		var p1 := dir * 2.1 + Vector3(0, 0.72, 0)
		var p2 := dir * 3.8 + Vector3(0, -0.45, 0)
		st.set_normal(Vector3.UP)
		st.add_vertex(p0 - side * 0.35); st.add_vertex(p0 + side * 0.35); st.add_vertex(p1 + side)
		st.add_vertex(p0 - side * 0.35); st.add_vertex(p1 + side); st.add_vertex(p1 - side)
		st.add_vertex(p1 - side); st.add_vertex(p1 + side); st.add_vertex(p2)
	var frond_mesh := st.commit()
	var frond_mat := StandardMaterial3D.new()
	frond_mat.albedo_color = Color(0.22, 0.48, 0.20)
	frond_mat.roughness = 0.86
	frond_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	frond_mesh.surface_set_material(0, frond_mat)

	var mm_tr := MultiMesh.new()
	mm_tr.transform_format = MultiMesh.TRANSFORM_3D
	mm_tr.mesh = trunk_mesh
	mm_tr.instance_count = PALM_COUNT
	var mm_cr := MultiMesh.new()
	mm_cr.transform_format = MultiMesh.TRANSFORM_3D
	mm_cr.mesh = frond_mesh
	mm_cr.instance_count = PALM_COUNT

	var rng := RandomNumberGenerator.new()
	rng.seed = 2048
	var placed := 0
	var tb: AABB = road_graph.town_bounds
	var base_y: float = road_graph.town_y
	# Place palms evenly along town sidewalk outer curbs first, then ring the town perimeter up to 400
	for seg in town_segs:
		var delta: Vector3 = seg.b.pos - seg.a.pos
		var d_n := delta.normalized()
		var r_v := Vector3(d_n.z, 0.0, -d_n.x).normalized()
		for k in range(5):
			if placed >= PALM_COUNT: break
			var u := (float(k) + 0.5) / 5.0
			for side in [-1.0, 1.0]:
				if placed >= PALM_COUNT: break
				var p: Vector3 = seg.a.pos.lerp(seg.b.pos, u) + r_v * (float(side) * (seg.width * 0.5 + 3.0))
				var sc := rng.randf_range(0.82, 1.28)
				var b := Basis(Vector3.UP, rng.randf_range(0, TAU)).rotated(r_v, rng.randf_range(-0.08, 0.08)).scaled(Vector3(sc, sc, sc))
				mm_tr.set_instance_transform(placed, Transform3D(b, Vector3(p.x, base_y + 4.1 * sc, p.z)))
				mm_cr.set_instance_transform(placed, Transform3D(b, Vector3(p.x, base_y + 8.1 * sc, p.z)))
				placed += 1
	while placed < PALM_COUNT:
		var ang := rng.randf_range(0.0, TAU)
		var rad := rng.randf_range(1.02, 1.38)
		var cx := tb.position.x + tb.size.x * 0.5
		var cz := tb.position.z + tb.size.z * 0.5
		var px := cx + cos(ang) * tb.size.x * 0.5 * rad
		var pz := cz + sin(ang) * tb.size.z * 0.5 * rad
		# Never spawn perimeter palms on the exit ramp corridor!
		var on_ramp := false
		for r_i in range(road_graph.ramp_points.size() - 1):
			var ra: Vector3 = road_graph.ramp_points[r_i]
			var rb: Vector3 = road_graph.ramp_points[r_i + 1]
			var rab := Vector2(rb.x - ra.x, rb.z - ra.z)
			var rt := clampf(Vector2(px - ra.x, pz - ra.z).dot(rab) / maxf(rab.length_squared(), 0.01), 0.0, 1.0)
			if Vector2(px, pz).distance_to(Vector2(ra.x + rab.x * rt, ra.z + rab.y * rt)) < 11.5:
				on_ramp = true
				break
		if on_ramp:
			continue
		var sc := rng.randf_range(0.78, 1.35)
		var b := Basis(Vector3.UP, rng.randf_range(0, TAU)).scaled(Vector3(sc, sc, sc))
		mm_tr.set_instance_transform(placed, Transform3D(b, Vector3(px, base_y + 4.1 * sc, pz)))
		mm_cr.set_instance_transform(placed, Transform3D(b, Vector3(px, base_y + 8.1 * sc, pz)))
		placed += 1

	var it := MultiMeshInstance3D.new()
	it.name = "InstancedPalmTrunks"
	it.multimesh = mm_tr
	it.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	it.visibility_range_end = 360.0
	add_child(it)
	var ic := MultiMeshInstance3D.new()
	ic.name = "InstancedPalmCrowns"
	ic.multimesh = mm_cr
	ic.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ic.visibility_range_end = 380.0
	add_child(ic)
	print("[StreetLife] Instanced %d palm trees along town avenues" % PALM_COUNT)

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
