extends Node3D

const SurfaceType = preload("res://scripts/surface_type.gd")
const RoadGraph = preload("res://scripts/road_graph.gd")
const TownGenerator = preload("res://scripts/town_generator.gd")

const N = 513
const EXTENT = 576.0
const STEP = 2.25
const CHUNK = 32
var heights: PackedFloat32Array
var road: Array[Vector3] = []
var cumulative: PackedFloat32Array = []
var road_length = 0.0
var terrain_mat: ShaderMaterial
var road_mat: ShaderMaterial
var water_mat: ShaderMaterial
var forest_nodes: Array = []
var scan_nodes: Array = []
var rail_nodes: Array = []
var surface_noise: FastNoiseLite
var nav_region: NavigationRegion3D
var physics_road_body: StaticBody3D
var offroad_trails: Array = []
var offroad_points: Array[Vector3] = []
var trailhead_openings: Array[Vector3] = []
var tree_grid: Dictionary = {}
var puddle_positions: Array[Vector4] = []
var dirt_mat: StandardMaterial3D
var _road_hint_idx: int = 0
var road_graph: RoadGraph
var town_generator: TownGenerator
var ford_pos: Vector3 = Vector3.ZERO
var ford_radius: float = 9.5
var ford_depth_m: float = 0.34
var ford_area: Area3D
var mud_patches: Array[Vector3] = [] # x, z, radius
var sand_patches: Array[Vector3] = []
var rock_patches: Array[Vector3] = []
var _ripple_buf: Array[Vector4] = []
var _ripple_idx: int = 0
var _ripple_time: float = 0.0

func load_world() -> void:
	var f = FileAccess.open("res://data/height.bin", FileAccess.READ)
	heights = f.get_buffer(N*N*4).to_float32_array()
	var points = JSON.parse_string(FileAccess.get_file_as_string("res://data/road.json"))
	for p in points:
		road.append(Vector3(p[0],p[1],p[2]))
	cumulative.append(0.0)
	for i in range(road.size()):
		road_length += road[i].distance_to(road[(i+1)%road.size()])
		cumulative.append(road_length)
	terrain_mat = ShaderMaterial.new()
	terrain_mat.shader = preload("res://shaders/terrain.gdshader")
	terrain_mat.set_shader_parameter("forest_tex",preload("res://assets/forest_diff.jpg"))
	terrain_mat.set_shader_parameter("rock_tex",preload("res://assets/rock_diff.jpg"))
	terrain_mat.set_shader_parameter("normal_tex",preload("res://assets/forest_nor.jpg"))
	road_mat = ShaderMaterial.new()
	road_mat.shader = preload("res://shaders/road.gdshader")
	road_mat.set_shader_parameter("color_tex",preload("res://assets/road4k/color.jpg"))
	road_mat.set_shader_parameter("normal_tex",preload("res://assets/road4k/normal.jpg"))
	road_mat.set_shader_parameter("rough_tex",preload("res://assets/asphalt_rough.jpg"))
	water_mat = ShaderMaterial.new()
	water_mat.shader = preload("res://shaders/water.gdshader")
	surface_noise = FastNoiseLite.new()
	surface_noise.seed = 2026
	surface_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	surface_noise.frequency = 0.085
	surface_noise.fractal_octaves = 3
	# 1) Plan RoadGraph BEFORE sculpting terrain so town sits cleanly ON TOP of the heightmap!
	road_graph = RoadGraph.new()
	add_child(road_graph)
	road_graph.plan_layout(self)
	_sculpt_terrain_for_town()
	build_terrain()
	build_offroad_trails()
	road_graph.build_meshes()
	build_road()
	town_generator = TownGenerator.new()
	add_child(town_generator)
	town_generator.build_town(road_graph)
	build_forest()
	build_broadleaf_trees()
	build_shrubs()
	build_meadow_flora()
	build_water()
	build_water_ford()
	_init_ripple_buffer()
	place_scans()
	build_recast_navigation()
	print("[World] Physics: %s | FastNoiseLite active | Recast NavigationRegion3D baked | Off-road trails: %d | RoadGraph segs: %d | Tree colliders indexed" % [ProjectSettings.get_setting("physics/3d/physics_engine", "DEFAULT"), offroad_trails.size(), road_graph.segments.size()])

## Smoothly sculpts the heightmap terrain across the Town plateau and Exit Ramp corridor
## so ZERO terrain overhangs the town and ZERO trees/mountains float above it!
func _sculpt_terrain_for_town() -> void:
	if road_graph == null or road_graph.nodes.is_empty():
		return
	var tb: AABB = road_graph.town_bounds
	var pad_target_y: float = road_graph.town_y - 0.16
	var skirt := 38.0
	var ramp_pts := road_graph.ramp_points
	for iz in range(N):
		var wz := -EXTENT + float(iz) * STEP
		for ix in range(N):
			var wx := -EXTENT + float(ix) * STEP
			# Compute distance to Town plateau AABB
			var dx := maxf(0.0, maxf(tb.position.x - wx, wx - (tb.position.x + tb.size.x)))
			var dz := maxf(0.0, maxf(tb.position.z - wz, wz - (tb.position.z + tb.size.z)))
			var d_town := sqrt(dx * dx + dz * dz)
			var w_town := 0.0
			if d_town <= 14.0:
				w_town = 1.0
			elif d_town < 14.0 + skirt:
				var u := (d_town - 14.0) / skirt
				w_town = 0.5 * (1.0 + cos(u * PI))

			# Compute smooth corridor blend along the Highway Exit Ramp
			var w_ramp := 0.0
			var ramp_y := pad_target_y
			for r_i in range(ramp_pts.size() - 1):
				var a: Vector3 = ramp_pts[r_i]
				var b: Vector3 = ramp_pts[r_i + 1]
				var ab := Vector2(b.x - a.x, b.z - a.z)
				var ab2 := maxf(ab.length_squared(), 0.01)
				var t := clampf(Vector2(wx - a.x, wz - a.z).dot(ab) / ab2, 0.0, 1.0)
				var closest := Vector2(a.x + ab.x * t, a.z + ab.y * t)
				var d_r := Vector2(wx, wz).distance_to(closest)
				if d_r < 24.0:
					var rw := 1.0 if d_r <= 8.5 else 0.5 * (1.0 + cos(((d_r - 8.5) / 15.5) * PI))
					if rw > w_ramp:
						w_ramp = rw
						ramp_y = lerpf(a.y, b.y, t) - 0.14

			if w_town > 0.001 or w_ramp > 0.001:
				var idx := iz * N + ix
				var orig_y := heights[idx]
				var blended := orig_y
				if w_town >= w_ramp:
					blended = lerpf(orig_y, pad_target_y, w_town)
				else:
					blended = lerpf(orig_y, ramp_y, w_ramp)
				heights[idx] = blended

func check_building_collision(wx: float, wz: float, radius: float = 1.15) -> Dictionary:
	if town_generator == null:
		return {"hit": false}
	for b in town_generator.building_boxes:
		var min_x := b.position.x - radius
		var max_x := b.position.x + b.size.x + radius
		var min_z := b.position.z - radius
		var max_z := b.position.z + b.size.z + radius
		if wx >= min_x and wx <= max_x and wz >= min_z and wz <= max_z:
			var pen_l := wx - min_x
			var pen_r := max_x - wx
			var pen_t := wz - min_z
			var pen_b := max_z - wz
			var min_p := minf(minf(pen_l, pen_r), minf(pen_t, pen_b))
			var n := Vector3.LEFT
			if min_p == pen_r: n = Vector3.RIGHT
			elif min_p == pen_t: n = Vector3.FORWARD
			elif min_p == pen_b: n = Vector3.BACK
			return {"hit": true, "normal": n, "penetration": min_p + 0.04}
	return {"hit": false}

func clamp_to_world_bounds(pos: Vector3, margin: float = 28.0) -> Vector3:
	var lim := EXTENT - margin
	return Vector3(clampf(pos.x, -lim, lim), pos.y, clampf(pos.z, -lim, lim))

func h(ix:int, iz:int) -> float:
	return heights[clampi(iz,0,N-1)*N+clampi(ix,0,N-1)]

func ground_height(x:float,z:float) -> float:
	var gx = clampf((x+EXTENT)/STEP,0.0,N-1.001)
	var gz = clampf((z+EXTENT)/STEP,0.0,N-1.001)
	var ix = int(gx)
	var iz = int(gz)
	return lerpf(lerpf(h(ix,iz),h(ix+1,iz),gx-ix),lerpf(h(ix,iz+1),h(ix+1,iz+1),gx-ix),gz-iz)

func add_mesh(mesh:Mesh, material:Material, parent:Node3D = null) -> MeshInstance3D:
	var instance = MeshInstance3D.new()
	instance.mesh = mesh
	instance.material_override = material
	if parent == null: parent = self
	parent.add_child(instance)
	return instance

func build_terrain() -> void:
	for cz in range(0,N-1,CHUNK):
		for cx in range(0,N-1,CHUNK):
			var vertices = PackedVector3Array()
			var normals = PackedVector3Array()
			var uv = PackedVector2Array()
			var indices = PackedInt32Array()
			for z in range(CHUNK+1):
				for x in range(CHUNK+1):
					var ix = cx+x
					var iz = cz+z
					vertices.append(Vector3(-EXTENT+ix*STEP,h(ix,iz),-EXTENT+iz*STEP))
					normals.append(Vector3(h(ix-1,iz)-h(ix+1,iz),2*STEP,h(ix,iz-1)-h(ix,iz+1)).normalized())
					uv.append(Vector2(ix,iz))
					if x<CHUNK and z<CHUNK:
						var a = z*(CHUNK+1)+x
						indices.append_array(PackedInt32Array([a,a+1,a+CHUNK+1,a+1,a+CHUNK+2,a+CHUNK+1]))
			var arrays = []
			arrays.resize(Mesh.ARRAY_MAX)
			arrays[Mesh.ARRAY_VERTEX] = vertices
			arrays[Mesh.ARRAY_NORMAL] = normals
			arrays[Mesh.ARRAY_TEX_UV] = uv
			arrays[Mesh.ARRAY_INDEX] = indices
			var mesh = ArrayMesh.new()
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
			var inst = add_mesh(mesh,terrain_mat)
			# Terrain receives sun shadows; nearby trees and rocks cast them.
			inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

func tangent(i:int) -> Vector3:
	return (road[(i+1)%road.size()]-road[(i-1+road.size())%road.size()]).normalized()

func right(i:int) -> Vector3:
	var t = tangent(i)
	return Vector3(t.z,0,-t.x).normalized()

func make_strip(rows:Array, material:Material, with_uv:bool) -> MeshInstance3D:
	var vertices = PackedVector3Array()
	var normals = PackedVector3Array()
	var uv = PackedVector2Array()
	var indices = PackedInt32Array()
	var row_count = rows.size()
	var cols = rows[0].size()
	var total_verts = row_count * cols
	normals.resize(total_verts)
	for i in range(total_verts):
		normals[i] = Vector3.ZERO
	for i in range(row_count):
		for j in range(cols):
			vertices.append(rows[i][j])
			uv.append(Vector2(float(j)/float(cols-1),cumulative[i]/8.0))
			if i<row_count-1 and j<cols-1:
				var a = i*cols+j
				# Godot front-face winding is CW viewed from +Y: (v2 - v0) x (v1 - v0) points UP.
				indices.append_array(PackedInt32Array([a,a+1,a+cols,a+1,a+cols+1,a+cols]))
	for t in range(0, indices.size(), 3):
		var i0 = indices[t]
		var i1 = indices[t+1]
		var i2 = indices[t+2]
		var face_n = (vertices[i2] - vertices[i0]).cross(vertices[i1] - vertices[i0])
		normals[i0] += face_n
		normals[i1] += face_n
		normals[i2] += face_n
	# Blend seam normals smoothly when the strip wraps into a closed loop.
	if row_count > 1:
		var last_row_offset = (row_count - 1) * cols
		var closed = true
		for j in range(cols):
			if vertices[j].distance_squared_to(vertices[last_row_offset + j]) > 0.0001:
				closed = false
				break
		if closed:
			for j in range(cols):
				var avg = normals[j] + normals[last_row_offset + j]
				normals[j] = avg
				normals[last_row_offset + j] = avg
	for i in range(total_verts):
		var n = normals[i]
		normals[i] = n.normalized() if n.length_squared() > 1e-10 else Vector3.UP
	var arrays = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX]=vertices
	arrays[Mesh.ARRAY_NORMAL]=normals
	arrays[Mesh.ARRAY_TEX_UV]=uv
	arrays[Mesh.ARRAY_INDEX]=indices
	var mesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
	if with_uv:
		var st = SurfaceTool.new()
		st.create_from(mesh, 0)
		st.generate_tangents()
		mesh = st.commit()
	return add_mesh(mesh,material)

func build_road() -> void:
	rail_nodes.clear()
	var rows = []
	for i in range(road.size()+1):
		var k = i%road.size()
		var r = right(k)*6.2
		rows.append([road[k]-r+Vector3.UP*0.04,road[k]+r+Vector3.UP*0.04])
	make_strip(rows,road_mat,true)
	# Jolt Physics static collider matching the winding mountain road surface
	physics_road_body = StaticBody3D.new()
	physics_road_body.name = "RoadPhysicsBody"
	physics_road_body.set_meta("surface", "asphalt")
	var road_faces := PackedVector3Array()
	var n_pts := road.size()
	for i in range(n_pts):
		var a0: Vector3 = rows[i][0]
		var a1: Vector3 = rows[i][1]
		var b0: Vector3 = rows[i + 1][0]
		var b1: Vector3 = rows[i + 1][1]
		road_faces.append(a0); road_faces.append(a1); road_faces.append(b0)
		road_faces.append(a1); road_faces.append(b1); road_faces.append(b0)
	var road_shape := ConcavePolygonShape3D.new()
	road_shape.set_faces(road_faces)
	var road_col := CollisionShape3D.new()
	road_col.shape = road_shape
	physics_road_body.add_child(road_col)
	add_child(physics_road_body)
	var railmat = StandardMaterial3D.new()
	railmat.albedo_color=Color(0.43,0.47,0.50)
	railmat.metallic=0.85
	railmat.roughness=0.3
	railmat.cull_mode=BaseMaterial3D.CULL_DISABLED
	for side in [-1.0,1.0]:
		var seg_rows: Array = []
		for i in range(road.size()+1):
			var k=i%road.size()
			var r=right(k)*side
			var p=road[k]+r*6.8
			if _is_near_trailhead(p, 9.5):
				if seg_rows.size() >= 2:
					rail_nodes.append(make_strip(seg_rows,railmat,false))
				seg_rows = []
			else:
				seg_rows.append([p+Vector3.UP*0.50,p+Vector3.UP*0.64-r*0.08,p+Vector3.UP*0.78])
		if seg_rows.size() >= 2:
			rail_nodes.append(make_strip(seg_rows,railmat,false))
	var box=BoxMesh.new()
	box.size=Vector3(0.13,0.84,0.13)
	box.material=railmat
	var post_transforms: Array[Transform3D] = []
	for i in range(0,road.size(),2):
		for side in [-1.0,1.0]:
			var pp: Vector3 = road[i]+right(i)*side*6.85+Vector3.UP*0.4
			if not _is_near_trailhead(pp, 9.8):
				post_transforms.append(Transform3D(Basis.IDENTITY, pp))
	var mm=MultiMesh.new()
	mm.transform_format=MultiMesh.TRANSFORM_3D
	mm.mesh=box
	mm.instance_count=post_transforms.size()
	for idx in range(post_transforms.size()):
		mm.set_instance_transform(idx, post_transforms[idx])
	var posts=MultiMeshInstance3D.new()
	posts.multimesh=mm
	add_child(posts)
	rail_nodes.append(posts)

func make_pine_frond_texture() -> ImageTexture:
	const S := 128
	var img := Image.create(S, S, false, Image.FORMAT_RGBA8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 2026
	for y in range(S):
		var v := float(y) / float(S - 1) # 0 = trunk base, 1 = branch tip
		# Full bushy conifer bough silhouette tapering organically toward tip
		var bell := sin(clampf(v * 0.92 + 0.08, 0.0, 1.0) * PI)
		var half_w := lerpf(0.46, 0.14, pow(v, 1.15)) * (0.72 + 0.34 * bell)
		for x in range(S):
			var u := (float(x) / float(S - 1)) - 0.5
			var au := absf(u)
			var twig := 0.78 + 0.22 * sin(v * 20.0 + signf(u) * 0.7)
			var needles := 0.5 + 0.5 * sin(v * 38.0 - au * 32.0 + sin(u * 23.0) * 1.4)
			var edge := half_w * twig * (0.84 + 0.26 * needles)
			var tip_fade := 1.0 - smoothstep(0.90, 0.995, v)
			var alpha := 0.0
			if au < edge:
				var body := 1.0 - smoothstep(edge * 0.72, edge, au)
				alpha = clampf((0.68 + 0.32 * needles) * body * tip_fade, 0.0, 1.0)
			if v < 0.88 and au < 0.04:
				alpha = 1.0
			if alpha < 0.25:
				img.set_pixel(x, y, Color(0.06, 0.14, 0.06, 0.0))
			else:
				var shade := lerpf(0.68, 1.18, v * 0.55 + needles * 0.45)
				var jitter := rng.randf_range(0.93, 1.07)
				var col := Color(0.082 * shade * jitter, 0.195 * shade * jitter, 0.086 * shade * jitter, 1.0 if alpha > 0.48 else alpha)
				if au < 0.032 and v < 0.52:
					col = Color(0.14, 0.10, 0.065, 1.0)
				img.set_pixel(x, y, col)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

func tree_mesh(detail:bool, bark_mat:Material, frond_mat:Material) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	var rng := RandomNumberGenerator.new()
	rng.seed = 941

	# Surface 0: dark tapered bark trunk sunk -1.6m below origin so no tree floats on steep slopes
	var st_trunk := SurfaceTool.new()
	st_trunk.begin(Mesh.PRIMITIVE_TRIANGLES)
	var sides := 6 if detail else 5
	var base_y := -1.6
	var top_y := 12.2
	var r_bot := 0.32
	var r_top := 0.06
	for s in range(sides):
		var a0 := TAU * float(s) / float(sides)
		var a1 := TAU * float(s + 1) / float(sides)
		var p0 := Vector3(cos(a0) * r_bot, base_y, sin(a0) * r_bot)
		var p1 := Vector3(cos(a1) * r_bot, base_y, sin(a1) * r_bot)
		var p2 := Vector3(cos(a0) * r_top, top_y, sin(a0) * r_top)
		var p3 := Vector3(cos(a1) * r_top, top_y, sin(a1) * r_top)
		var n0 := Vector3(cos(a0), 0.1, sin(a0)).normalized()
		var n1 := Vector3(cos(a1), 0.1, sin(a1)).normalized()
		st_trunk.set_normal(n0); st_trunk.set_uv(Vector2(0, 0)); st_trunk.add_vertex(p0)
		st_trunk.set_normal(n1); st_trunk.set_uv(Vector2(1, 0)); st_trunk.add_vertex(p1)
		st_trunk.set_normal(n0); st_trunk.set_uv(Vector2(0, 1)); st_trunk.add_vertex(p2)
		st_trunk.set_normal(n1); st_trunk.set_uv(Vector2(1, 0)); st_trunk.add_vertex(p1)
		st_trunk.set_normal(n1); st_trunk.set_uv(Vector2(1, 1)); st_trunk.add_vertex(p3)
		st_trunk.set_normal(n0); st_trunk.set_uv(Vector2(0, 1)); st_trunk.add_vertex(p2)
	st_trunk.commit(mesh)
	mesh.surface_set_material(0, bark_mat)

	# Surface 1: lush layered drooping alpha-tested pine boughs + angled crossed cards for full volume
	var st_frond := SurfaceTool.new()
	st_frond.begin(Mesh.PRIMITIVE_TRIANGLES)
	var tiers := 9 if detail else 6
	for tier in range(tiers):
		var f := float(tier) / float(tiers - 1)
		var y := lerpf(1.4, 11.1, f)
		var bough_len := lerpf(4.0, 1.15, pow(f, 0.88)) * rng.randf_range(0.92, 1.08)
		var bough_w := lerpf(3.75, 1.25, f)
		var droop := lerpf(1.65, 0.38, f)
		var cards := 5 if detail else 4
		var yaw_off := tier * 0.94
		for j in range(cards):
			var yaw := yaw_off + TAU * float(j) / float(cards) + rng.randf_range(-0.18, 0.18)
			var fwd := Vector3(cos(yaw), 0.0, sin(yaw))
			var side := Vector3(-fwd.z, 0.0, fwd.x)
			var root_p := Vector3(0.0, y + rng.randf_range(-0.16, 0.16), 0.0) - fwd * 0.25
			var mid_p := root_p + fwd * (bough_len * 0.56) + Vector3.DOWN * (droop * 0.30)
			var tip_p := root_p + fwd * bough_len + Vector3.DOWN * droop
			var half_w := bough_w * 0.5
			var tilt := 0.32 if (j % 2 == 0) else -0.32
			var card_side := (side + Vector3.UP * tilt).normalized()
			var bl := root_p - card_side * (half_w * 0.65)
			var br := root_p + card_side * (half_w * 0.65)
			var ml := mid_p - card_side * half_w
			var mr := mid_p + card_side * half_w
			var tl := tip_p - card_side * (half_w * 0.72)
			var tr := tip_p + card_side * (half_w * 0.72)
			var n_root := (fwd * 0.48 + Vector3.UP * 0.78).normalized()
			var n_mid := (fwd * 0.72 + Vector3.UP * 0.62).normalized()
			var n_tip := (fwd * 0.85 + Vector3.UP * 0.42).normalized()
			st_frond.set_normal(n_root); st_frond.set_uv(Vector2(0.0, 0.0)); st_frond.add_vertex(bl)
			st_frond.set_normal(n_root); st_frond.set_uv(Vector2(1.0, 0.0)); st_frond.add_vertex(br)
			st_frond.set_normal(n_mid);  st_frond.set_uv(Vector2(0.0, 0.55)); st_frond.add_vertex(ml)
			st_frond.set_normal(n_root); st_frond.set_uv(Vector2(1.0, 0.0)); st_frond.add_vertex(br)
			st_frond.set_normal(n_mid);  st_frond.set_uv(Vector2(1.0, 0.55)); st_frond.add_vertex(mr)
			st_frond.set_normal(n_mid);  st_frond.set_uv(Vector2(0.0, 0.55)); st_frond.add_vertex(ml)
			st_frond.set_normal(n_mid); st_frond.set_uv(Vector2(0.0, 0.55)); st_frond.add_vertex(ml)
			st_frond.set_normal(n_mid); st_frond.set_uv(Vector2(1.0, 0.55)); st_frond.add_vertex(mr)
			st_frond.set_normal(n_tip); st_frond.set_uv(Vector2(0.0, 1.0));  st_frond.add_vertex(tl)
			st_frond.set_normal(n_mid); st_frond.set_uv(Vector2(1.0, 0.55)); st_frond.add_vertex(mr)
			st_frond.set_normal(n_tip); st_frond.set_uv(Vector2(1.0, 1.0));  st_frond.add_vertex(tr)
			st_frond.set_normal(n_tip); st_frond.set_uv(Vector2(0.0, 1.0));  st_frond.add_vertex(tl)
	# Full vertical crossed evergreen spire cards (core volume from low road angles)
	for k in range(3):
		var a := float(k) * (PI / 3.0)
		var s_vec := Vector3(cos(a), 0.0, sin(a))
		var c0 := Vector3(0.0, 2.4, 0.0) - s_vec * 2.15
		var c1 := Vector3(0.0, 2.4, 0.0) + s_vec * 2.15
		var c2 := Vector3(0.0, 13.8, 0.0) - s_vec * 0.55
		var c3 := Vector3(0.0, 13.8, 0.0) + s_vec * 0.55
		var nc0 := (s_vec * -0.5 + Vector3.UP * 0.8).normalized()
		var nc1 := (s_vec * 0.5 + Vector3.UP * 0.8).normalized()
		st_frond.set_normal(nc0); st_frond.set_uv(Vector2(0.0, 0.0)); st_frond.add_vertex(c0)
		st_frond.set_normal(nc1); st_frond.set_uv(Vector2(1.0, 0.0)); st_frond.add_vertex(c1)
		st_frond.set_normal(nc0); st_frond.set_uv(Vector2(0.0, 1.0)); st_frond.add_vertex(c2)
		st_frond.set_normal(nc1); st_frond.set_uv(Vector2(1.0, 0.0)); st_frond.add_vertex(c1)
		st_frond.set_normal(nc1); st_frond.set_uv(Vector2(1.0, 1.0)); st_frond.add_vertex(c3)
		st_frond.set_normal(nc0); st_frond.set_uv(Vector2(0.0, 1.0)); st_frond.add_vertex(c2)
	st_frond.commit(mesh)
	mesh.surface_set_material(1, frond_mat)
	return mesh

var _frond_tex: ImageTexture = null

func build_forest() -> void:
	forest_nodes.clear()
	if _frond_tex == null:
		_frond_tex = make_pine_frond_texture()
	var bark_mat := StandardMaterial3D.new()
	bark_mat.resource_name = "pine_bark"
	bark_mat.albedo_color = Color(0.16, 0.12, 0.09)
	bark_mat.roughness = 0.96
	var frond_mat := StandardMaterial3D.new()
	frond_mat.resource_name = "pine_foliage_frond"
	frond_mat.albedo_texture = _frond_tex
	frond_mat.albedo_color = Color(0.90, 0.96, 0.84)
	frond_mat.vertex_color_use_as_albedo = true
	frond_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	frond_mat.alpha_scissor_threshold = 0.36
	frond_mat.roughness = 0.92
	frond_mat.specular_mode = BaseMaterial3D.SPECULAR_SCHLICK_GGX
	frond_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var high := tree_mesh(true, bark_mat, frond_mat)
	var low := tree_mesh(false, bark_mat, frond_mat)
	var trees=JSON.parse_string(FileAccess.get_file_as_string("res://data/trees.json"))
	var rng_tree := RandomNumberGenerator.new()
	rng_tree.seed = 8081
	var cells={}
	for t in trees:
		var tx := float(t[0])
		var tz := float(t[2])
		# Keep dirt off-road trails clear so players can drive smoothly along them
		if _is_near_offroad(tx, tz, 5.2):
			continue
		# Gradual forest fade-out approaching Town Outskirts & 0 trees inside town/ramp!
		if road_graph != null:
			var dens := road_graph.get_forest_density(tx, tz)
			if dens <= 0.01 or rng_tree.randf() > dens:
				continue
		_register_tree_collider(tx, tz, 0.52 * clampf(float(t[3]), 0.7, 1.5))
		var key=Vector2i(floori(tx/64.0),floori(tz/64.0))
		if not cells.has(key):
			cells[key]=[]
		cells[key].append([tx, ground_height(tx, tz), tz, t[3], t[4]])
	for key in cells:
		for lod in range(2):
			var mm=MultiMesh.new()
			mm.transform_format=MultiMesh.TRANSFORM_3D
			mm.use_colors=true
			mm.mesh=high if lod==0 else low
			mm.instance_count=cells[key].size()
			for j in range(cells[key].size()):
				var t=cells[key][j]
				var sc_boost := float(t[3]) * rng_tree.randf_range(0.98, 1.38)
				var basis=Basis(Vector3.UP,t[4]).scaled(Vector3(sc_boost,sc_boost * rng_tree.randf_range(0.95, 1.18),sc_boost))
				mm.set_instance_transform(j,Transform3D(basis,Vector3(t[0],t[1]-0.30,t[2])))
				var tone := rng_tree.randf_range(0.76, 1.16)
				mm.set_instance_color(j, Color(tone * rng_tree.randf_range(0.90, 1.04), tone, tone * rng_tree.randf_range(0.88, 1.08), 1.0))
			var inst=MultiMeshInstance3D.new()
			inst.multimesh=mm
			if lod==0:
				inst.visibility_range_end=115.0
				inst.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_ON
			else:
				inst.visibility_range_begin=115.0
				inst.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			add_child(inst)
			forest_nodes.append(inst)

func build_shrubs() -> void:
	if _frond_tex == null:
		_frond_tex = make_pine_frond_texture()
	var shrub_mat := StandardMaterial3D.new()
	shrub_mat.resource_name = "alpine_fern_foliage"
	shrub_mat.albedo_texture = _frond_tex
	shrub_mat.albedo_color = Color(0.68, 0.85, 0.56)
	shrub_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	shrub_mat.alpha_scissor_threshold = 0.40
	shrub_mat.roughness = 0.94
	shrub_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for j in range(6):
		var a := TAU * float(j) / 6.0
		var fwd := Vector3(cos(a), 0.0, sin(a))
		var side := Vector3(-fwd.z, 0.0, fwd.x) * 0.65
		var p0 := -side * 0.55
		var p1 := side * 0.55
		var p2 := fwd * 1.45 + Vector3.UP * 0.82 - side * 0.85
		var p3 := fwd * 1.45 + Vector3.UP * 0.82 + side * 0.85
		var n := (fwd * 0.4 + Vector3.UP * 0.9).normalized()
		st.set_normal(n); st.set_uv(Vector2(0, 0)); st.add_vertex(p0)
		st.set_normal(n); st.set_uv(Vector2(1, 0)); st.add_vertex(p1)
		st.set_normal(n); st.set_uv(Vector2(0, 1)); st.add_vertex(p2)
		st.set_normal(n); st.set_uv(Vector2(1, 0)); st.add_vertex(p1)
		st.set_normal(n); st.set_uv(Vector2(1, 1)); st.add_vertex(p3)
		st.set_normal(n); st.set_uv(Vector2(0, 1)); st.add_vertex(p2)
	var mesh := st.commit()
	mesh.surface_set_material(0, shrub_mat)
	var transforms: Array[Transform3D] = []
	var rng := RandomNumberGenerator.new()
	rng.seed = 4421
	for i in range(road.size()):
		for side in [-1.0, 1.0]:
			var lat := float(side) * rng.randf_range(8.2, 22.0)
			var p := road[i] + right(i) * lat
			var gy := ground_height(p.x, p.z)
			var sc := rng.randf_range(0.85, 1.85)
			var basis := Basis(Vector3.UP, rng.randf_range(0.0, TAU)).scaled(Vector3(sc, sc * rng.randf_range(0.75, 1.2), sc))
			transforms.append(Transform3D(basis, Vector3(p.x, gy - 0.16, p.z)))
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = transforms.size()
	for idx in range(transforms.size()):
		mm.set_instance_transform(idx, transforms[idx])
	var inst := MultiMeshInstance3D.new()
	inst.name = "AlpineShrubs"
	inst.multimesh = mm
	inst.visibility_range_end = 95.0
	inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(inst)
	forest_nodes.append(inst)

func build_water() -> void:
	var plane=PlaneMesh.new()
	plane.size=Vector2(1,1)
	plane.material=water_mat
	var mm=MultiMesh.new()
	mm.transform_format=MultiMesh.TRANSFORM_3D
	mm.mesh=plane
	var transforms: Array[Transform3D]=[]
	var rng=RandomNumberGenerator.new()
	rng.seed=147
	for i in range(0,road.size(),2):
		var p=road[i]+right(i)*rng.randf_range(-3.2,3.2)+Vector3.UP*0.068
		var sx := rng.randf_range(2.6,4.8)
		var sz := rng.randf_range(3.8,7.6)
		var basis=Basis(Vector3.UP,atan2(tangent(i).x,tangent(i).z)).scaled_local(Vector3(sx,1,sz))
		transforms.append(Transform3D(basis,p))
		puddle_positions.append(Vector4(p.x, p.z, sx * 0.42, sz * 0.42))
	mm.instance_count=transforms.size()
	for i in range(transforms.size()):
		mm.set_instance_transform(i,transforms[i])
	var inst=MultiMeshInstance3D.new()
	inst.multimesh=mm
	inst.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(inst)

func place_scans() -> void:
	scan_nodes.clear()
	# Normalize imported scan bounds to physical heights.
	var assets=[
		["res://assets/fir_hero.glb",13.0,3,-1.0,16.0],
		["res://assets/fir_hero.glb",12.0,19,1.0,17.0],
		["res://assets/rock_face_01/rock_face_01_1k.gltf",9.0,9,-1.0,25.0],
		["res://assets/rock_face_01/rock_face_01_1k.gltf",12.0,52,1.0,28.0],
		["res://assets/rock_moss_set_01/rock_moss_set_01_1k.gltf",1.7,2,1.0,12.0],
		["res://assets/rock_moss_set_01/rock_moss_set_01_1k.gltf",1.9,24,-1.0,12.0]
	]
	for item in assets:
		var packed=load(item[0]) as PackedScene
		if packed==null:
			continue
		var node=packed.instantiate() as Node3D
		add_child(node)
		var bounds=scene_bounds(node)
		var scale_factor=item[1]/maxf(bounds.size.y,0.01)
		node.scale=Vector3.ONE*scale_factor
		var i=int(item[2])
		var p=road[i]+right(i)*float(item[3])*float(item[4])
		node.position=Vector3(p.x,ground_height(p.x,p.z)-bounds.position.y*scale_factor-0.55,p.z)
		node.rotation.y=i*0.71
		for mi in node.find_children("*", "MeshInstance3D", true, false):
			mi.visibility_range_end = 135.0
		scan_nodes.append(node)

func scene_bounds(node:Node3D) -> AABB:
	var result=AABB()
	var found=false
	for child in node.find_children("*","MeshInstance3D",true,false):
		var box=child.global_transform*child.get_aabb()
		result=box if not found else result.merge(box)
		found=true
	return result

func sample_road(distance:float) -> Dictionary:
	var d=fposmod(distance,road_length)
	var lo=0
	var hi=road.size()
	while lo+1<hi:
		var mid=(lo+hi)/2
		if cumulative[mid]<=d:
			lo=mid
		else:
			hi=mid
	var next=(lo+1)%road.size()
	var u=(d-cumulative[lo])/maxf(cumulative[lo+1]-cumulative[lo],0.001)
	var dir=(road[next]-road[lo]).normalized()
	return {"pos":road[lo].lerp(road[next],u),"dir":dir,"right":Vector3(dir.z,0,-dir.x).normalized()}

func build_recast_navigation() -> void:
	# Recast/Detour-backed NavigationRegion3D built directly from the winding road strip
	nav_region = NavigationRegion3D.new()
	nav_region.name = "RoadRecastNavRegion"
	var nav_mesh := NavigationMesh.new()
	nav_mesh.cell_size = 0.5
	nav_mesh.cell_height = 0.25
	nav_mesh.agent_radius = 1.0
	nav_mesh.agent_height = 1.5
	nav_mesh.agent_max_slope = 35.0
	var verts := PackedVector3Array()
	var polys: Array = []
	var n_pts := road.size()
	for i in range(n_pts):
		var r := right(i) * 5.6
		verts.append(road[i] - r + Vector3.UP * 0.08)
		verts.append(road[i] + r + Vector3.UP * 0.08)
	nav_mesh.vertices = verts
	for i in range(n_pts):
		var next_i := (i + 1) % n_pts
		var i0 := i * 2
		var i1 := i * 2 + 1
		var i2 := next_i * 2 + 1
		var i3 := next_i * 2
		nav_mesh.add_polygon(PackedInt32Array([i0, i1, i2, i3]))
	nav_region.navigation_mesh = nav_mesh
	add_child(nav_region)

func sample_road_bump(wx: float, wz: float) -> float:
	if surface_noise == null:
		return 0.0
	return surface_noise.get_noise_2d(wx, wz) * 0.032

func find_closest_road(world_pos: Vector3) -> Dictionary:
	var n_pts := road.size()
	if n_pts == 0:
		return {"pos": world_pos, "dir": Vector3.FORWARD, "right": Vector3.RIGHT, "lateral": 0.0, "dist": 0.0, "index": 0}
	var start_idx := _road_hint_idx % n_pts
	var best_idx := start_idx
	var best_t := 0.0
	var best_d2 := 1e18
	var best_pos := road[start_idx]
	# Evaluate true point-to-SEGMENT distance across local window so curves never trap the car at vertices
	for offset in range(-20, 21):
		var idx := (start_idx + offset + n_pts) % n_pts
		var next_idx := (idx + 1) % n_pts
		var a := road[idx]
		var b := road[next_idx]
		var abx := b.x - a.x
		var abz := b.z - a.z
		var ab_len2 := maxf(abx * abx + abz * abz, 0.0001)
		var t := clampf(((world_pos.x - a.x) * abx + (world_pos.z - a.z) * abz) / ab_len2, 0.0, 1.0)
		var px := a.x + abx * t
		var pz := a.z + abz * t
		var dx := world_pos.x - px
		var dz := world_pos.z - pz
		var d2 := dx * dx + dz * dz
		if d2 < best_d2:
			best_d2 = d2
			best_idx = idx
			best_t = t
			best_pos = a.lerp(b, t)
	if best_d2 > 400.0:
		for idx in range(n_pts):
			var next_idx := (idx + 1) % n_pts
			var a := road[idx]
			var b := road[next_idx]
			var abx := b.x - a.x
			var abz := b.z - a.z
			var ab_len2 := maxf(abx * abx + abz * abz, 0.0001)
			var t := clampf(((world_pos.x - a.x) * abx + (world_pos.z - a.z) * abz) / ab_len2, 0.0, 1.0)
			var px := a.x + abx * t
			var pz := a.z + abz * t
			var dx := world_pos.x - px
			var dz := world_pos.z - pz
			var d2 := dx * dx + dz * dz
			if d2 < best_d2:
				best_d2 = d2
				best_idx = idx
				best_t = t
				best_pos = a.lerp(b, t)
	_road_hint_idx = best_idx
	var next_i := (best_idx + 1) % n_pts
	# Smoothly interpolate vertex tangents & right vectors so normals never snap across segment joints
	var t0 := tangent(best_idx)
	var t1 := tangent(next_i)
	var c_dir := t0.lerp(t1, best_t).normalized()
	var c_right := Vector3(c_dir.z, 0.0, -c_dir.x).normalized()
	var c_lat := (world_pos - best_pos).dot(c_right)
	var c_dist := lerpf(cumulative[best_idx], cumulative[best_idx + 1], best_t)
	return {"pos": best_pos, "dir": c_dir, "right": c_right, "lateral": c_lat, "dist": c_dist, "index": best_idx}

func build_offroad_trails() -> void:
	offroad_trails.clear()
	offroad_points.clear()
	trailhead_openings.clear()
	tree_grid.clear()
	dirt_mat = StandardMaterial3D.new()
	dirt_mat.albedo_texture = preload("res://assets/forest_diff.jpg")
	dirt_mat.normal_enabled = true
	dirt_mat.normal_texture = preload("res://assets/forest_nor.jpg")
	dirt_mat.normal_scale = 1.25
	dirt_mat.albedo_color = Color(0.58, 0.44, 0.30)
	dirt_mat.roughness = 0.94
	dirt_mat.cull_mode = BaseMaterial3D.CULL_DISABLED

	var post_mat := StandardMaterial3D.new()
	post_mat.albedo_color = Color(0.85, 0.56, 0.16)
	post_mat.roughness = 0.65
	var post_mesh := BoxMesh.new()
	post_mesh.size = Vector3(0.22, 1.15, 0.22)
	post_mesh.material = post_mat

	# 3 wide branching off-road dirt loops: [start_idx, end_idx, side (-1=driver right, +1=driver left), max_offset_m]
	var specs := [
		[6, 20, -1.0, 26.0],
		[28, 44, 1.0, 30.0],
		[52, 68, -1.0, 28.0],
	]
	var n_pts := road.size()
	if n_pts < 20:
		return
	for sp in specs:
		var i0: int = int(sp[0]) % n_pts
		var i1: int = int(sp[1]) % n_pts
		var side: float = float(sp[2])
		var max_off: float = float(sp[3])
		var trail: Array[Vector3] = []
		var count := (i1 - i0 + n_pts) % n_pts
		var steps := count * 3
		for s in range(steps + 1):
			var u := float(s) / float(steps)
			var f_idx := float(i0) + u * float(count)
			var ia := int(floor(f_idx)) % n_pts
			var ib := (ia + 1) % n_pts
			var frac: float = f_idx - floorf(f_idx)
			var base_p := road[ia].lerp(road[ib], frac)
			var r_vec := right(ia).lerp(right(ib), frac).normalized()
			var bulge := sin(u * PI)
			var wobble := sin(u * TAU * 1.5) * 4.5 * bulge
			var lat := side * (6.2 + bulge * max_off + wobble)
			var p := base_p + r_vec * lat
			var rut_bump := surface_noise.get_noise_2d(p.x * 1.4, p.z * 1.4) * 0.22 * bulge if surface_noise != null else 0.0
			p.y = ground_height(p.x, p.z) + 0.09 + rut_bump
			if u < 0.08 or u > 0.92:
				var blend := clampf(minf(u, 1.0 - u) / 0.08, 0.0, 1.0)
				p.y = lerpf(base_p.y + 0.055, p.y, blend)
			trail.append(p)
			offroad_points.append(p)
		offroad_trails.append(trail)
		# Record BOTH ends so build_road() removes guardrails cleanly at every entrance & exit!
		trailhead_openings.append(trail[0])
		trailhead_openings.append(trail[trail.size() - 1])
		_build_trail_strip(trail, 3.8)
		# Add amber trailhead marker posts at start & end so players spot every dirt path
		for end_pt in [trail[1], trail[trail.size() - 2]]:
			var marker := MeshInstance3D.new()
			marker.mesh = post_mesh
			marker.position = end_pt + Vector3.UP * 0.52
			add_child(marker)

func _build_trail_strip(pts: Array[Vector3], half_w: float) -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var v_coord := 0.0
	for i in range(pts.size() - 1):
		var p0 := pts[i]
		var p1 := pts[i + 1]
		var d := (p1 - p0).normalized()
		var r := Vector3(d.z, 0.0, -d.x).normalized() * half_w
		var l0 := p0 - r; l0.y = ground_height(l0.x, l0.z) + 0.08
		var r0 := p0 + r; r0.y = ground_height(r0.x, r0.z) + 0.08
		var l1 := p1 - r; l1.y = ground_height(l1.x, l1.z) + 0.08
		var r1 := p1 + r; r1.y = ground_height(r1.x, r1.z) + 0.08
		var v_next := v_coord + p0.distance_to(p1) * 0.22
		st.set_normal(Vector3.UP); st.set_uv(Vector2(0, v_coord)); st.add_vertex(l0)
		st.set_normal(Vector3.UP); st.set_uv(Vector2(1, v_coord)); st.add_vertex(r0)
		st.set_normal(Vector3.UP); st.set_uv(Vector2(0, v_next)); st.add_vertex(l1)
		st.set_normal(Vector3.UP); st.set_uv(Vector2(1, v_coord)); st.add_vertex(r0)
		st.set_normal(Vector3.UP); st.set_uv(Vector2(1, v_next)); st.add_vertex(r1)
		st.set_normal(Vector3.UP); st.set_uv(Vector2(0, v_next)); st.add_vertex(l1)
		v_coord = v_next
	var mesh := st.commit()
	var inst := add_mesh(mesh, dirt_mat)
	inst.name = "OffroadDirtTrail"
	inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

func _is_near_offroad(wx: float, wz: float, radius: float) -> bool:
	var r2 := radius * radius
	for p in offroad_points:
		var dx := wx - p.x
		var dz := wz - p.z
		if dx * dx + dz * dz <= r2:
			return true
	return false

func get_surface_info(world_pos: Vector3, highway_lat: float) -> Dictionary:
	# 1) River/ford water crossing takes priority on off-road trails
	if get_water_depth_at(world_pos) > 0.02:
		var wst := SurfaceType.get_preset("water")
		return {"name": wst.display_name, "id": wst.id, "grip": wst.grip_coeff, "bump": wst.bump_mult, "foot_drag": wst.foot_drag, "footprints": false, "tire_tracks": false}
	# 2) RoadGraph town / exit ramp surfaces
	if road_graph != null:
		var rg_hit: Dictionary = road_graph.sample_road_height(world_pos)
		if bool(rg_hit.get("hit", false)):
			var sid := str(rg_hit.get("surface", "asphalt"))
			var rst := SurfaceType.get_preset(sid)
			return {"name": rst.display_name, "id": rst.id, "grip": rst.grip_coeff, "bump": rst.bump_mult, "foot_drag": rst.foot_drag, "footprints": false, "tire_tracks": false}
	# 3) Mountain Highway asphalt
	if absf(highway_lat) <= 6.2:
		var ast := SurfaceType.get_preset("asphalt")
		return {"name": ast.display_name, "id": ast.id, "grip": ast.grip_coeff, "bump": ast.bump_mult, "foot_drag": ast.foot_drag, "footprints": false, "tire_tracks": false}
	# 4) Explicit mud / sand / rock patches along off-road trails
	for mp in mud_patches:
		if Vector2(world_pos.x - mp.x, world_pos.z - mp.y).length() <= mp.z:
			var mst := SurfaceType.get_preset("mud")
			return {"name": mst.display_name, "id": mst.id, "grip": mst.grip_coeff, "bump": mst.bump_mult, "foot_drag": mst.foot_drag, "footprints": true, "tire_tracks": true}
	for sp in sand_patches:
		if Vector2(world_pos.x - sp.x, world_pos.z - sp.y).length() <= sp.z:
			var sst := SurfaceType.get_preset("sand")
			return {"name": sst.display_name, "id": sst.id, "grip": sst.grip_coeff, "bump": sst.bump_mult, "foot_drag": sst.foot_drag, "footprints": true, "tire_tracks": true}
	for rp in rock_patches:
		if Vector2(world_pos.x - rp.x, world_pos.z - rp.y).length() <= rp.z:
			var rkst := SurfaceType.get_preset("rock")
			return {"name": rkst.display_name, "id": rkst.id, "grip": rkst.grip_coeff, "bump": rkst.bump_mult, "foot_drag": rkst.foot_drag, "footprints": false, "tire_tracks": false}
	if _is_near_offroad(world_pos.x, world_pos.z, 4.4):
		var dst := SurfaceType.get_preset("dirt")
		return {"name": dst.display_name, "id": dst.id, "grip": dst.grip_coeff, "bump": dst.bump_mult, "foot_drag": dst.foot_drag, "footprints": true, "tire_tracks": true}
	var ost := SurfaceType.get_preset("dirt")
	return {"name": "Off-Road", "id": "dirt", "grip": 0.68, "bump": 3.4, "foot_drag": ost.foot_drag, "footprints": true, "tire_tracks": true}

func get_current_zone(world_pos: Vector3, highway_lat: float) -> String:
	if get_water_depth_at(world_pos) > 0.02:
		return "Water Ford"
	if road_graph != null:
		var rg_hit: Dictionary = road_graph.sample_road_height(world_pos)
		if bool(rg_hit.get("hit", false)):
			return str(rg_hit.get("zone", "Town Outskirts"))
	if absf(highway_lat) <= 7.2:
		return "Mountain Highway"
	return "Off-Road Trail"

func get_water_depth_at(world_pos: Vector3) -> float:
	if ford_radius <= 0.1:
		return 0.0
	var d := Vector2(world_pos.x - ford_pos.x, world_pos.z - ford_pos.z).length()
	if d >= ford_radius:
		return 0.0
	var profile := clampf(1.0 - (d / ford_radius), 0.0, 1.0)
	return ford_depth_m * sqrt(profile)

func _init_ripple_buffer() -> void:
	_ripple_buf.clear()
	for _i in range(16):
		_ripple_buf.append(Vector4(0.0, 0.0, -999.0, 0.0))
	if water_mat != null:
		water_mat.set_shader_parameter("ripple_buf", _ripple_buf)
		water_mat.set_shader_parameter("ripple_time", 0.0)

## Shared ring-buffer ripple trigger called by both vehicle wheels and player footsteps.
func add_ripple(world_pos: Vector3, amplitude: float = 0.85) -> void:
	if _ripple_buf.is_empty():
		_init_ripple_buffer()
	_ripple_buf[_ripple_idx] = Vector4(world_pos.x, world_pos.z, _ripple_time, clampf(amplitude, 0.05, 1.6))
	_ripple_idx = (_ripple_idx + 1) % 16
	if water_mat != null:
		water_mat.set_shader_parameter("ripple_buf", _ripple_buf)

func tick_ripples(dt: float) -> void:
	_ripple_time += dt
	if water_mat != null:
		water_mat.set_shader_parameter("ripple_time", _ripple_time)

func build_water_ford() -> void:
	mud_patches.clear()
	sand_patches.clear()
	rock_patches.clear()
	if offroad_trails.is_empty():
		return
	var t0: Array = offroad_trails[0]
	var mid_idx := int(t0.size() * 0.5)
	ford_pos = t0[mid_idx]
	var gy := ground_height(ford_pos.x, ford_pos.z)
	ford_pos.y = gy + 0.14

	# Visual ford water plane sharing the ring-buffer water_ripples shader
	var ford_mesh := PlaneMesh.new()
	ford_mesh.size = Vector2(ford_radius * 2.1, ford_radius * 2.1)
	ford_mesh.subdivide_width = 8
	ford_mesh.subdivide_depth = 8
	ford_mesh.material = water_mat
	var ford_inst := MeshInstance3D.new()
	ford_inst.name = "OffroadWaterFord"
	ford_inst.mesh = ford_mesh
	ford_inst.position = ford_pos
	ford_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(ford_inst)

	# Area3D trigger volume with depth & surface metadata
	ford_area = Area3D.new()
	ford_area.name = "WaterFordTrigger"
	ford_area.set_meta("surface", "water")
	ford_area.set_meta("depth", ford_depth_m)
	var cs := CollisionShape3D.new()
	var cyl := CylinderShape3D.new()
	cyl.radius = ford_radius
	cyl.height = 1.6
	cs.shape = cyl
	ford_area.add_child(cs)
	ford_area.position = ford_pos
	add_child(ford_area)

	# Populate explicit Mud, Sand, and Rock patches across the 3 off-road loops
	for ti in range(offroad_trails.size()):
		var tr: Array = offroad_trails[ti]
		if tr.size() < 6:
			continue
		var p_mud: Vector3 = tr[int(tr.size() * 0.30)]
		var p_rock: Vector3 = tr[int(tr.size() * 0.72)]
		mud_patches.append(Vector3(p_mud.x, p_mud.z, 6.2))
		rock_patches.append(Vector3(p_rock.x, p_rock.z, 5.5))
		if ti == 1:
			var p_sand: Vector3 = tr[int(tr.size() * 0.50)]
			sand_patches.append(Vector3(p_sand.x, p_sand.z, 7.0))

func is_point_in_puddle(wx: float, wz: float) -> bool:
	for pd in puddle_positions:
		var dx := (wx - pd.x) / maxf(pd.z, 0.2)
		var dz := (wz - pd.y) / maxf(pd.w, 0.2)
		if dx * dx + dz * dz <= 1.0:
			return true
	return false

func ground_normal_at(wx: float, wz: float) -> Vector3:
	var eps := 1.2
	var hl := ground_height(wx - eps, wz)
	var hr := ground_height(wx + eps, wz)
	var hd := ground_height(wx, wz - eps)
	var hu := ground_height(wx, wz + eps)
	return Vector3(hl - hr, 2.0 * eps, hd - hu).normalized()

func _is_near_trailhead(p: Vector3, radius: float) -> bool:
	var r2 := radius * radius
	for th in trailhead_openings:
		var dx := p.x - th.x
		var dz := p.z - th.z
		if dx * dx + dz * dz <= r2:
			return true
	return false

func _register_tree_collider(tx: float, tz: float, tr: float) -> void:
	var cell := Vector2i(floori(tx / 12.0), floori(tz / 12.0))
	if not tree_grid.has(cell):
		tree_grid[cell] = []
	tree_grid[cell].append(Vector3(tx, tz, tr))

func check_tree_collision(wx: float, wz: float, car_radius: float = 1.15) -> Dictionary:
	var cx := floori(wx / 12.0)
	var cz := floori(wz / 12.0)
	for dx in range(-1, 2):
		for dz in range(-1, 2):
			var key := Vector2i(cx + dx, cz + dz)
			if not tree_grid.has(key):
				continue
			for tc_var in tree_grid[key]:
				var tc: Vector3 = tc_var
				var vx := wx - tc.x
				var vz := wz - tc.y
				var min_d := car_radius + tc.z
				var d2 := vx * vx + vz * vz
				if d2 < min_d * min_d:
					var d := maxf(sqrt(d2), 0.001)
					return {"hit": true, "pos": Vector3(tc.x, 0.0, tc.y), "normal": Vector3(vx / d, 0.0, vz / d), "penetration": min_d - d}
	return {"hit": false}

func build_broadleaf_trees() -> void:
	# Golden-autumn & olive alpine birch/aspen trees for rich forest variety
	var bark_mat := StandardMaterial3D.new()
	bark_mat.albedo_color = Color(0.76, 0.72, 0.66) # pale birch bark
	bark_mat.roughness = 0.92
	var leaf_mat := StandardMaterial3D.new()
	if _frond_tex == null:
		_frond_tex = make_pine_frond_texture()
	leaf_mat.albedo_texture = _frond_tex
	leaf_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	leaf_mat.alpha_scissor_threshold = 0.34
	leaf_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	leaf_mat.vertex_color_use_as_albedo = true
	leaf_mat.albedo_color = Color(1.0, 1.0, 1.0)
	leaf_mat.roughness = 0.90

	var trunk := CylinderMesh.new()
	trunk.top_radius = 0.14; trunk.bottom_radius = 0.24; trunk.height = 6.2; trunk.radial_segments = 6
	trunk.material = bark_mat
	# Organic multi-card crossed leafy canopy (NO smooth white spheres!)
	var st_c := SurfaceTool.new()
	st_c.begin(Mesh.PRIMITIVE_TRIANGLES)
	for k in range(5):
		var yaw := float(k) * (PI / 5.0)
		var tilt := 0.22 if k % 2 == 0 else -0.22
		var sv := Vector3(cos(yaw), 0.0, sin(yaw)) * 2.55
		var up := Vector3(-sv.z * 0.12 * tilt, 2.35, sv.x * 0.12 * tilt)
		var c0 := -sv - up * 0.85
		var c1 := sv - up * 0.85
		var c2 := -sv + up * 1.15
		var c3 := sv + up * 1.15
		var n := Vector3(0.0, 0.75, 0.25).normalized()
		st_c.set_normal(n); st_c.set_uv(Vector2(0, 0)); st_c.add_vertex(c0)
		st_c.set_normal(n); st_c.set_uv(Vector2(1, 0)); st_c.add_vertex(c1)
		st_c.set_normal(n); st_c.set_uv(Vector2(0, 1)); st_c.add_vertex(c2)
		st_c.set_normal(n); st_c.set_uv(Vector2(1, 0)); st_c.add_vertex(c1)
		st_c.set_normal(n); st_c.set_uv(Vector2(1, 1)); st_c.add_vertex(c3)
		st_c.set_normal(n); st_c.set_uv(Vector2(0, 1)); st_c.add_vertex(c2)
	var canopy := st_c.commit()
	canopy.surface_set_material(0, leaf_mat)

	var rng := RandomNumberGenerator.new()
	rng.seed = 3307
	var trunk_xfs: Array[Transform3D] = []
	var canopy_xfs: Array[Transform3D] = []
	var canopy_cols: Array[Color] = []
	var palette := [Color(0.84, 0.64, 0.18), Color(0.76, 0.44, 0.16), Color(0.36, 0.56, 0.20), Color(0.52, 0.62, 0.22)]
	for i in range(road.size()):
		if i % 2 != 0: continue
		for side in [-1.0, 1.0]:
			var lat: float = float(side) * rng.randf_range(12.5, 34.0)
			var p: Vector3 = road[i] + right(i) * lat
			if _is_near_offroad(p.x, p.z, 5.8) or absf(find_closest_road(p).lateral) < 10.5:
				continue
			if road_graph != null:
				var b_dens := road_graph.get_forest_density(p.x, p.z)
				if b_dens <= 0.01 or rng.randf() > b_dens:
					continue
			var gy := ground_height(p.x, p.z)
			if gy > 46.0: continue
			var sc := rng.randf_range(0.85, 1.45)
			trunk_xfs.append(Transform3D(Basis(Vector3.UP, rng.randf_range(0, TAU)).scaled(Vector3(sc, sc, sc)), Vector3(p.x, gy + 2.6 * sc, p.z)))
			canopy_xfs.append(Transform3D(Basis(Vector3.UP, rng.randf_range(0, TAU)).scaled(Vector3(sc * 1.15, sc * 0.95, sc * 1.15)), Vector3(p.x, gy + 6.4 * sc, p.z)))
			canopy_cols.append(palette[rng.randi() % palette.size()])
			_register_tree_collider(p.x, p.z, 0.42 * sc)
	if trunk_xfs.is_empty(): return
	var mm_t := MultiMesh.new(); mm_t.transform_format = MultiMesh.TRANSFORM_3D; mm_t.mesh = trunk; mm_t.instance_count = trunk_xfs.size()
	var mm_c := MultiMesh.new(); mm_c.transform_format = MultiMesh.TRANSFORM_3D; mm_c.use_colors = true; mm_c.mesh = canopy; mm_c.instance_count = canopy_xfs.size()
	for j in range(trunk_xfs.size()):
		mm_t.set_instance_transform(j, trunk_xfs[j])
		mm_c.set_instance_transform(j, canopy_xfs[j])
		mm_c.set_instance_color(j, canopy_cols[j])
	var it := MultiMeshInstance3D.new(); it.multimesh = mm_t; it.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON; it.visibility_range_end = 155.0; add_child(it)
	var ic := MultiMeshInstance3D.new(); ic.multimesh = mm_c; ic.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON; ic.visibility_range_end = 175.0; add_child(ic)

func build_meadow_flora() -> void:
	# Wild grass tufts & colorful alpine wildflowers lining roadsides & dirt trails
	var grass_mat := StandardMaterial3D.new()
	grass_mat.albedo_color = Color(0.28, 0.50, 0.18)
	grass_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	grass_mat.roughness = 0.92
	var grass_blade := QuadMesh.new()
	grass_blade.size = Vector2(0.45, 0.55)
	grass_blade.material = grass_mat

	var flower_mat := StandardMaterial3D.new()
	flower_mat.vertex_color_use_as_albedo = true
	flower_mat.albedo_color = Color(1.0, 1.0, 1.0)
	flower_mat.roughness = 0.85
	var flower_mesh := SphereMesh.new()
	flower_mesh.radius = 0.14; flower_mesh.height = 0.18; flower_mesh.radial_segments = 6; flower_mesh.rings = 3
	flower_mesh.material = flower_mat

	var rng := RandomNumberGenerator.new()
	rng.seed = 6109
	var g_xfs: Array[Transform3D] = []
	var f_xfs: Array[Transform3D] = []
	var f_cols: Array[Color] = []
	var f_pal := [Color(0.98, 0.82, 0.18), Color(0.66, 0.42, 0.92), Color(0.96, 0.96, 0.98), Color(0.95, 0.42, 0.55)]
	for i in range(road.size()):
		for side in [-1.0, 1.0]:
			for _k in range(5):
				var p: Vector3 = road[i] + right(i) * float(side) * rng.randf_range(7.2, 24.0)
				if _is_near_offroad(p.x, p.z, 3.6): continue
				var gy := ground_height(p.x, p.z)
				var sc := rng.randf_range(0.75, 1.55)
				g_xfs.append(Transform3D(Basis(Vector3.UP, rng.randf_range(0, TAU)).scaled(Vector3(sc, sc, sc)), Vector3(p.x, gy + 0.22 * sc, p.z)))
				if rng.randf() < 0.34:
					f_xfs.append(Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * rng.randf_range(0.85, 1.45)), Vector3(p.x + rng.randf_range(-0.35, 0.35), gy + 0.42, p.z + rng.randf_range(-0.35, 0.35))))
					f_cols.append(f_pal[rng.randi() % f_pal.size()])
	if not g_xfs.is_empty():
		var mmg := MultiMesh.new(); mmg.transform_format = MultiMesh.TRANSFORM_3D; mmg.mesh = grass_blade; mmg.instance_count = g_xfs.size()
		for j in range(g_xfs.size()): mmg.set_instance_transform(j, g_xfs[j])
		var ig := MultiMeshInstance3D.new(); ig.multimesh = mmg; ig.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF; ig.visibility_range_end = 90.0; add_child(ig)
	if not f_xfs.is_empty():
		var mmf := MultiMesh.new(); mmf.transform_format = MultiMesh.TRANSFORM_3D; mmf.use_colors = true; mmf.mesh = flower_mesh; mmf.instance_count = f_xfs.size()
		for j in range(f_xfs.size()):
			mmf.set_instance_transform(j, f_xfs[j])
			mmf.set_instance_color(j, f_cols[j])
		var ifl := MultiMeshInstance3D.new(); ifl.multimesh = mmf; ifl.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF; ifl.visibility_range_end = 85.0; add_child(ifl)

