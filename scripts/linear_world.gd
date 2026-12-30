extends Node3D
## Fixed, cinematic LINEAR world (NO infinite/repeating loops!):
##   -Z (Ahead at spawn): Alpine Mountain Peak lookout (solid cliff end of road at z = -182m)
##   z = -160 .. +60:     Connecting Jungle Highway (varied trees, destructible falling saplings,
##                        multi-height grass, dynamic rain-filled potholes that evaporate smoothly!)
##   z = +60  .. +115:    Outskirts (forest thins out, small pitched-roof houses with yard trees)
##   z = +115 .. +215:    Downtown Skyscrapers (parallax interior rooms + 3 ENTERABLE hollow lobbies!)
##   z = +215 .. +256:    Golden Sand Beach (sand grip 0.52, footprints & tire tracks)
##   +Z (+256 .. +460):   Animated Coastal Sea (waves + shoreline foam; sea end of road at z = +262m)

const SurfaceType = preload("res://scripts/surface_type.gd")
const FacadeShader = preload("res://shaders/skyscraper_facade.gdshader")
const SeaShader = preload("res://shaders/sea_water.gdshader")

const ROAD_MIN_Z := -184.0
const ROAD_MAX_Z := 262.0
const MOUNTAIN_END_Z := -182.0
const BEACH_START_Z := 214.0
const SHORE_Z := 256.0
const WORLD_HALF_X := 148.0
const ROAD_HALF_W := 6.6

var heights: PackedFloat32Array = []
var road: Array[Vector3] = []
var cumulative: PackedFloat32Array = []
var road_length := 0.0
var terrain_mat: ShaderMaterial
var road_mat: ShaderMaterial
var water_mat: ShaderMaterial
var sea_mat: ShaderMaterial
var surface_noise: FastNoiseLite
var forest_nodes: Array = []
var scan_nodes: Array = []
var rail_nodes: Array = []
var offroad_trails: Array = []
var trailhead_openings: Array[Vector3] = []
var puddle_positions: Array[Vector4] = []
var pothole_positions: Array[Vector3] = [] # x, z, radius
var pothole_water_meshes: Array[MeshInstance3D] = []
var ford_pos := Vector3(0.0, 0.0, 256.0)
var ford_depth_m := 0.30
var ford_radius := 14.0

var solid_boxes: Array[AABB] = []
var facade_mats: Array[ShaderMaterial] = []
var lamp_bulb_mat: StandardMaterial3D
var lamp_cone_mat: ShaderMaterial
var lamp_lights: Array[OmniLight3D] = []
var lobby_lights: Array[OmniLight3D] = []
var neon_mat: StandardMaterial3D
var road_graph = null
var town_generator = null

var _tree_grid: Dictionary = {}
var _saplings: Array[Dictionary] = [] # {node, x, z, r, fallen, fall_t, fall_axis}
var _ripple_buf: Array[Vector4] = []
var _ripple_idx: int = 0
var _ripple_time: float = 0.0
var _frond_tex: ImageTexture
var _falling_saplings: Array[Dictionary] = []

func load_world() -> void:
	surface_noise = FastNoiseLite.new()
	surface_noise.seed = 2026
	surface_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	surface_noise.frequency = 0.045
	surface_noise.fractal_octaves = 3

	terrain_mat = ShaderMaterial.new()
	terrain_mat.shader = preload("res://shaders/terrain.gdshader")
	terrain_mat.set_shader_parameter("forest_tex", preload("res://assets/forest_diff.jpg"))
	terrain_mat.set_shader_parameter("rock_tex", preload("res://assets/rock_diff.jpg"))
	terrain_mat.set_shader_parameter("normal_tex", preload("res://assets/forest_nor.jpg"))

	road_mat = ShaderMaterial.new()
	road_mat.shader = preload("res://shaders/road.gdshader")
	road_mat.set_shader_parameter("color_tex", preload("res://assets/road4k/color.jpg"))
	road_mat.set_shader_parameter("normal_tex", preload("res://assets/road4k/normal.jpg"))
	road_mat.set_shader_parameter("rough_tex", preload("res://assets/asphalt_rough.jpg"))

	water_mat = ShaderMaterial.new()
	water_mat.shader = preload("res://shaders/water_ripples.gdshader")
	sea_mat = ShaderMaterial.new()
	sea_mat.shader = SeaShader
	sea_mat.set_shader_parameter("shore_z", SHORE_Z)

	_frond_tex = _make_frond_texture()
	_build_road_centerline()
	_build_terrain_mesh()
	_build_highway_and_beach()
	_build_mountain_backdrop()
	_build_jungle_and_saplings()
	_build_varied_grass()
	_build_potholes_and_puddles()
	_build_city_and_enterable_lobbies()
	_build_sea_and_shore()
	_init_ripple_buffer()
	print("[LinearWorld] Fixed Mountain(-182m) <-> Jungle <-> City(3 Enterable Lobbies + Parallax) <-> Beach <-> Sea(+262m) | Trees=%d | Saplings=%d | Potholes=%d" % [
		_count_static_trees(), _saplings.size(), pothole_positions.size()
	])

func _count_static_trees() -> int:
	var c := 0
	for k in _tree_grid.keys():
		c += (_tree_grid[k] as Array).size()
	return c

func _road_x(z: float) -> float:
	# Subtle cinematic S-sweep through the jungle, straight boulevard through city & beach
	if z > 40.0:
		return 0.0
	var t := clampf((40.0 - z) / 220.0, 0.0, 1.0)
	return sin(t * PI * 1.45) * 9.5 * smoothstep(0.0, 0.25, t) * (1.0 - smoothstep(0.85, 1.0, t))

func _road_y(z: float) -> float:
	# Gently rises toward the Alpine Mountain lookout (-Z), level flat through City & sloping gently to Beach (+Z)
	if z < -60.0:
		var u := clampf((-60.0 - z) / 124.0, 0.0, 1.0)
		return u * u * 18.0
	if z > 205.0:
		var u := clampf((z - 205.0) / 55.0, 0.0, 1.0)
		return -u * 1.85
	return 0.0

func ground_height(x: float, z: float) -> float:
	var rx := _road_x(z)
	var ry := _road_y(z)
	var dist_road := absf(x - rx)
	# Keep roadbed & city downtown flat so zero terrain clips roads or enterable lobbies!
	var flat_w := 34.0 if (z >= 95.0 and z <= 258.0) else (8.8 if z < 95.0 else 28.0)
	if z >= 100.0 and z <= 220.0:
		flat_w = 88.0
	var n_val := surface_noise.get_noise_2d(x * 0.9, z * 0.9) if surface_noise != null else 0.0
	var n_big := surface_noise.get_noise_2d(x * 0.28, z * 0.28) if surface_noise != null else 0.0

	# Rising mountain walls behind the lookout (-Z) & flanking ridges
	var mtn_back := 0.0
	if z < -176.0:
		var mz := (-176.0 - z)
		mtn_back = pow(mz / 22.0, 1.85) * 24.0 + absf(n_big) * mz * 0.45
	var side_rise := 0.0
	if dist_road > flat_w and z < 235.0:
		var sd := dist_road - flat_w
		var city_damp := 0.22 if (z >= 95.0 and z <= 235.0) else 1.0
		side_rise = (pow(sd / 42.0, 1.55) * 22.0 + n_val * 2.8 + absf(n_big) * 6.5) * city_damp
	# Dip gently underwater beyond shoreline (+Z)
	if z > SHORE_Z:
		return -1.85 - clampf((z - SHORE_Z) / 28.0, 0.0, 1.0) * 6.5
	return ry + mtn_back + side_rise

func ground_normal_at(wx: float, wz: float) -> Vector3:
	var e := 1.1
	return Vector3(ground_height(wx - e, wz) - ground_height(wx + e, wz), 2.0 * e, ground_height(wx, wz - e) - ground_height(wx, wz + e)).normalized()

func _build_road_centerline() -> void:
	road.clear()
	cumulative.clear()
	road_length = 0.0
	var steps := 112
	for i in range(steps + 1):
		var z := lerpf(ROAD_MIN_Z, SHORE_Z, float(i) / float(steps))
		var p := Vector3(_road_x(z), _road_y(z), z)
		road.append(p)
		if i > 0:
			road_length += road[i - 1].distance_to(p)
		cumulative.append(road_length)

func _build_terrain_mesh() -> void:
	var nx := 72
	var nz := 112
	var min_x := -185.0
	var max_x := 185.0
	var min_z := -295.0
	var max_z := 295.0
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var verts: Array[Vector3] = []
	var uvs: Array[Vector2] = []
	verts.resize((nx + 1) * (nz + 1))
	uvs.resize((nx + 1) * (nz + 1))
	for iz in range(nz + 1):
		var wz := lerpf(min_z, max_z, float(iz) / float(nz))
		for ix in range(nx + 1):
			var wx := lerpf(min_x, max_x, float(ix) / float(nx))
			var idx := iz * (nx + 1) + ix
			verts[idx] = Vector3(wx, ground_height(wx, wz) - 0.06, wz)
			uvs[idx] = Vector2(wx * 0.06, wz * 0.06)
	for iz in range(nz):
		for ix in range(nx):
			var a := iz * (nx + 1) + ix
			var b := a + 1
			var c := a + (nx + 1)
			var d := c + 1
			var na := ground_normal_at(verts[a].x, verts[a].z)
			st.set_normal(na); st.set_uv(uvs[a]); st.add_vertex(verts[a])
			st.set_normal(na); st.set_uv(uvs[b]); st.add_vertex(verts[b])
			st.set_normal(na); st.set_uv(uvs[c]); st.add_vertex(verts[c])
			st.set_normal(na); st.set_uv(uvs[b]); st.add_vertex(verts[b])
			st.set_normal(na); st.set_uv(uvs[d]); st.add_vertex(verts[d])
			st.set_normal(na); st.set_uv(uvs[c]); st.add_vertex(verts[c])
	var mi := MeshInstance3D.new()
	mi.name = "LinearTerrainMesh"
	mi.mesh = st.commit()
	mi.material_override = terrain_mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)

func _build_highway_and_beach() -> void:
	# Main linear asphalt road from Mountain Peak (-184m) to City/Beach border (+214m)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var v_c := 0.0
	for i in range(road.size() - 1):
		var p0 := road[i]
		var p1 := road[i + 1]
		if p0.z >= BEACH_START_Z:
			break
		var dir := (p1 - p0).normalized()
		var r_v := Vector3(dir.z, 0.0, -dir.x).normalized() * ROAD_HALF_W
		var vn := v_c + p0.distance_to(p1) * 0.14
		st.set_normal(Vector3.UP); st.set_uv(Vector2(0, v_c)); st.add_vertex(p0 - r_v + Vector3.UP * 0.05)
		st.set_normal(Vector3.UP); st.set_uv(Vector2(1, v_c)); st.add_vertex(p0 + r_v + Vector3.UP * 0.05)
		st.set_normal(Vector3.UP); st.set_uv(Vector2(0, vn)); st.add_vertex(p1 - r_v + Vector3.UP * 0.05)
		st.set_normal(Vector3.UP); st.set_uv(Vector2(1, v_c)); st.add_vertex(p0 + r_v + Vector3.UP * 0.05)
		st.set_normal(Vector3.UP); st.set_uv(Vector2(1, vn)); st.add_vertex(p1 + r_v + Vector3.UP * 0.05)
		st.set_normal(Vector3.UP); st.set_uv(Vector2(0, vn)); st.add_vertex(p1 - r_v + Vector3.UP * 0.05)
		v_c = vn
	var road_mesh := st.commit()
	var st_t := SurfaceTool.new()
	st_t.create_from(road_mesh, 0)
	st_t.generate_tangents()
	var road_mi := MeshInstance3D.new()
	road_mi.name = "ConnectingHighway"
	road_mi.mesh = st_t.commit()
	road_mi.material_override = road_mat
	road_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(road_mi)

	# Concrete sidewalks along Downtown city avenue (z = 112..214)
	var sw_mat := StandardMaterial3D.new()
	sw_mat.albedo_color = Color(0.46, 0.47, 0.49)
	sw_mat.roughness = 0.88
	for side in [-1.0, 1.0]:
		var sw := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(5.0, 0.22, 104.0)
		bm.material = sw_mat
		sw.mesh = bm
		sw.position = Vector3(side * (ROAD_HALF_W + 2.5), 0.08, 163.0)
		sw.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(sw)

	# Solid Jolt road collider for raycast ground sync
	var sb := StaticBody3D.new()
	sb.collision_layer = 1
	sb.set_meta("surface", "asphalt")
	var cs := CollisionShape3D.new()
	var bx := BoxShape3D.new()
	bx.size = Vector3(ROAD_HALF_W * 2.0, 0.4, 400.0)
	cs.shape = bx
	sb.add_child(cs)
	sb.position = Vector3(0, -0.18, 14.0)
	add_child(sb)

	# Golden Sand Beach strip transitioning smoothly from city -> sea shoreline!
	var beach_mat := StandardMaterial3D.new()
	beach_mat.albedo_color = Color(0.82, 0.72, 0.50)
	beach_mat.roughness = 0.94
	var beach := MeshInstance3D.new()
	beach.name = "GoldenSandBeach"
	var bpm := BoxMesh.new()
	bpm.size = Vector3(320.0, 0.3, 56.0)
	bpm.material = beach_mat
	beach.mesh = bpm
	beach.position = Vector3(0, -1.15, 240.0)
	beach.rotation.x = 0.036
	beach.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(beach)

func _build_mountain_backdrop() -> void:
	# Dramatic towering snow-capped alpine peaks directly ahead (-Z) at the end of the road!
	var rock_mat := StandardMaterial3D.new()
	rock_mat.albedo_texture = preload("res://assets/rock_diff.jpg")
	rock_mat.albedo_color = Color(0.42, 0.45, 0.49)
	rock_mat.roughness = 0.92
	var snow_mat := StandardMaterial3D.new()
	snow_mat.albedo_color = Color(0.88, 0.91, 0.95)
	snow_mat.roughness = 0.85

	var peaks := [
		[Vector3(0.0, 42.0, -255.0), 68.0, 118.0],
		[Vector3(-72.0, 34.0, -238.0), 56.0, 96.0],
		[Vector3(76.0, 38.0, -242.0), 60.0, 102.0],
		[Vector3(-125.0, 26.0, -210.0), 48.0, 82.0],
		[Vector3(128.0, 28.0, -206.0), 52.0, 86.0],
	]
	for pk in peaks:
		var pos: Vector3 = pk[0]
		var rad: float = float(pk[1])
		var h: float = float(pk[2])
		var cone := CylinderMesh.new()
		cone.top_radius = 4.5
		cone.bottom_radius = rad
		cone.height = h
		cone.radial_segments = 9
		cone.material = rock_mat
		var m := MeshInstance3D.new()
		m.mesh = cone
		m.position = pos
		m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		add_child(m)

		var cap := CylinderMesh.new()
		cap.top_radius = 4.2
		cap.bottom_radius = rad * 0.42
		cap.height = h * 0.42
		cap.radial_segments = 9
		cap.material = snow_mat
		var cm := MeshInstance3D.new()
		cm.mesh = cap
		cm.position = pos + Vector3.UP * (h * 0.30)
		add_child(cm)

	# Scenic lookout stone barrier at Mountain End-of-Road (z = -182m)
	var bar := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(16.0, 1.05, 1.2)
	bm.material = rock_mat
	bar.mesh = bm
	bar.position = Vector3(_road_x(MOUNTAIN_END_Z), _road_y(MOUNTAIN_END_Z) + 0.5, MOUNTAIN_END_Z - 1.5)
	add_child(bar)

func _extract_mesh_entries(scene_path: String, center_xz: bool = false, single_mesh_only: bool = false) -> Array:
	var out: Array = []
	if not ResourceLoader.exists(scene_path):
		return out
	var packed := load(scene_path) as PackedScene
	if packed == null:
		return out
	var inst := packed.instantiate() as Node3D
	if inst == null:
		return out
	var min_y := 1e9
	var max_y := -1e9
	var sum_cx := 0.0
	var sum_cz := 0.0
	var cnt := 0
	var found := false
	var stack := [[inst, Transform3D.IDENTITY]]
	var raw_meshes: Array = []
	while stack.size() > 0:
		var it: Array = stack.pop_back()
		var nd: Node = it[0]
		var xf: Transform3D = it[1]
		var cur: Transform3D = xf * (nd as Node3D).transform if nd is Node3D else xf
		if nd is MeshInstance3D and (nd as MeshInstance3D).mesh != null:
			var mi := nd as MeshInstance3D
			var b: AABB = cur * mi.get_aabb()
			min_y = b.position.y if not found else minf(min_y, b.position.y)
			max_y = b.end.y if not found else maxf(max_y, b.end.y)
			sum_cx += b.get_center().x
			sum_cz += b.get_center().z
			cnt += 1
			found = true
			raw_meshes.append({"mesh": mi.mesh, "xf": cur, "aabb": b})
		for ch in nd.get_children():
			stack.append([ch, cur])
	if single_mesh_only and raw_meshes.size() > 1:
		# Pick ONLY the single largest sub-mesh and center its exact local origin!
		var best = raw_meshes[0]
		for rm in raw_meshes:
			if (rm["aabb"] as AABB).get_volume() > (best["aabb"] as AABB).get_volume():
				best = rm
		raw_meshes = [best]
		var bb: AABB = best["aabb"]
		min_y = bb.position.y
		max_y = bb.end.y
		sum_cx = bb.get_center().x
		sum_cz = bb.get_center().z
		cnt = 1
	var avg_cx := (sum_cx / float(cnt)) if (center_xz and cnt > 0) else 0.0
	var avg_cz := (sum_cz / float(cnt)) if (center_xz and cnt > 0) else 0.0
	var height := maxf(max_y - min_y, 0.01)
	for rm in raw_meshes:
		var adj: Transform3D = rm["xf"]
		adj.origin -= Vector3(avg_cx, min_y, avg_cz)
		out.append({"mesh": rm["mesh"], "xf": adj, "src_height": height})
	inst.free()
	return out

func _build_mm_from_scene(scene_path: String, placements: Array[Transform3D], target_h: float, cast_sh: bool, vis_end: float, center_xz: bool = false, single_mesh_only: bool = false) -> void:
	if placements.is_empty():
		return
	var entries := _extract_mesh_entries(scene_path, center_xz, single_mesh_only)
	if entries.is_empty():
		return
	var src_h := float(entries[0]["src_height"])
	var norm_s := target_h / maxf(src_h, 0.01)
	var norm_b := Basis.IDENTITY.scaled(Vector3.ONE * norm_s)
	for ent in entries:
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = ent["mesh"]
		mm.instance_count = placements.size()
		var local_xf: Transform3D = ent["xf"]
		var adj_local := Transform3D(norm_b * local_xf.basis, norm_b * local_xf.origin)
		for i in range(placements.size()):
			mm.set_instance_transform(i, placements[i] * adj_local)
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = mm
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if cast_sh else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mmi.visibility_range_end = vis_end
		add_child(mmi)

func _build_jungle_and_saplings() -> void:
	_tree_grid.clear()
	_saplings.clear()
	_falling_saplings.clear()

	# REAL HIGH-POLY PHOTOSCANNED CC0 fir_hero.glb (163,627 tris, centered XZ so ZERO trees hit the road!)
	var rng := RandomNumberGenerator.new()
	rng.seed = 2029
	var fir_xfs: Array[Transform3D] = []
	for _i in range(92):
		var z := rng.randf_range(-176.0, 102.0)
		var out_fade := 1.0 if z < 55.0 else lerpf(1.0, 0.20, (z - 55.0) / 47.0)
		if rng.randf() > out_fade:
			continue
		var side := -1.0 if rng.randf() < 0.5 else 1.0
		var x := _road_x(z) + side * rng.randf_range(12.2, 56.0)
		var gy := ground_height(x, z) - 0.55
		var thick := rng.randf_range(0.85, 1.38)
		var h_sc := rng.randf_range(0.75, 1.45)
		var b := Basis(Vector3.UP, rng.randf_range(0, TAU)).scaled(Vector3(thick, h_sc, thick))
		fir_xfs.append(Transform3D(b, Vector3(x, gy, z)))
		_register_tree(x, z, 0.48 * thick)
	_build_mm_from_scene("res://assets/fir_hero.glb", fir_xfs, 15.5, true, 210.0, true, false)

	# REAL HIGH-POLY PHOTOSCANNED CC0 mossy boulders (single centered boulder per placement, planted -0.65m deep!)
	var rock_xfs: Array[Transform3D] = []
	for _r in range(18):
		var rz := rng.randf_range(-168.0, 62.0)
		var rside := -1.0 if rng.randf() < 0.5 else 1.0
		var rx := _road_x(rz) + rside * rng.randf_range(10.8, 26.0)
		var rgy := ground_height(rx, rz) - 0.65
		var rsc := rng.randf_range(0.75, 1.35)
		rock_xfs.append(Transform3D(Basis(Vector3.UP, rng.randf_range(0, TAU)).scaled(Vector3.ONE * rsc), Vector3(rx, rgy, rz)))
	_build_mm_from_scene("res://assets/rock_moss_set_01/rock_moss_set_01_1k.gltf", rock_xfs, 2.2, true, 165.0, true, true)

	# 16 DESTRUCTIBLE real photoscanned young fir saplings strictly along the OUTER road shoulders!
	var sap_entries := _extract_mesh_entries("res://assets/fir_hero.glb", true, false)
	if not sap_entries.is_empty():
		var src_h := float(sap_entries[0]["src_height"])
		for s_i in range(16):
			var z := rng.randf_range(-155.0, 50.0)
			var side := -1.0 if s_i % 2 == 0 else 1.0
			var x := _road_x(z) + side * rng.randf_range(9.4, 12.6)
			var gy := ground_height(x, z) - 0.35
			var target_sap_h := rng.randf_range(4.4, 6.2)
			var sc := target_sap_h / maxf(src_h, 0.01)
			var pivot := Node3D.new()
			pivot.position = Vector3(x, gy, z)
			pivot.scale = Vector3(sc * 0.78, sc, sc * 0.78)
			for ent in sap_entries:
				var mi := MeshInstance3D.new()
				mi.mesh = ent["mesh"]
				mi.transform = ent["xf"]
				mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
				mi.visibility_range_end = 150.0
				pivot.add_child(mi)
			add_child(pivot)
			_saplings.append({"node": pivot, "x": x, "z": z, "r": 0.28, "fallen": false, "fall_t": 0.0, "fall_axis": Vector3.RIGHT})

	# Real photoscanned Mountain End-of-Road Concrete Barriers (60,928 tris!)
	var bar_xfs: Array[Transform3D] = []
	for bi in range(-2, 3):
		var bx := _road_x(MOUNTAIN_END_Z) + float(bi) * 2.6
		var by := _road_y(MOUNTAIN_END_Z)
		bar_xfs.append(Transform3D(Basis.IDENTITY, Vector3(bx, by, MOUNTAIN_END_Z - 1.2)))
	_build_mm_from_scene("res://assets/concrete_road_barrier/concrete_road_barrier_1k.gltf", bar_xfs, 1.15, true, 220.0, true, false)

func _build_varied_grass() -> void:
	# REAL HIGH-POLY PHOTOSCANNED CC0 grass_medium_01 + fern_02 (centered XZ, strictly off asphalt!)
	var rng := RandomNumberGenerator.new()
	rng.seed = 3030
	var grass_xfs: Array[Transform3D] = []
	for _k in range(130):
		var z := rng.randf_range(-168.0, 96.0)
		var side := -1.0 if rng.randf() < 0.5 else 1.0
		var x := _road_x(z) + side * rng.randf_range(8.2, 22.0)
		var gy := ground_height(x, z) - 0.14
		var w_sc := rng.randf_range(0.85, 1.65)
		var h_sc := rng.randf_range(0.75, 1.85)
		grass_xfs.append(Transform3D(Basis(Vector3.UP, rng.randf_range(0, TAU)).scaled(Vector3(w_sc, h_sc, w_sc)), Vector3(x, gy, z)))
	_build_mm_from_scene("res://assets/grass_medium_01/grass_medium_01_1k.gltf", grass_xfs, 0.72, false, 95.0, true, true)

	var fern_xfs: Array[Transform3D] = []
	for _f in range(85):
		var fz := rng.randf_range(-168.0, 88.0)
		var fside := -1.0 if rng.randf() < 0.5 else 1.0
		var fx := _road_x(fz) + fside * rng.randf_range(8.8, 26.0)
		var fgy := ground_height(fx, fz) - 0.16
		var fsc := rng.randf_range(0.85, 1.75)
		fern_xfs.append(Transform3D(Basis(Vector3.UP, rng.randf_range(0, TAU)).scaled(Vector3.ONE * fsc), Vector3(fx, fgy, fz)))
	_build_mm_from_scene("res://assets/fern_02/fern_02_1k.gltf", fern_xfs, 1.05, false, 110.0, true, true)

func _build_potholes_and_puddles() -> void:
	pothole_positions.clear()
	pothole_water_meshes.clear()
	puddle_positions.clear()
	var rim_mat := StandardMaterial3D.new()
	rim_mat.albedo_color = Color(0.16, 0.12, 0.08)
	rim_mat.roughness = 0.96
	var rng := RandomNumberGenerator.new()
	rng.seed = 5050
	for _i in range(18):
		var z := rng.randf_range(-140.0, 56.0)
		var x := _road_x(z) + rng.randf_range(-4.8, 4.8)
		var y := _road_y(z) + 0.045
		var rad := rng.randf_range(1.15, 2.45)
		pothole_positions.append(Vector3(x, z, rad))
		puddle_positions.append(Vector4(x, z, rad, rad * 1.15))

		# Dark muddy pothole rim
		var rim := MeshInstance3D.new()
		var rm := CylinderMesh.new()
		rm.top_radius = rad * 1.05; rm.bottom_radius = rad * 0.85; rm.height = 0.04; rm.radial_segments = 12
		rm.material = rim_mat
		rim.mesh = rm
		rim.position = Vector3(x, y - 0.015, z)
		add_child(rim)

		# Dynamic rain-water fill plane using the shared ring-buffer ripple shader!
		var wm := MeshInstance3D.new()
		var pm := PlaneMesh.new()
		pm.size = Vector2(rad * 2.1, rad * 2.3)
		pm.material = water_mat
		wm.mesh = pm
		wm.position = Vector3(x, y + 0.02, z)
		wm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(wm)
		pothole_water_meshes.append(wm)

func _place_real_building(glb_path: String, base_pos: Vector3, target_h: float, yaw: float, tint: Color = Color(1, 1, 1), register_solid: bool = true) -> void:
	var entries := _extract_mesh_entries(glb_path, true, false)
	if entries.is_empty():
		return
	var src_h := float(entries[0]["src_height"])
	var sc := target_h / maxf(src_h, 0.01)
	var root := Node3D.new()
	root.position = base_pos
	root.rotation.y = yaw
	root.scale = Vector3.ONE * sc
	var b_aabb := AABB()
	var first_b := true
	for ent in entries:
		var mi := MeshInstance3D.new()
		mi.mesh = ent["mesh"]
		mi.transform = ent["xf"]
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		mi.visibility_range_end = 420.0
		# Paint/upgrade PBR materials so glass reflects the sky & concrete looks grounded!
		if mi.mesh != null:
			for s in range(mi.mesh.get_surface_count()):
				var mat: Material = mi.get_active_material(s)
				if mat is StandardMaterial3D:
					var dup := (mat as StandardMaterial3D).duplicate() as StandardMaterial3D
					var mname := dup.resource_name.to_lower()
					if dup.albedo_texture == null:
						# Unpainted material -> give rich architectural glass / concrete PBR!
						if mname.contains("green") or mname.contains("glass") or mname.contains("coloor"):
							dup.albedo_color = Color(0.14, 0.24, 0.34).lerp(tint, 0.25)
							dup.metallic = 0.85
							dup.roughness = 0.14
						elif mname.contains("black"):
							dup.albedo_color = Color(0.08, 0.09, 0.11)
							dup.metallic = 0.65
							dup.roughness = 0.32
						else:
							dup.albedo_color = dup.albedo_color.lerp(tint, 0.35)
							dup.roughness = clampf(dup.roughness, 0.35, 0.88)
					else:
						dup.albedo_color = dup.albedo_color * tint
						dup.metallic = minf(dup.metallic, 0.22)
						dup.roughness = clampf(dup.roughness, 0.82, 0.96)
					mi.set_surface_override_material(s, dup)
		var lb: AABB = mi.transform * mi.get_aabb()
		b_aabb = lb if first_b else b_aabb.merge(lb)
		first_b = false
		root.add_child(mi)
	add_child(root)
	if register_solid and not first_b:
		var wx := b_aabb.size.x * sc
		var wz := b_aabb.size.z * sc
		var half_x := absf(cos(yaw)) * wx * 0.5 + absf(sin(yaw)) * wz * 0.5
		var half_z := absf(sin(yaw)) * wx * 0.5 + absf(cos(yaw)) * wz * 0.5
		solid_boxes.append(AABB(base_pos - Vector3(half_x * 0.85, 0.0, half_z * 0.85), Vector3(half_x * 1.7, target_h, half_z * 1.7)))

func _build_city_and_enterable_lobbies() -> void:
	solid_boxes.clear()
	facade_mats.clear()
	lamp_lights.clear()
	lobby_lights.clear()

	# OUTSKIRTS (z = 70..108): Real high-poly textured residential houses & shophouses (ZERO cubes!)
	_place_real_building("res://assets/buildings/residential-building.glb", Vector3(-19.5, 0.0, 76.0), 11.5, PI * 0.5, Color(0.95, 0.92, 0.88))
	_place_real_building("res://assets/buildings/asian-shophouse-row.glb", Vector3(19.5, 0.0, 78.0), 11.0, -PI * 0.5, Color(0.94, 0.90, 0.86))
	_place_real_building("res://assets/buildings/courthouse-building.glb", Vector3(-21.0, 0.0, 98.0), 14.5, PI * 0.5, Color(0.96, 0.94, 0.90))
	_place_real_building("res://assets/buildings/italian-renaissance-palazzo.glb", Vector3(21.0, 0.0, 98.0), 15.5, -PI * 0.5, Color(0.95, 0.90, 0.84))

	# DOWNTOWN (z = 118..210): REAL GTA 5-GRADE high-poly commercial blocks + 229,289-tri Skyscrapers!
	# Front row flanking main boulevard (leaving 3 wide-open sidewalk courtyards/enterable lobby arches!)
	_place_real_building("res://assets/buildings/city-block-corner-building.glb", Vector3(22.0, 0.0, 128.0), 22.0, -PI * 0.5, Color(0.92, 0.94, 0.98))
	_place_real_building("res://assets/buildings/victorian-commercial-building.glb", Vector3(-22.5, 0.0, 166.0), 24.0, PI * 0.5, Color(0.94, 0.92, 0.88))
	_place_real_building("res://assets/buildings/city-block-corner-building.glb", Vector3(22.0, 0.0, 196.0), 23.0, -PI * 0.5, Color(0.90, 0.94, 1.0))

	# 3 Enterable Hollow Ground-Floor Lobbies (keep open marble doorway + real skyscraper shaft above!)
	var enterable_specs := [
		{"pos": Vector3(-21.0, 0.0, 138.0), "side": -1.0, "h": 58.0, "col": Color(0.28, 0.31, 0.36)},
		{"pos": Vector3(21.0, 0.0, 166.0), "side": 1.0, "h": 72.0, "col": Color(0.32, 0.33, 0.38)},
		{"pos": Vector3(-21.0, 0.0, 194.0), "side": -1.0, "h": 64.0, "col": Color(0.24, 0.28, 0.34)},
	]
	for spec in enterable_specs:
		_build_enterable_skyscraper(spec["pos"], float(spec["side"]), float(spec["h"]), spec["col"], 0.42)

	# MASSIVE 229,289-TRI REAL HIGH-POLY SKYSCRAPERS framing the Downtown skyline!
	_place_real_building("res://assets/buildings/noo0098778_skyscraper.glb_skyscraper.glb", Vector3(-52.0, 0.0, 144.0), 82.0, 0.0, Color(0.76, 0.86, 0.98))
	_place_real_building("res://assets/buildings/noo0098778_skyscraper.glb_skyscraper.glb", Vector3(52.0, 0.0, 148.0), 96.0, PI * 0.5, Color(0.84, 0.88, 0.94))
	_place_real_building("res://assets/buildings/noo0098778_skyscraper.glb_skyscraper.glb", Vector3(-54.0, 0.0, 184.0), 74.0, PI, Color(0.78, 0.84, 0.92))
	_place_real_building("res://assets/buildings/noo0098778_skyscraper.glb_skyscraper.glb", Vector3(54.0, 0.0, 188.0), 88.0, -PI * 0.5, Color(0.80, 0.88, 0.96))

	# Unified city streetlights along the avenue (spaced cleanly clear of all 3 lobby doorways!)
	var pole_m := CylinderMesh.new(); pole_m.top_radius = 0.06; pole_m.bottom_radius = 0.09; pole_m.height = 5.4
	var pole_mat := StandardMaterial3D.new(); pole_mat.albedo_color = Color(0.18, 0.20, 0.24); pole_mat.metallic = 0.8; pole_mat.roughness = 0.35
	pole_m.material = pole_mat
	lamp_bulb_mat = StandardMaterial3D.new(); lamp_bulb_mat.albedo_color = Color(1.0, 0.88, 0.65); lamp_bulb_mat.emission_enabled = true; lamp_bulb_mat.emission = Color(1.0, 0.84, 0.50); lamp_bulb_mat.emission_energy_multiplier = 0.0
	var bulb_m := BoxMesh.new(); bulb_m.size = Vector3(0.45, 0.14, 0.24); bulb_m.material = lamp_bulb_mat
	var cone_sh := Shader.new()
	cone_sh.code = """shader_type spatial;
render_mode blend_add, depth_draw_never, cull_disabled, unshaded;
uniform float strength = 0.0;
void fragment() {
	float vf = smoothstep(0.0, 0.65, 1.0 - UV.y) * smoothstep(1.0, 0.68, UV.y);
	float ef = pow(abs(dot(normalize(NORMAL), normalize(VIEW))), 2.4);
	ALBEDO = vec3(1.0, 0.84, 0.52);
	ALPHA = vf * ef * strength;
}"""
	lamp_cone_mat = ShaderMaterial.new(); lamp_cone_mat.shader = cone_sh; lamp_cone_mat.set_shader_parameter("strength", 0.0)
	var cone_m := CylinderMesh.new(); cone_m.top_radius = 0.18; cone_m.bottom_radius = 2.8; cone_m.height = 5.1; cone_m.radial_segments = 14; cone_m.cap_top = false; cone_m.cap_bottom = false; cone_m.material = lamp_cone_mat
	for lz in [120, 152, 180, 210]:
		for side in [-1.0, 1.0]:
			var lp := Vector3(side * 9.0, 0.0, float(lz))
			var pm := MeshInstance3D.new(); pm.mesh = pole_m; pm.position = lp + Vector3.UP * 2.7; add_child(pm)
			var bm := MeshInstance3D.new(); bm.mesh = bulb_m; bm.position = lp + Vector3.UP * 5.45; add_child(bm)
			var cm := MeshInstance3D.new(); cm.mesh = cone_m; cm.position = lp + Vector3.UP * 2.6; add_child(cm)
			if lamp_lights.size() < 6 and (lz == 120 or lz == 152 or lz == 210):
				var ol := OmniLight3D.new(); ol.position = lp + Vector3.UP * 5.1; ol.omni_range = 20.0; ol.light_color = Color(1.0, 0.84, 0.54); ol.light_energy = 0.0; add_child(ol); lamp_lights.append(ol)

func _build_enterable_skyscraper(base_pos: Vector3, side_sign: float, total_h: float, col: Color, seed_val: float) -> void:
	# Ground-floor HOLLOW lobby (open doorway facing the road x=0!) + parallax tower shaft above y=5.5m!
	var sx := 16.0
	var sz := 16.0
	var lobby_h := 5.6
	var wall_t := 0.85
	var door_w := 5.4 # wide open walk/entry portal!

	# Upper skyscraper tower starting cleanly ABOVE the hollow lobby ceiling
	_add_parallax_box(base_pos + Vector3.UP * (lobby_h + (total_h - lobby_h) * 0.5), Vector3(sx, total_h - lobby_h, sz), col, Color(0.10, 0.20, 0.30), seed_val, 0.62)

	var lobby_wall_mat := StandardMaterial3D.new()
	lobby_wall_mat.albedo_color = Color(0.24, 0.26, 0.30); lobby_wall_mat.roughness = 0.42; lobby_wall_mat.metallic = 0.35
	var floor_mat := StandardMaterial3D.new()
	floor_mat.albedo_color = Color(0.56, 0.54, 0.50); floor_mat.roughness = 0.22; floor_mat.metallic = 0.15

	# Marble lobby floor
	var fl := MeshInstance3D.new(); var fm := BoxMesh.new(); fm.size = Vector3(sx, 0.2, sz); fm.material = floor_mat; fl.mesh = fm; fl.position = base_pos + Vector3.UP * 0.14; add_child(fl)
	# Warm interior lobby light (contained inside lobby walls so it doesn't blow out neighboring facades!)
	var il := OmniLight3D.new(); il.position = base_pos + Vector3.UP * 4.4; il.omni_range = 11.0; il.light_color = Color(1.0, 0.86, 0.64); il.light_energy = 2.0; add_child(il); lobby_lights.append(il)
	# Reception desk inside
	var desk := MeshInstance3D.new(); var dm := BoxMesh.new(); dm.size = Vector3(1.6, 1.05, 4.2); dm.material = lobby_wall_mat; desk.mesh = dm; desk.position = base_pos + Vector3(side_sign * 3.8, 0.65, 0.0); add_child(desk)

	# Back wall (opposite road)
	var back_x := base_pos.x + side_sign * (sx * 0.5 - wall_t * 0.5)
	_add_solid_wall(Vector3(back_x, lobby_h * 0.5, base_pos.z), Vector3(wall_t, lobby_h, sz), lobby_wall_mat)
	# North & South side walls
	_add_solid_wall(Vector3(base_pos.x, lobby_h * 0.5, base_pos.z - (sz * 0.5 - wall_t * 0.5)), Vector3(sx, lobby_h, wall_t), lobby_wall_mat)
	_add_solid_wall(Vector3(base_pos.x, lobby_h * 0.5, base_pos.z + (sz * 0.5 - wall_t * 0.5)), Vector3(sx, lobby_h, wall_t), lobby_wall_mat)
	# Front wall SPLIT into Left & Right piers leaving a wide 5.4m OPEN DOORWAY to enter!
	var front_x := base_pos.x - side_sign * (sx * 0.5 - wall_t * 0.5)
	var pier_len := (sz - door_w) * 0.5
	_add_solid_wall(Vector3(front_x, lobby_h * 0.5, base_pos.z - (door_w * 0.5 + pier_len * 0.5)), Vector3(wall_t, lobby_h, pier_len), lobby_wall_mat)
	_add_solid_wall(Vector3(front_x, lobby_h * 0.5, base_pos.z + (door_w * 0.5 + pier_len * 0.5)), Vector3(wall_t, lobby_h, pier_len), lobby_wall_mat)

func _add_solid_wall(center: Vector3, sz: Vector3, mat: Material) -> void:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new(); bm.size = sz; bm.material = mat
	mi.mesh = bm; mi.position = center; mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	add_child(mi)
	solid_boxes.append(AABB(center - sz * 0.5, sz))

func _add_parallax_box(center: Vector3, sz: Vector3, conc_col: Color, glass_col: Color, seed_val: float, density: float) -> MeshInstance3D:
	var mat := ShaderMaterial.new()
	mat.shader = FacadeShader
	mat.set_shader_parameter("concrete_color", conc_col)
	mat.set_shader_parameter("glass_tint", glass_col)
	mat.set_shader_parameter("lit_density", density)
	mat.set_shader_parameter("building_seed", seed_val * 29.0)
	mat.set_shader_parameter("daylight", 0.8)
	mat.set_shader_parameter("wetness", 0.3)
	facade_mats.append(mat)
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new(); bm.size = sz
	mi.mesh = bm; mi.material_override = mat; mi.position = center
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	add_child(mi)
	return mi

func _build_sea_and_shore() -> void:
	var sea := MeshInstance3D.new()
	sea.name = "CoastalSeaOcean"
	var pm := PlaneMesh.new()
	pm.size = Vector2(520.0, 220.0)
	pm.subdivide_width = 48
	pm.subdivide_depth = 32
	pm.material = sea_mat
	sea.mesh = pm
	sea.position = Vector3(0.0, -1.65, SHORE_Z + 105.0)
	sea.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(sea)

	# Real photoscanned CC0 Coastal Rocks flanking the Beach shoreline cleanly (679k tris, centered XZ!)
	var cr_xfs: Array[Transform3D] = [
		Transform3D(Basis(Vector3.UP, 0.4).scaled(Vector3(1.1, 0.9, 1.1)), Vector3(-42.0, -2.0, SHORE_Z - 2.0)),
		Transform3D(Basis(Vector3.UP, 2.1).scaled(Vector3(1.2, 1.0, 1.1)), Vector3(42.0, -2.0, SHORE_Z - 2.0)),
	]
	_build_mm_from_scene("res://assets/coast_rocks_01/coast_rocks_01_1k.gltf", cr_xfs, 3.6, true, 240.0, true, true)

	# Real photoscanned CC0 Fire Hydrants along Downtown sidewalks (86k tris!)
	var hy_xfs: Array[Transform3D] = []
	for hz in [126.0, 152.0, 180.0, 204.0]:
		hy_xfs.append(Transform3D(Basis(Vector3.UP, 0.0), Vector3(-7.6, 0.14, hz)))
		hy_xfs.append(Transform3D(Basis(Vector3.UP, PI), Vector3(7.6, 0.14, hz + 8.0)))
	_build_mm_from_scene("res://assets/fire_hydrant/fire_hydrant_1k.gltf", hy_xfs, 0.88, true, 160.0, true, true)

func _add_mm(mesh: Mesh, xfs: Array[Transform3D], cols: Array[Color], shadow: bool, vis_end: float) -> void:
	if xfs.is_empty(): return
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	if not cols.is_empty():
		mm.use_colors = true
	mm.mesh = mesh
	mm.instance_count = xfs.size()
	for i in range(xfs.size()):
		mm.set_instance_transform(i, xfs[i])
		if not cols.is_empty():
			mm.set_instance_color(i, cols[i])
	var inst := MultiMeshInstance3D.new()
	inst.multimesh = mm
	inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadow else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	inst.visibility_range_end = vis_end
	add_child(inst)

func _make_frond_texture() -> ImageTexture:
	const S := 64
	var img := Image.create(S, S, false, Image.FORMAT_RGBA8)
	for y in range(S):
		var v := float(y) / float(S - 1)
		for x in range(S):
			var u := absf((float(x) / float(S - 1)) * 2.0 - 1.0)
			var w := (1.0 - v * 0.65) * (0.72 + 0.28 * sin(v * 22.0))
			var a := 1.0 if u <= w else 0.0
			img.set_pixel(x, y, Color(0.24 + 0.14 * (1.0 - v), 0.48 + 0.12 * (1.0 - u), 0.20, a))
	return ImageTexture.create_from_image(img)

func _register_tree(tx: float, tz: float, tr: float) -> void:
	var cell := Vector2i(floori(tx / 12.0), floori(tz / 12.0))
	if not _tree_grid.has(cell): _tree_grid[cell] = []
	_tree_grid[cell].append(Vector3(tx, tz, tr))

func check_tree_collision(wx: float, wz: float, car_radius: float = 1.15) -> Dictionary:
	# First check destructible thin saplings — they SNAP & FALL OVER on impact at speed!
	for sap in _saplings:
		if bool(sap["fallen"]):
			continue
		var dx := wx - float(sap["x"])
		var dz := wz - float(sap["z"])
		var min_d := car_radius + float(sap["r"])
		if dx * dx + dz * dz < min_d * min_d:
			var n := Vector3(dx, 0.0, dz).normalized()
			if n.length_squared() < 0.01: n = Vector3.FORWARD
			sap["fallen"] = true
			sap["fall_t"] = 0.0
			sap["fall_axis"] = Vector3(n.z, 0.0, -n.x).normalized()
			_falling_saplings.append(sap)
			return {"hit": false, "sapling_felled": true, "pos": Vector3(float(sap["x"]), ground_height(wx, wz), float(sap["z"]))}

	# Solid mature tree trunks
	var cx := floori(wx / 12.0); var cz := floori(wz / 12.0)
	for dx in range(-1, 2):
		for dz in range(-1, 2):
			var key := Vector2i(cx + dx, cz + dz)
			if not _tree_grid.has(key): continue
			for tc_v in _tree_grid[key]:
				var tc: Vector3 = tc_v
				var vx := wx - tc.x; var vz := wz - tc.y
				var min_d := car_radius + tc.z
				var d2 := vx * vx + vz * vz
				if d2 < min_d * min_d:
					var d := maxf(sqrt(d2), 0.001)
					return {"hit": true, "pos": Vector3(tc.x, 0.0, tc.y), "normal": Vector3(vx / d, 0.0, vz / d), "penetration": min_d - d}
	return {"hit": false}

func check_building_collision(wx: float, wz: float, radius: float = 1.15) -> Dictionary:
	for b in solid_boxes:
		var min_x := b.position.x - radius
		var max_x := b.position.x + b.size.x + radius
		var min_z := b.position.z - radius
		var max_z := b.position.z + b.size.z + radius
		if wx >= min_x and wx <= max_x and wz >= min_z and wz <= max_z:
			var pl := wx - min_x; var pr := max_x - wx; var pt := wz - min_z; var pb := max_z - wz
			var mp := minf(minf(pl, pr), minf(pt, pb))
			var n := Vector3.LEFT
			if mp == pr: n = Vector3.RIGHT
			elif mp == pt: n = Vector3.FORWARD
			elif mp == pb: n = Vector3.BACK
			return {"hit": true, "normal": n, "penetration": mp + 0.04}
	return {"hit": false}

func clamp_to_world_bounds(pos: Vector3, _margin: float = 28.0) -> Vector3:
	# Hard end-of-road boundaries: Mountain Peak cliff (-182m), Sea water shoreline (+262m), flanking jungle ridges (±145m)!
	return Vector3(clampf(pos.x, -WORLD_HALF_X, WORLD_HALF_X), pos.y, clampf(pos.z, MOUNTAIN_END_Z, ROAD_MAX_Z))

func sample_road(distance: float) -> Dictionary:
	var z := clampf(distance, MOUNTAIN_END_Z, ROAD_MAX_Z)
	var x0 := _road_x(z)
	var x1 := _road_x(z - 1.5)
	var d := Vector3(x1 - x0, _road_y(z - 1.5) - _road_y(z), -1.5).normalized()
	return {"pos": Vector3(x0, _road_y(z), z), "dir": d, "right": Vector3(d.z, 0, -d.x).normalized()}

func find_closest_road(world_pos: Vector3) -> Dictionary:
	var z := clampf(world_pos.z, MOUNTAIN_END_Z, ROAD_MAX_Z)
	var rx := _road_x(z)
	var ry := _road_y(z)
	var x1 := _road_x(z - 1.5)
	var d := Vector3(x1 - rx, _road_y(z - 1.5) - ry, -1.5).normalized()
	var r := Vector3(d.z, 0, -d.x).normalized()
	return {"pos": Vector3(rx, ry, z), "dir": d, "right": r, "lateral": (world_pos.x - rx) * r.x, "dist": z, "index": 0}

func sample_road_bump(wx: float, wz: float) -> float:
	var b := surface_noise.get_noise_2d(wx * 1.4, wz * 1.4) * 0.025 if surface_noise != null else 0.0
	for ph in pothole_positions:
		var dist := Vector2(wx - ph.x, wz - ph.y).length()
		if dist < ph.z:
			b -= (1.0 - dist / ph.z) * 0.14
	return b

func get_surface_info(world_pos: Vector3, highway_lat: float) -> Dictionary:
	if world_pos.z >= SHORE_Z - 1.5:
		var wst := SurfaceType.get_preset("water")
		return {"name": wst.display_name, "id": wst.id, "grip": wst.grip_coeff, "bump": wst.bump_mult, "foot_drag": wst.foot_drag, "footprints": false, "tire_tracks": false}
	if world_pos.z >= BEACH_START_Z:
		var sst := SurfaceType.get_preset("sand")
		return {"name": sst.display_name, "id": sst.id, "grip": sst.grip_coeff, "bump": sst.bump_mult, "foot_drag": sst.foot_drag, "footprints": true, "tire_tracks": true}
	if absf(highway_lat) <= ROAD_HALF_W:
		var ast := SurfaceType.get_preset("asphalt")
		return {"name": ast.display_name, "id": ast.id, "grip": ast.grip_coeff, "bump": ast.bump_mult, "foot_drag": ast.foot_drag, "footprints": false, "tire_tracks": false}
	if world_pos.z >= 100.0 and world_pos.z < BEACH_START_Z:
		var cst := SurfaceType.get_preset("concrete")
		return {"name": cst.display_name, "id": cst.id, "grip": cst.grip_coeff, "bump": cst.bump_mult, "foot_drag": cst.foot_drag, "footprints": false, "tire_tracks": false}
	var dst := SurfaceType.get_preset("dirt")
	return {"name": "Jungle Floor", "id": "dirt", "grip": 0.72, "bump": 2.8, "foot_drag": dst.foot_drag, "footprints": true, "tire_tracks": true}

func get_current_zone(world_pos: Vector3, _lat: float) -> String:
	if world_pos.z <= -135.0: return "Mountain Peak"
	if world_pos.z < 60.0: return "Jungle Highway"
	if world_pos.z < 115.0: return "Town Outskirts"
	if world_pos.z < BEACH_START_Z: return "Downtown City"
	if world_pos.z < SHORE_Z - 1.5: return "Golden Beach"
	return "Coastal Sea"

func get_water_depth_at(world_pos: Vector3) -> float:
	if world_pos.z >= SHORE_Z - 1.5:
		return clampf((world_pos.z - (SHORE_Z - 1.5)) * 0.14, 0.05, 1.5)
	return 0.0

func is_point_in_puddle(wx: float, wz: float) -> bool:
	for ph in pothole_positions:
		if Vector2(wx - ph.x, wz - ph.y).length() <= ph.z:
			return true
	return false

func _is_near_offroad(_x: float, _z: float, _r: float) -> bool:
	return false

func _is_near_trailhead(_p: Vector3, _r: float) -> bool:
	return false

func _init_ripple_buffer() -> void:
	_ripple_buf.clear()
	for _i in range(16): _ripple_buf.append(Vector4(0, 0, -999.0, 0))
	if water_mat != null:
		water_mat.set_shader_parameter("ripple_buf", _ripple_buf)
		water_mat.set_shader_parameter("ripple_time", 0.0)

func add_ripple(world_pos: Vector3, amplitude: float = 0.85) -> void:
	if _ripple_buf.is_empty(): _init_ripple_buffer()
	_ripple_buf[_ripple_idx] = Vector4(world_pos.x, world_pos.z, _ripple_time, clampf(amplitude, 0.05, 1.6))
	_ripple_idx = (_ripple_idx + 1) % 16
	if water_mat != null: water_mat.set_shader_parameter("ripple_buf", _ripple_buf)

func tick_ripples(dt: float) -> void:
	_ripple_time += dt
	if water_mat != null: water_mat.set_shader_parameter("ripple_time", _ripple_time)
	# Animate felled thin saplings tipping cleanly onto the jungle floor!
	for i in range(_falling_saplings.size() - 1, -1, -1):
		var sap: Dictionary = _falling_saplings[i]
		sap["fall_t"] = minf(1.0, float(sap["fall_t"]) + dt * 1.45)
		var ang := ease(float(sap["fall_t"]), 2.2) * (PI * 0.48)
		var nd: Node3D = sap["node"]
		if is_instance_valid(nd):
			nd.basis = Basis(sap["fall_axis"] as Vector3, ang) * Basis.IDENTITY.scaled(nd.scale)
		if float(sap["fall_t"]) >= 1.0:
			_falling_saplings.remove_at(i)

func update_world_lighting(daylight: float, wetness: float, puddle_lv: float, night_lights: float) -> void:
	for mat in facade_mats:
		mat.set_shader_parameter("daylight", daylight)
		mat.set_shader_parameter("wetness", wetness)
	if sea_mat != null:
		sea_mat.set_shader_parameter("daylight", daylight)
		sea_mat.set_shader_parameter("wetness", wetness)
	if water_mat != null:
		water_mat.set_shader_parameter("wetness", puddle_lv)
		water_mat.set_shader_parameter("daylight", daylight)
	if neon_mat != null:
		neon_mat.emission_energy_multiplier = night_lights * 2.5
	if lamp_bulb_mat != null:
		lamp_bulb_mat.emission_energy_multiplier = night_lights * 2.8
	if lamp_cone_mat != null:
		lamp_cone_mat.set_shader_parameter("strength", night_lights * 0.14)
	for ol in lamp_lights: ol.light_energy = night_lights * 1.4
	for ll in lobby_lights: ll.light_energy = lerpf(1.8, 2.6, night_lights)
	for wm in pothole_water_meshes:
		wm.visible = puddle_lv > 0.05
