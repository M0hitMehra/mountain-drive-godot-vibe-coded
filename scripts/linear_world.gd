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

const ROAD_MIN_Z := -186.0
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
var solid_props: Array[Dictionary] = [] # {x, z, r}
var solid_prop_count := 0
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
var terrain_node: Node3D = null
var tree_placements: Array[Transform3D] = []
var tree_mesh_aabb: AABB = AABB()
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

	solid_boxes.clear()
	solid_props.clear()
	solid_prop_count = 0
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
	var steps := 224
	for i in range(steps + 1):
		var z := lerpf(ROAD_MIN_Z, SHORE_Z, float(i) / float(steps))
		var p := Vector3(_road_x(z), _road_y(z), z)
		road.append(p)
		if i > 0:
			road_length += road[i - 1].distance_to(p)
		cumulative.append(road_length)

func _build_terrain_mesh() -> void:
	# Mount real Terrain3D v1.1.0 node (Full / Game Jolt Physics collision + GPU clipmap LOD!)
	if ClassDB.class_exists("Terrain3D"):
		var t3d: Node3D = ClassDB.instantiate("Terrain3D") as Node3D
		t3d.name = "LinearTerrain3D"
		t3d.set("region_size", 256)
		t3d.set("vertex_spacing", 2.5)
		t3d.set("collision_mode", 3) # Full / Game (Jolt Physics active across whole region!)
		t3d.set("collision_layer", 1)
		t3d.set("collision_mask", 1)
		t3d.set("show_checkered", false)
		t3d.set("free_editor_textures", false)
		add_child(t3d)
		terrain_node = t3d

		# 256x256 RF heightmap spanning [-320..+320] in X & Z (2.5m vertex spacing)
		var h_img := Image.create(256, 256, false, Image.FORMAT_RF)
		for iz in range(256):
			var wz := -320.0 + float(iz) * 2.5
			var rx := _road_x(wz)
			for ix in range(256):
				var wx := -320.0 + float(ix) * 2.5
				var hy := ground_height(wx, wz)
				# Wide recess beneath paved asphalt & golden sand beach so ZERO jagged terrain teeth poke through curves!
				if wz >= ROAD_MIN_Z - 4.0 and wz <= BEACH_START_Z and absf(wx - rx) <= ROAD_HALF_W + 3.2:
					hy = _road_y(wz) - 0.35
				elif wz > BEACH_START_Z - 1.5 and wz <= SHORE_Z + 6.0:
					hy = ground_height(wx, wz) - 0.45
				elif wz > SHORE_Z + 6.0:
					# Dip deeply below CoastalSeaOcean so NO Terrain3D skirt appears on the ocean horizon!
					hy = -14.0
				h_img.set_pixel(ix, iz, Color(hy, 0.0, 0.0, 1.0))
		var td = t3d.get("data")
		if td != null:
			td.call("import_images", [h_img, null, null], Vector3(-320.0, 0.0, -320.0), 0.0, 1.0)
			td.call("update_maps", 0, true, false)

		# Real PBR forest texture via Terrain3DAssets + hide default FLAT horizon plane over the sea
		var tmat = t3d.get("material")
		if tmat != null:
			tmat.set("world_background", 0)
		var assets = t3d.get("assets")
		if assets != null and ClassDB.class_exists("Terrain3DTextureAsset"):
			var forest_tex = ClassDB.instantiate("Terrain3DTextureAsset")
			forest_tex.call("set_name", "Forest")
			forest_tex.call("set_albedo_texture", preload("res://assets/forest_diff.jpg"))
			forest_tex.call("set_normal_texture", preload("res://assets/forest_nor.jpg"))
			forest_tex.call("set_uv_scale", 0.18)
			forest_tex.call("set_albedo_color", Color(0.86, 0.92, 0.82))
			assets.call("set_texture_asset", 0, forest_tex)
			assets.call("update_texture_list")
		return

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
	# Main linear asphalt road from Mountain Peak (-186m) to City/Beach border (+214m)
	# Precompute smooth shared cross-section vertices so ZERO hairline gaps exist between curved segments!
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var left_pts: Array[Vector3] = []
	var right_pts: Array[Vector3] = []
	var v_coords: PackedFloat32Array = []
	var v_acc := 0.0
	for i in range(road.size()):
		var p := road[i]
		var p_prev := road[maxi(0, i - 1)]
		var p_next := road[mini(road.size() - 1, i + 1)]
		var dir := (p_next - p_prev)
		dir.y = 0.0
		dir = dir.normalized() if dir.length_squared() > 0.0001 else Vector3.BACK
		var r_v := Vector3(dir.z, 0.0, -dir.x).normalized() * (ROAD_HALF_W + 0.25)
		left_pts.append(p - r_v + Vector3.UP * 0.05)
		right_pts.append(p + r_v + Vector3.UP * 0.05)
		if i > 0:
			v_acc += road[i - 1].distance_to(p) * 0.14
		v_coords.append(v_acc)
	for i in range(road.size() - 1):
		if road[i].z >= BEACH_START_Z + 1.0:
			break
		var l0 := left_pts[i]; var r0 := right_pts[i]
		var l1 := left_pts[i + 1]; var r1 := right_pts[i + 1]
		var v0 := v_coords[i]; var v1 := v_coords[i + 1]
		var n := (r0 - l0).cross(l1 - l0).normalized()
		if n.y < 0.0: n = -n
		st.set_normal(n); st.set_uv(Vector2(0, v0)); st.add_vertex(l0)
		st.set_normal(n); st.set_uv(Vector2(1, v0)); st.add_vertex(r0)
		st.set_normal(n); st.set_uv(Vector2(0, v1)); st.add_vertex(l1)
		st.set_normal(n); st.set_uv(Vector2(1, v0)); st.add_vertex(r0)
		st.set_normal(n); st.set_uv(Vector2(1, v1)); st.add_vertex(r1)
		st.set_normal(n); st.set_uv(Vector2(0, v1)); st.add_vertex(l1)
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

	# Exact Jolt Physics trimesh road collider matching EVERY curve & slope (-186m .. +214m)!
	var sb := StaticBody3D.new()
	sb.name = "HighwayJoltCollider"
	sb.collision_layer = 1
	sb.collision_mask = 0
	sb.set_meta("surface", "asphalt")
	var cs := CollisionShape3D.new()
	var road_trimesh := road_mi.mesh.create_trimesh_shape()
	road_trimesh.backface_collision = true
	cs.shape = road_trimesh
	sb.add_child(cs)
	add_child(sb)

	# Concrete sidewalks along Downtown city avenue (z = 112..214) WITH exact Jolt colliders!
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
		var sw_sb := StaticBody3D.new()
		sw_sb.collision_layer = 1
		sw_sb.collision_mask = 0
		sw_sb.set_meta("surface", "concrete")
		var sw_cs := CollisionShape3D.new()
		var sw_bx := BoxShape3D.new()
		sw_bx.size = bm.size
		sw_cs.shape = sw_bx
		sw_sb.add_child(sw_cs)
		sw_sb.position = sw.position
		add_child(sw_sb)

	# Golden Sand Beach strip transitioning smoothly from city -> sea shoreline!
	var beach_st := SurfaceTool.new()
	beach_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var bz0 := BEACH_START_Z - 1.0
	var bz1 := ROAD_MAX_Z + 4.0
	var b_segs := 18
	for bi in range(b_segs):
		var z0 := lerpf(bz0, bz1, float(bi) / float(b_segs))
		var z1 := lerpf(bz0, bz1, float(bi + 1) / float(b_segs))
		var y0 := ground_height(0.0, z0)
		var y1 := ground_height(0.0, z1)
		beach_st.set_normal(Vector3.UP); beach_st.set_uv(Vector2(0, bi)); beach_st.add_vertex(Vector3(-160.0, y0, z0))
		beach_st.set_normal(Vector3.UP); beach_st.set_uv(Vector2(1, bi)); beach_st.add_vertex(Vector3(160.0, y0, z0))
		beach_st.set_normal(Vector3.UP); beach_st.set_uv(Vector2(0, bi + 1)); beach_st.add_vertex(Vector3(-160.0, y1, z1))
		beach_st.set_normal(Vector3.UP); beach_st.set_uv(Vector2(1, bi)); beach_st.add_vertex(Vector3(160.0, y0, z0))
		beach_st.set_normal(Vector3.UP); beach_st.set_uv(Vector2(1, bi + 1)); beach_st.add_vertex(Vector3(160.0, y1, z1))
		beach_st.set_normal(Vector3.UP); beach_st.set_uv(Vector2(0, bi + 1)); beach_st.add_vertex(Vector3(-160.0, y1, z1))
	var beach_mat := StandardMaterial3D.new()
	beach_mat.albedo_color = Color(0.82, 0.72, 0.50)
	beach_mat.roughness = 0.94
	var beach := MeshInstance3D.new()
	beach.name = "GoldenSandBeach"
	beach.mesh = beach_st.commit()
	beach.material_override = beach_mat
	beach.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(beach)

	# Exact Jolt trimesh collider for the sloped golden sand beach!
	var beach_sb := StaticBody3D.new()
	beach_sb.name = "BeachJoltCollider"
	beach_sb.collision_layer = 1
	beach_sb.collision_mask = 0
	beach_sb.set_meta("surface", "sand")
	var beach_cs := CollisionShape3D.new()
	var beach_trimesh := beach.mesh.create_trimesh_shape()
	beach_trimesh.backface_collision = true
	beach_cs.shape = beach_trimesh
	beach_sb.add_child(beach_cs)
	add_child(beach_sb)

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

	# Scenic lookout stone barrier at Mountain End-of-Road (z = -182m) WITH solid + climbable Jolt collision!
	var bar := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(16.0, 1.05, 1.2)
	bm.material = rock_mat
	bar.mesh = bm
	bar.position = Vector3(_road_x(MOUNTAIN_END_Z), _road_y(MOUNTAIN_END_Z) + 0.5, MOUNTAIN_END_Z - 1.5)
	add_child(bar)
	_register_prop_box(bar.position, Vector3(16.0, 2.2, 1.8))
	_add_box_jolt_body(bar.position, Vector3(16.0, 1.2, 1.4), 3, "mountain_barrier")
	# Scenic Mountain Lookout concrete staircase + steel ladder climbing to observation deck!
	var mtn_base := Vector3(_road_x(MOUNTAIN_END_Z) + 5.2, _road_y(MOUNTAIN_END_Z), MOUNTAIN_END_Z - 0.5)
	_build_staircase(mtn_base + Vector3(-11.0, 0.0, 4.0), Vector3.FORWARD, 2.6, 2.4, 10)
	_build_ladder(Vector3(_road_x(MOUNTAIN_END_Z) + 6.5, _road_y(MOUNTAIN_END_Z), MOUNTAIN_END_Z - 0.8), Vector3.BACK, 2.6, 0.36)

func _extract_mesh_entries(scene_path: String, center_xz: bool = false, single_mesh_only: bool = false, pick_node_name: String = "") -> Array:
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
			if pick_node_name.is_empty() or mi.name == pick_node_name:
				min_y = b.position.y if not found else minf(min_y, b.position.y)
				max_y = b.end.y if not found else maxf(max_y, b.end.y)
				sum_cx += b.get_center().x
				sum_cz += b.get_center().z
				cnt += 1
				found = true
				raw_meshes.append({"mesh": mi.mesh, "xf": cur, "aabb": b, "name": mi.name})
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

func _optimize_foliage_alpha_scissor(mesh: Mesh) -> void:
	if mesh == null:
		return
	for s in range(mesh.get_surface_count()):
		var mat := mesh.surface_get_material(s)
		if mat is StandardMaterial3D:
			var sm := mat as StandardMaterial3D
			if sm.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA:
				sm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
				sm.alpha_scissor_threshold = 0.12
				sm.cull_mode = BaseMaterial3D.CULL_DISABLED

func _build_mm_from_scene(scene_path: String, placements: Array[Transform3D], target_h: float, cast_sh: bool, vis_end: float, center_xz: bool = false, single_mesh_only: bool = false, pick_node_name: String = "") -> void:
	if placements.is_empty():
		return
	var entries := _extract_mesh_entries(scene_path, center_xz, single_mesh_only, pick_node_name)
	if entries.is_empty():
		return
	var src_h := float(entries[0]["src_height"])
	var norm_s := target_h / maxf(src_h, 0.01)
	var norm_b := Basis.IDENTITY.scaled(Vector3.ONE * norm_s)
	for ent in entries:
		if not pick_node_name.is_empty():
			_optimize_foliage_alpha_scissor(ent["mesh"])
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

	# SINGLE centered high-poly photoscanned fir tree ('fir_tree_01_c_LOD0' = 11,413 tris, alpha-scissor!)
	# Fixes BOTH flying sibling trees (fir_hero.glb packed 3 trees spanning 18.5m!) AND 19M-tri FPS drop!
	var rng := RandomNumberGenerator.new()
	rng.seed = 2029
	var fir_xfs: Array[Transform3D] = []
	var trunk_shadow_xfs: Array[Transform3D] = []
	tree_placements.clear()
	var fir_probe := _extract_mesh_entries("res://assets/fir_hero.glb", true, false, "fir_tree_01_c_LOD0")
	var fir_src_h := float(fir_probe[0]["src_height"]) if not fir_probe.is_empty() else 14.49
	var fir_norm_s := 15.5 / maxf(fir_src_h, 0.01)
	if not fir_probe.is_empty():
		var f_adj: Transform3D = fir_probe[0]["xf"]
		var fb := Basis.IDENTITY.scaled(Vector3.ONE * fir_norm_s)
		tree_mesh_aabb = Transform3D(fb * f_adj.basis, fb * f_adj.origin) * (fir_probe[0]["mesh"] as Mesh).get_aabb()
	for _i in range(44):
		var z := rng.randf_range(-176.0, 102.0)
		var out_fade := 1.0 if z < 55.0 else lerpf(1.0, 0.25, (z - 55.0) / 47.0)
		if rng.randf() > out_fade:
			continue
		var side := -1.0 if rng.randf() < 0.5 else 1.0
		var x := _road_x(z) + side * rng.randf_range(12.8, 54.0)
		var gy := ground_height(x, z) - 0.35
		var thick := rng.randf_range(0.88, 1.32)
		var h_sc := rng.randf_range(0.78, 1.38)
		var b := Basis(Vector3.UP, rng.randf_range(0, TAU)).scaled(Vector3(thick, h_sc, thick))
		var t_xf := Transform3D(b, Vector3(x, gy, z))
		fir_xfs.append(t_xf)
		tree_placements.append(t_xf)
		trunk_shadow_xfs.append(Transform3D(Basis.IDENTITY.scaled(Vector3(thick, h_sc, thick)), Vector3(x, gy + 7.2 * h_sc, z)))
		_register_tree(x, z, 0.48 * thick)
	_build_mm_from_scene("res://assets/fir_hero.glb", fir_xfs, 15.5, false, 210.0, true, false, "fir_tree_01_c_LOD0")
	# Lightweight real-time trunk/canopy shadow proxy (SHADOWS_ONLY -> crisp shadows, < 4K tris!)
	if not trunk_shadow_xfs.is_empty():
		var sh_mesh := CylinderMesh.new()
		sh_mesh.top_radius = 0.2; sh_mesh.bottom_radius = 2.6; sh_mesh.height = 14.4; sh_mesh.radial_segments = 6
		var sh_mm := MultiMesh.new()
		sh_mm.transform_format = MultiMesh.TRANSFORM_3D
		sh_mm.mesh = sh_mesh
		sh_mm.instance_count = trunk_shadow_xfs.size()
		for i in range(trunk_shadow_xfs.size()):
			sh_mm.set_instance_transform(i, trunk_shadow_xfs[i])
		var sh_mmi := MultiMeshInstance3D.new()
		sh_mmi.multimesh = sh_mm
		sh_mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
		sh_mmi.visibility_range_end = 180.0
		add_child(sh_mmi)

	# REAL photoscanned CC0 mossy boulders (deeply planted -0.95m so ZERO overhang floats + SOLID collision!)
	var rock_xfs: Array[Transform3D] = []
	for _r in range(5):
		var rz := rng.randf_range(-168.0, 52.0)
		var rside := -1.0 if rng.randf() < 0.5 else 1.0
		var rx := _road_x(rz) + rside * rng.randf_range(12.2, 26.0)
		var rsc := rng.randf_range(0.72, 1.15)
		var rgy := ground_height(rx, rz) - 0.95
		rock_xfs.append(Transform3D(Basis(Vector3.UP, rng.randf_range(0, TAU)).scaled(Vector3.ONE * rsc), Vector3(rx, rgy, rz)))
		_register_prop_circle(rx, rz, 1.9 * rsc, ground_height(rx, rz) + 1.45)
	_build_mm_from_scene("res://assets/rock_moss_set_01/rock_moss_set_01_1k.gltf", rock_xfs, 2.2, false, 150.0, true, true)
	# Real Jolt polygon trimesh colliders on mossy boulders (layer 2 = climbable exact shape!)
	var moss_probe := _extract_mesh_entries("res://assets/rock_moss_set_01/rock_moss_set_01_1k.gltf", true, true)
	if not moss_probe.is_empty():
		var m_src_h := float(moss_probe[0]["src_height"])
		var m_norm_s := 2.2 / maxf(m_src_h, 0.01)
		var m_norm_b := Basis.IDENTITY.scaled(Vector3.ONE * m_norm_s)
		var m_lxf: Transform3D = moss_probe[0]["xf"]
		var m_adj := Transform3D(m_norm_b * m_lxf.basis, m_norm_b * m_lxf.origin)
		var m_shape: ConcavePolygonShape3D = (moss_probe[0]["mesh"] as Mesh).create_trimesh_shape()
		m_shape.backface_collision = true
		for rxf in rock_xfs:
			_add_shared_trimesh_body(m_shape, rxf * m_adj, "rock", 2)

	# 14 DESTRUCTIBLE young fir saplings strictly along outer road shoulders (single centered mesh, alpha-scissor!)
	var sap_entries := _extract_mesh_entries("res://assets/fir_hero.glb", true, false, "fir_tree_01_c_LOD0")
	if not sap_entries.is_empty():
		_optimize_foliage_alpha_scissor(sap_entries[0]["mesh"])
		var src_h := float(sap_entries[0]["src_height"])
		for s_i in range(14):
			var z := rng.randf_range(-155.0, 50.0)
			var side := -1.0 if s_i % 2 == 0 else 1.0
			var x := _road_x(z) + side * rng.randf_range(9.8, 12.6)
			var gy := ground_height(x, z) - 0.25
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
				mi.visibility_range_end = 135.0
				pivot.add_child(mi)
			add_child(pivot)
			_saplings.append({"node": pivot, "x": x, "z": z, "r": 0.28, "fallen": false, "fall_t": 0.0, "fall_axis": Vector3.RIGHT})

	# Real photoscanned Mountain End-of-Road Concrete Barriers (grounded precisely + SOLID collision!)
	var bar_xfs: Array[Transform3D] = []
	for bi in [-1.0, 1.0]:
		var bx := _road_x(MOUNTAIN_END_Z) + float(bi) * 2.8
		var by := _road_y(MOUNTAIN_END_Z)
		bar_xfs.append(Transform3D(Basis.IDENTITY, Vector3(bx, by, MOUNTAIN_END_Z - 1.2)))
		_register_prop_box(Vector3(bx, by + 0.6, MOUNTAIN_END_Z - 1.2), Vector3(2.2, 1.4, 1.0))
	_build_mm_from_scene("res://assets/concrete_road_barrier/concrete_road_barrier_1k.gltf", bar_xfs, 1.15, true, 220.0, true, false)

func _build_varied_grass() -> void:
	# REAL photoscanned CC0 grass_medium_01 + fern_02 (optimized instance counts for smooth jungle FPS!)
	var rng := RandomNumberGenerator.new()
	rng.seed = 3030
	var grass_xfs: Array[Transform3D] = []
	for _k in range(22):
		var z := rng.randf_range(-168.0, 96.0)
		var side := -1.0 if rng.randf() < 0.5 else 1.0
		var x := _road_x(z) + side * rng.randf_range(8.6, 22.0)
		var gy := ground_height(x, z) - 0.14
		var w_sc := rng.randf_range(0.85, 1.65)
		var h_sc := rng.randf_range(0.75, 1.85)
		grass_xfs.append(Transform3D(Basis(Vector3.UP, rng.randf_range(0, TAU)).scaled(Vector3(w_sc, h_sc, w_sc)), Vector3(x, gy, z)))
	_build_mm_from_scene("res://assets/grass_medium_01/grass_medium_01_1k.gltf", grass_xfs, 0.72, false, 85.0, true, true)

	var fern_xfs: Array[Transform3D] = []
	for _f in range(36):
		var fz := rng.randf_range(-168.0, 88.0)
		var fside := -1.0 if rng.randf() < 0.5 else 1.0
		var fx := _road_x(fz) + fside * rng.randf_range(8.8, 26.0)
		var fgy := ground_height(fx, fz) - 0.16
		var fsc := rng.randf_range(0.85, 1.75)
		fern_xfs.append(Transform3D(Basis(Vector3.UP, rng.randf_range(0, TAU)).scaled(Vector3.ONE * fsc), Vector3(fx, fgy, fz)))
	_build_mm_from_scene("res://assets/fern_02/fern_02_1k.gltf", fern_xfs, 1.05, false, 95.0, true, true)

func _build_potholes_and_puddles() -> void:
	pothole_positions.clear()
	pothole_water_meshes.clear()
	puddle_positions.clear()
	if water_mat != null:
		water_mat.render_priority = 1
	var rim_mat := StandardMaterial3D.new()
	rim_mat.albedo_color = Color(0.14, 0.11, 0.08)
	rim_mat.roughness = 0.96
	var rng := RandomNumberGenerator.new()
	rng.seed = 5050
	for _i in range(18):
		var z := rng.randf_range(-140.0, 56.0)
		var x := _road_x(z) + rng.randf_range(-4.8, 4.8)
		var asphalt_top := _road_y(z) + 0.050
		var rad := rng.randf_range(1.15, 2.45)
		pothole_positions.append(Vector3(x, z, rad))
		puddle_positions.append(Vector4(x, z, rad, rad * 1.15))

		# Dark muddy rim cleanly raised ABOVE asphalt (top = +0.077 -> ZERO coplanar Z-fighting!)
		var rim := MeshInstance3D.new()
		rim.set_meta("pothole_rim", true)
		var rm := CylinderMesh.new()
		rm.top_radius = rad * 1.04; rm.bottom_radius = rad * 0.92; rm.height = 0.05; rm.radial_segments = 16
		rm.material = rim_mat
		rim.mesh = rm
		rim.position = Vector3(x, asphalt_top + 0.002, z)
		rim.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(rim)

		# Dynamic rain-water fill plane cleanly separated ABOVE rim (+0.095 -> ZERO flicker at high speed!)
		var wm := MeshInstance3D.new()
		var pm := PlaneMesh.new()
		pm.size = Vector2(rad * 1.96, rad * 2.04)
		pm.material = water_mat
		wm.mesh = pm
		wm.position = Vector3(x, asphalt_top + 0.045, z)
		wm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(wm)
		pothole_water_meshes.append(wm)

func _place_real_building(glb_path: String, base_pos: Vector3, target_h: float, yaw: float, tint: Color = Color(1, 1, 1), role: String = "downtown_mid", min_h: float = 12.0, max_h: float = 24.0, register_solid: bool = true) -> void:
	var entries := _extract_mesh_entries(glb_path, true, false)
	if entries.is_empty():
		return
	var gy := ground_height(base_pos.x, base_pos.z)
	var src_h := float(entries[0]["src_height"])
	var sc := target_h / maxf(src_h, 0.01)
	var root := Node3D.new()
	root.name = glb_path.get_file().get_basename()
	root.position = Vector3(base_pos.x, gy, base_pos.z)
	root.rotation.y = yaw
	root.scale = Vector3.ONE * sc
	root.set_meta("building_role", role)
	root.set_meta("expected_min_h", min_h)
	root.set_meta("expected_max_h", max_h)
	var b_aabb := AABB()
	var first_b := true
	for ent in entries:
		var mi := MeshInstance3D.new()
		mi.mesh = ent["mesh"]
		mi.transform = ent["xf"]
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		mi.visibility_range_end = 420.0
		if mi.mesh != null:
			for s in range(mi.mesh.get_surface_count()):
				var mat: Material = mi.get_active_material(s)
				if mat is StandardMaterial3D:
					var dup := (mat as StandardMaterial3D).duplicate() as StandardMaterial3D
					var mname := dup.resource_name.to_lower()
					if dup.albedo_texture == null:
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
	# Snap local bottom EXACTLY onto terrain ground_height(x, z) without requiring is_inside_tree()!
	if not first_b:
		var root_min_y := 1e9
		for ch in root.get_children():
			if ch is MeshInstance3D:
				var mi := ch as MeshInstance3D
				var wb: AABB = (root.transform * mi.transform) * mi.get_aabb()
				root_min_y = minf(root_min_y, wb.position.y)
		if root_min_y < 1e8:
			root.position.y += (gy - root_min_y)
	if register_solid and not first_b:
		var wx := b_aabb.size.x * sc
		var wz := b_aabb.size.z * sc
		var half_x := absf(cos(yaw)) * wx * 0.5 + absf(sin(yaw)) * wz * 0.5
		var half_z := absf(sin(yaw)) * wx * 0.5 + absf(cos(yaw)) * wz * 0.5
		solid_boxes.append(AABB(root.position - Vector3(half_x * 0.85, 0.0, half_z * 0.85), Vector3(half_x * 1.7, target_h, half_z * 1.7)))
	# Real Jolt polygon trimesh collider for exact wall/portico/roof/edge climbing (layer 2)!
	if not first_b:
		var b_sb := StaticBody3D.new()
		b_sb.name = root.name + "_Trimesh"
		b_sb.collision_layer = 2
		b_sb.collision_mask = 0
		b_sb.set_meta("trimesh_kind", "building")
		b_sb.transform = root.transform
		var added_shapes := 0
		for ch in root.get_children():
			if ch is MeshInstance3D and (ch as MeshInstance3D).mesh != null:
				var mi := ch as MeshInstance3D
				var mb := mi.get_aabb()
				if mb.get_volume() < 0.01 and added_shapes > 0:
					continue
				var tsh: ConcavePolygonShape3D = mi.mesh.create_trimesh_shape()
				tsh.backface_collision = true
				var cs := CollisionShape3D.new()
				cs.shape = tsh
				cs.transform = mi.transform
				b_sb.add_child(cs)
				added_shapes += 1
				if added_shapes >= 6:
					break
		add_child(b_sb)

func _build_city_and_enterable_lobbies() -> void:
	facade_mats.clear()
	lamp_lights.clear()
	lobby_lights.clear()

	# OUTSKIRTS (z = 70..108): Scaled accurately to 1.78m player & 1.28m car (~3.4m per story!)
	_place_real_building("res://assets/buildings/residential-building.glb", Vector3(-20.5, 0.0, 76.0), 11.2, PI * 0.5, Color(0.95, 0.92, 0.88), "outskirts_small", 7.0, 12.5)
	_place_real_building("res://assets/buildings/asian-shophouse-row.glb", Vector3(20.5, 0.0, 78.0), 8.2, -PI * 0.5, Color(0.94, 0.90, 0.86), "outskirts_small", 7.0, 12.5)
	_place_real_building("res://assets/buildings/courthouse-building.glb", Vector3(-22.0, 0.0, 98.0), 13.8, PI * 0.5, Color(0.96, 0.94, 0.90), "outskirts_mid", 12.5, 16.5)
	_place_real_building("res://assets/buildings/italian-renaissance-palazzo.glb", Vector3(22.0, 0.0, 98.0), 14.2, -PI * 0.5, Color(0.95, 0.90, 0.84), "outskirts_mid", 12.5, 16.5)

	# DOWNTOWN (z = 118..210): Mid-rise 4.5-5 story blocks (18.5-19.5m) flanking wide boulevard!
	_place_real_building("res://assets/buildings/city-block-corner-building.glb", Vector3(22.5, 0.0, 128.0), 19.5, -PI * 0.5, Color(0.92, 0.94, 0.98), "downtown_mid", 16.0, 23.0)
	_place_real_building("res://assets/buildings/victorian-commercial-building.glb", Vector3(-22.5, 0.0, 166.0), 18.5, PI * 0.5, Color(0.94, 0.92, 0.88), "downtown_mid", 16.0, 23.0)
	_place_real_building("res://assets/buildings/city-block-corner-building.glb", Vector3(22.5, 0.0, 196.0), 19.5, -PI * 0.5, Color(0.90, 0.94, 1.0), "downtown_mid", 16.0, 23.0)

	# 3 Enterable Hollow Ground-Floor Lobbies (keep open marble doorway + real skyscraper shaft above!)
	var enterable_specs := [
		{"pos": Vector3(-21.0, 0.0, 138.0), "side": -1.0, "h": 56.0, "col": Color(0.28, 0.31, 0.36)},
		{"pos": Vector3(21.0, 0.0, 166.0), "side": 1.0, "h": 68.0, "col": Color(0.32, 0.33, 0.38)},
		{"pos": Vector3(-21.0, 0.0, 194.0), "side": -1.0, "h": 60.0, "col": Color(0.24, 0.28, 0.34)},
	]
	for spec in enterable_specs:
		var bp: Vector3 = spec["pos"]
		var ss: float = float(spec["side"])
		_build_enterable_skyscraper(bp, ss, float(spec["h"]), spec["col"], 0.42)
		# Real steel rung ladder mounted cleanly on the front pier facing the avenue!
		var front_face_x := bp.x - ss * 8.15
		_build_ladder(Vector3(front_face_x, bp.y, bp.z - 6.5), Vector3(-ss, 0.0, 0.0), 5.6, 0.36)
		# Real multi-step exterior concrete staircase leading up beside each enterable lobby!
		_build_staircase(Vector3(bp.x - ss * 5.0, bp.y, bp.z + 9.2), Vector3.FORWARD * 0.0 + Vector3(ss, 0.0, 0.0), 2.4, 5.6, 20)

	# High-rise glass skyscrapers at TRUE 1:1 HUMAN SCALE (225-265m -> front doors are 2.2-2.6m tall vs 1.83m player!)
	_place_real_building("res://assets/buildings/noo0098778_skyscraper.glb_skyscraper.glb", Vector3(-66.0, 0.0, 144.0), 235.0, 0.0, Color(0.76, 0.86, 0.98), "downtown_tower", 200.0, 275.0)
	_place_real_building("res://assets/buildings/noo0098778_skyscraper.glb_skyscraper.glb", Vector3(66.0, 0.0, 148.0), 260.0, PI * 0.5, Color(0.84, 0.88, 0.94), "downtown_tower", 200.0, 275.0)
	_place_real_building("res://assets/buildings/noo0098778_skyscraper.glb_skyscraper.glb", Vector3(-68.0, 0.0, 184.0), 225.0, PI, Color(0.78, 0.84, 0.92), "downtown_tower", 200.0, 275.0)
	_place_real_building("res://assets/buildings/noo0098778_skyscraper.glb_skyscraper.glb", Vector3(68.0, 0.0, 188.0), 245.0, -PI * 0.5, Color(0.80, 0.88, 0.96), "downtown_tower", 200.0, 275.0)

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
			_register_prop_circle(lp.x, lp.z, 0.28, 5.45)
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
	# Reception desk inside WITH solid collision!
	var desk := MeshInstance3D.new(); var dm := BoxMesh.new(); dm.size = Vector3(1.6, 1.05, 4.2); dm.material = lobby_wall_mat; desk.mesh = dm; desk.position = base_pos + Vector3(side_sign * 3.8, 0.65, 0.0); add_child(desk)
	_register_prop_box(desk.position, dm.size)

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
	_add_box_jolt_body(center, sz, 3, "lobby_wall")

func _add_box_jolt_body(center: Vector3, sz: Vector3, layer: int, kind: String) -> void:
	var sb := StaticBody3D.new()
	sb.collision_layer = layer
	sb.collision_mask = 0
	sb.set_meta("surface", "concrete")
	sb.set_meta("kind", kind)
	sb.position = center
	var cs := CollisionShape3D.new()
	var bx := BoxShape3D.new()
	bx.size = sz
	cs.shape = bx
	sb.add_child(cs)
	add_child(sb)

func _add_shared_trimesh_body(shape: ConcavePolygonShape3D, xf: Transform3D, kind: String, layer: int = 2) -> void:
	var sb := StaticBody3D.new()
	sb.collision_layer = layer
	sb.collision_mask = 0
	sb.set_meta("trimesh_kind", kind)
	sb.transform = xf
	var cs := CollisionShape3D.new()
	cs.shape = shape
	sb.add_child(cs)
	add_child(sb)

func _build_staircase(base_pos: Vector3, dir_xz: Vector3, width: float, total_h: float, steps: int) -> void:
	var dir := Vector3(dir_xz.x, 0.0, dir_xz.z).normalized()
	var step_h := total_h / float(maxi(steps, 1))
	var step_d := 0.42
	var stair_mat := StandardMaterial3D.new()
	stair_mat.albedo_color = Color(0.56, 0.57, 0.59)
	stair_mat.roughness = 0.88
	var root := Node3D.new()
	root.name = "ConcreteStaircase"
	root.set_meta("is_staircase", true)
	add_child(root)
	var yaw := atan2(dir.x, dir.z)
	for i in range(steps):
		var h_top := float(i + 1) * step_h
		var center := base_pos + dir * (float(i) * step_d + step_d * 0.5) + Vector3.UP * (h_top * 0.5)
		var mi := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(width, h_top, step_d)
		bm.material = stair_mat
		mi.mesh = bm
		mi.position = center
		mi.rotation.y = yaw
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		root.add_child(mi)
		var sb := StaticBody3D.new()
		sb.collision_layer = 3
		sb.collision_mask = 0
		sb.set_meta("surface", "concrete")
		sb.set_meta("is_stair_step", true)
		sb.position = center
		sb.rotation.y = yaw
		var cs := CollisionShape3D.new()
		var bx := BoxShape3D.new()
		bx.size = bm.size
		cs.shape = bx
		sb.add_child(cs)
		root.add_child(sb)
		solid_boxes.append(AABB(center - Vector3(absf(cos(yaw))*width + absf(sin(yaw))*step_d, h_top, absf(sin(yaw))*width + absf(cos(yaw))*step_d) * 0.5, Vector3(absf(cos(yaw))*width + absf(sin(yaw))*step_d, h_top, absf(sin(yaw))*width + absf(cos(yaw))*step_d)))

func _build_ladder(base_pos: Vector3, outward_normal: Vector3, height: float, rung_spacing: float = 0.36) -> void:
	var n := Vector3(outward_normal.x, 0.0, outward_normal.z).normalized()
	var right := Vector3(n.z, 0.0, -n.x).normalized()
	var steel_mat := StandardMaterial3D.new()
	steel_mat.albedo_color = Color(0.28, 0.30, 0.34)
	steel_mat.metallic = 0.85
	steel_mat.roughness = 0.32
	var root := Node3D.new()
	root.name = "SteelLadder"
	root.set_meta("is_ladder", true)
	add_child(root)
	# Twin steel side rails
	var rail_m := CylinderMesh.new()
	rail_m.top_radius = 0.035; rail_m.bottom_radius = 0.035; rail_m.height = height + 0.35; rail_m.material = steel_mat
	for side_s in [-0.30, 0.30]:
		var rm := MeshInstance3D.new()
		rm.mesh = rail_m
		rm.position = base_pos + right * float(side_s) + Vector3.UP * ((height + 0.35) * 0.5)
		root.add_child(rm)
	# Horizontal steel rungs every rung_spacing (0.36m)
	var rung_m := CylinderMesh.new()
	rung_m.top_radius = 0.022; rung_m.bottom_radius = 0.022; rung_m.height = 0.62; rung_m.material = steel_mat
	var yaw := atan2(n.x, n.z)
	var ry := rung_spacing
	while ry <= height + 0.05:
		var rg := MeshInstance3D.new()
		rg.mesh = rung_m
		rg.position = base_pos + Vector3.UP * ry
		rg.rotation = Vector3(0.0, yaw, PI * 0.5)
		root.add_child(rg)
		ry += rung_spacing
	# Dedicated Jolt ladder climb volume on layer 16 (5th bit)
	var lsb := StaticBody3D.new()
	lsb.collision_layer = 16
	lsb.collision_mask = 0
	lsb.set_meta("is_ladder", true)
	lsb.set_meta("bottom_y", base_pos.y)
	lsb.set_meta("top_y", base_pos.y + height)
	lsb.set_meta("normal", n)
	lsb.set_meta("anchor", base_pos)
	lsb.set_meta("rung_spacing", rung_spacing)
	lsb.position = base_pos + Vector3.UP * (height * 0.5)
	lsb.rotation.y = yaw
	var lcs := CollisionShape3D.new()
	var lbx := BoxShape3D.new()
	lbx.size = Vector3(0.75, height + 0.35, 0.32)
	lcs.shape = lbx
	lsb.add_child(lcs)
	root.add_child(lsb)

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

	# Real photoscanned CC0 Coastal Rock Cliffs firmly planted on outer beach sand (ZERO floating + SOLID collision!)
	var cr_xfs: Array[Transform3D] = [
		Transform3D(Basis(Vector3.UP, 0.4).scaled(Vector3(1.1, 0.9, 1.1)), Vector3(-56.0, -3.4, SHORE_Z - 4.0)),
		Transform3D(Basis(Vector3.UP, 2.1).scaled(Vector3(1.2, 1.0, 1.1)), Vector3(56.0, -3.4, SHORE_Z - 4.0)),
	]
	_build_mm_from_scene("res://assets/rock_face_01/rock_face_01_1k.gltf", cr_xfs, 4.2, false, 240.0, true, true)
	# Real Jolt trimesh colliders on coastal beach rocks (layer 2!)
	var cr_probe := _extract_mesh_entries("res://assets/rock_face_01/rock_face_01_1k.gltf", true, true)
	if not cr_probe.is_empty():
		var c_src_h := float(cr_probe[0]["src_height"])
		var c_norm_s := 4.2 / maxf(c_src_h, 0.01)
		var c_norm_b := Basis.IDENTITY.scaled(Vector3.ONE * c_norm_s)
		var c_lxf: Transform3D = cr_probe[0]["xf"]
		var c_adj := Transform3D(c_norm_b * c_lxf.basis, c_norm_b * c_lxf.origin)
		var c_shape: ConcavePolygonShape3D = (cr_probe[0]["mesh"] as Mesh).create_trimesh_shape()
		c_shape.backface_collision = true
		for cxf in cr_xfs:
			_add_shared_trimesh_body(c_shape, cxf * c_adj, "rock", 2)
	_register_prop_circle(-56.0, SHORE_Z - 4.0, 3.0, ground_height(-56.0, SHORE_Z - 4.0) + 2.4)
	_register_prop_circle(56.0, SHORE_Z - 4.0, 3.2, ground_height(56.0, SHORE_Z - 4.0) + 2.6)

	# Real photoscanned CC0 Fire Hydrants along Downtown sidewalks (4 key spots + SOLID collision!)
	var hy_xfs: Array[Transform3D] = [
		Transform3D(Basis(Vector3.UP, 0.0), Vector3(-7.6, 0.14, 126.0)),
		Transform3D(Basis(Vector3.UP, PI), Vector3(7.6, 0.14, 152.0)),
		Transform3D(Basis(Vector3.UP, 0.0), Vector3(-7.6, 0.14, 180.0)),
		Transform3D(Basis(Vector3.UP, PI), Vector3(7.6, 0.14, 204.0)),
	]
	_build_mm_from_scene("res://assets/fire_hydrant/fire_hydrant_1k.gltf", hy_xfs, 0.88, false, 120.0, true, true)
	for hx in hy_xfs:
		_register_prop_circle(hx.origin.x, hx.origin.z, 0.42, 0.98)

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

func _register_prop_circle(px: float, pz: float, pr: float, top_y: float = -9999.0) -> void:
	var ty := top_y if top_y > -9000.0 else (ground_height(px, pz) + 1.6)
	solid_props.append({"x": px, "z": pz, "r": pr, "top_y": ty})
	solid_prop_count += 1

func _register_prop_box(center: Vector3, sz: Vector3) -> void:
	solid_boxes.append(AABB(center - sz * 0.5, sz))
	solid_prop_count += 1

func get_surface_top_at(wx: float, wz: float, current_y: float) -> float:
	var best_y := ground_height(wx, wz)
	var allow_max := current_y + 0.55
	for b in solid_boxes:
		if wx >= b.position.x - 0.15 and wx <= b.end.x + 0.15 and wz >= b.position.z - 0.15 and wz <= b.end.z + 0.15:
			var top_y := b.end.y
			if top_y <= allow_max and top_y > best_y:
				best_y = top_y
	for p in solid_props:
		var dx := wx - float(p["x"])
		var dz := wz - float(p["z"])
		var pr := float(p["r"])
		if dx * dx + dz * dz <= (pr + 0.15) * (pr + 0.15):
			var ptop := float(p.get("top_y", best_y))
			if ptop <= allow_max and ptop > best_y:
				best_y = ptop
	return best_y

func query_climbable_surface(pos: Vector3, fwd: Vector3, reach: float = 1.55, car_pos: Vector3 = Vector3(99999.0, 0.0, 99999.0)) -> Dictionary:
	var fdir := Vector3(fwd.x, 0.0, fwd.z)
	if fdir.length_squared() < 0.001:
		fdir = Vector3.FORWARD
	fdir = fdir.normalized()
	var best_dist := reach + 1.0
	var best := {"hit": false}

	# 1. All solid boxes (buildings, lobby piers, mountain lookout wall, concrete barriers, reception desks)
	for b in solid_boxes:
		var top_y := b.end.y
		if pos.y > top_y - 0.15 or pos.y + 1.85 < b.position.y:
			continue
		var cx := clampf(pos.x, b.position.x, b.end.x)
		var cz := clampf(pos.z, b.position.z, b.end.z)
		var dx := pos.x - cx
		var dz := pos.z - cz
		var dist := sqrt(dx * dx + dz * dz)
		if dist > reach or dist >= best_dist:
			continue
		var n := Vector3(dx, 0.0, dz)
		if n.length_squared() < 0.0001:
			continue
		n = n.normalized()
		if fdir.dot(-n) < -0.15:
			continue
		best_dist = dist
		best = {"hit": true, "kind": "box", "point": Vector3(cx, pos.y, cz), "normal": n, "top_y": top_y, "base_y": b.position.y}

	# 2. All cylindrical solid props (mossy rocks, coastal cliffs, fire hydrants, streetlamp poles)
	for p in solid_props:
		var px := float(p["x"]); var pz := float(p["z"]); var pr := float(p["r"])
		var ptop := float(p.get("top_y", ground_height(px, pz) + 1.6))
		var pbase := ground_height(px, pz) - 0.4
		if pos.y > ptop - 0.15 or pos.y + 1.85 < pbase:
			continue
		var vx := pos.x - px; var vz := pos.z - pz
		var center_d := sqrt(vx * vx + vz * vz)
		var surf_d := center_d - pr
		if surf_d > reach or surf_d < -0.5 or surf_d >= best_dist:
			continue
		var n := Vector3(vx, 0.0, vz).normalized() if center_d > 0.01 else Vector3.BACK
		if fdir.dot(-n) < -0.15:
			continue
		best_dist = surf_d
		best = {"hit": true, "kind": "prop", "point": Vector3(px + n.x * pr, pos.y, pz + n.z * pr), "normal": n, "top_y": ptop, "base_y": pbase}

	# 3. Jungle mature tree trunks (vertical climb!)
	var gx := floori(pos.x / 12.0); var gz := floori(pos.z / 12.0)
	for ox in range(-1, 2):
		for oz in range(-1, 2):
			var key := Vector2i(gx + ox, gz + oz)
			if not _tree_grid.has(key):
				continue
			for tc_v in _tree_grid[key]:
				var tc: Vector3 = tc_v
				var tbase := ground_height(tc.x, tc.y) - 0.3
				var ttop := tbase + 11.5
				if pos.y > ttop - 0.15:
					continue
				var vx := pos.x - tc.x; var vz := pos.z - tc.y
				var cd := sqrt(vx * vx + vz * vz)
				var sd := cd - tc.z
				if sd > reach or sd < -0.4 or sd >= best_dist:
					continue
				var n := Vector3(vx, 0.0, vz).normalized() if cd > 0.01 else Vector3.BACK
				if fdir.dot(-n) < -0.15:
					continue
				best_dist = sd
				best = {"hit": true, "kind": "tree", "point": Vector3(tc.x + n.x * tc.z, pos.y, tc.y + n.z * tc.z), "normal": n, "top_y": ttop, "base_y": tbase}

	# 4. Car hood / roof climb!
	if car_pos.x < 50000.0:
		var cr := 1.65
		var ctop := car_pos.y + 1.42
		var vx := pos.x - car_pos.x; var vz := pos.z - car_pos.z
		var cd := sqrt(vx * vx + vz * vz)
		var sd := cd - cr
		if pos.y <= ctop - 0.1 and sd <= reach and sd >= -0.6 and sd < best_dist:
			var n := Vector3(vx, 0.0, vz).normalized() if cd > 0.01 else Vector3.BACK
			if fdir.dot(-n) >= -0.15:
				best_dist = sd
				best = {"hit": true, "kind": "car", "point": Vector3(car_pos.x + n.x * cr, pos.y, car_pos.z + n.z * cr), "normal": n, "top_y": ctop, "base_y": car_pos.y}

	return best

func check_prop_collision(wx: float, wz: float, radius: float = 1.0) -> Dictionary:
	for p in solid_props:
		var dx := wx - float(p["x"])
		var dz := wz - float(p["z"])
		var min_d := radius + float(p["r"])
		var d2 := dx * dx + dz * dz
		if d2 < min_d * min_d:
			var d := maxf(sqrt(d2), 0.001)
			return {"hit": true, "pos": Vector3(float(p["x"]), 0.0, float(p["z"])), "normal": Vector3(dx / d, 0.0, dz / d), "penetration": min_d - d}
	return check_building_collision(wx, wz, radius)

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

func set_camera(cam: Camera3D) -> void:
	if terrain_node != null and cam != null:
		terrain_node.call("set_camera", cam)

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
