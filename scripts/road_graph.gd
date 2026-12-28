class_name RoadGraph
extends Node3D
## Node-based RoadGraph connecting Mountain Highway -> Exit Ramp -> Town Outskirts -> Midtown -> Downtown grid.
## Supports distance visibility streaming, surface metadata tagging, and MultiMesh props.
## Guardrails are generated ONLY on elevated ramps (never on dirt trails or town sidewalks).

class RoadNodeData:
	var id: int
	var pos: Vector3
	var tangent: Vector3
	var width: float
	var surface_id: String
	var zone: String
	func _init(p_id: int, p_pos: Vector3, p_tan: Vector3, p_w: float, p_surf: String, p_zone: String) -> void:
		id = p_id
		pos = p_pos
		tangent = p_tan.normalized()
		width = p_w
		surface_id = p_surf
		zone = p_zone

class RoadSegmentData:
	var a: RoadNodeData
	var b: RoadNodeData
	var width: float
	var surface_id: String
	var zone: String
	var has_guardrails: bool
	var has_sidewalks: bool
	var center: Vector3
	func _init(p_a: RoadNodeData, p_b: RoadNodeData, p_rails: bool, p_sw: bool) -> void:
		a = p_a
		b = p_b
		width = (p_a.width + p_b.width) * 0.5
		surface_id = p_a.surface_id
		zone = p_a.zone
		has_guardrails = p_rails
		has_sidewalks = p_sw
		center = (p_a.pos + p_b.pos) * 0.5

var nodes: Array[RoadNodeData] = []
var segments: Array[RoadSegmentData] = []
var intersections: Array[Vector3] = []
var building_lots: Array[Dictionary] = []
var streetlight_positions: Array[Vector3] = []
var town_center: Vector3 = Vector3.ZERO
var town_bounds: AABB = AABB()
var town_y: float = 0.0
var ramp_points: Array[Vector3] = []
var ramp_anchor: Vector3 = Vector3.ZERO
var ramp_dir_x: Vector3 = Vector3.RIGHT
var ramp_dir_z: Vector3 = Vector3.FORWARD
var _asphalt_mat: StandardMaterial3D
var _sidewalk_mat: StandardMaterial3D
var _line_mat: StandardMaterial3D
var _rail_mat: StandardMaterial3D

## Phase 1: Plan nodes, ramp, grid, and BuildingLots BEFORE terrain is sculpted & trees are placed.
func plan_layout(world) -> void:
	name = "RoadGraph"
	nodes.clear()
	segments.clear()
	intersections.clear()
	building_lots.clear()
	streetlight_positions.clear()
	ramp_points.clear()

	if world == null or world.road.size() < 20:
		return

	var exit_idx: int = 12 % world.road.size()
	var anchor: Vector3 = world.road[exit_idx]
	var anchor_tan: Vector3 = world.tangent(exit_idx)
	var anchor_right: Vector3 = world.right(exit_idx)
	var outward := anchor_right
	var probe := anchor + outward * 120.0
	var opp := anchor - outward * 120.0
	if probe.length() < opp.length():
		outward = -outward

	ramp_anchor = anchor
	ramp_dir_x = outward.normalized()
	ramp_dir_z = anchor_tan.normalized()

	# Match town elevation gently to the highway anchor so the exit ramp is smooth & drivable!
	# _sculpt_terrain_for_town() levels the heightmap to town_y so zero terrain ever overhangs it.
	town_y = anchor.y - 1.5
	town_center = anchor + outward * 165.0
	town_center.y = town_y

	# 1) Highway Exit Ramp (smoothly connects highway edge -> Town Outskirts entry)
	var n_ramp0 := RoadNodeData.new(0, anchor + outward * 5.8, outward, 8.6, "asphalt", "Mountain Highway")
	var ramp_mid1 := anchor + outward * 38.0 + anchor_tan * 6.0
	ramp_mid1.y = lerpf(anchor.y, town_y, 0.36)
	var n_ramp1 := RoadNodeData.new(1, ramp_mid1, outward, 9.0, "asphalt", "Town Outskirts")
	var ramp_mid2 := anchor + outward * 72.0 + anchor_tan * 8.0
	ramp_mid2.y = lerpf(anchor.y, town_y, 0.78)
	var n_ramp2 := RoadNodeData.new(2, ramp_mid2, outward, 9.8, "asphalt", "Town Outskirts")
	var grid_origin := anchor + outward * 102.0
	grid_origin.y = town_y
	var n_entry := RoadNodeData.new(3, grid_origin, outward, 10.8, "asphalt", "Town Outskirts")

	ramp_points.append(n_ramp0.pos)
	ramp_points.append(n_ramp1.pos)
	ramp_points.append(n_ramp2.pos)
	ramp_points.append(n_entry.pos)

	_add_segment(n_ramp0, n_ramp1, true, false)
	_add_segment(n_ramp1, n_ramp2, true, false)
	_add_segment(n_ramp2, n_entry, false, true)

	# 2) Town Grid (Outskirts -> Midtown -> Downtown)
	var dir_x := outward.normalized()
	var dir_z := anchor_tan.normalized()
	var spacing := 44.0
	var cols := 4
	var rows := 3
	var grid: Dictionary = {}
	var next_id := 10
	for gx in range(cols):
		var z_zone := "Town Outskirts" if gx == 0 else ("Midtown" if gx == 1 else "Downtown")
		var w := 10.4 if gx == 0 else (11.2 if gx == 1 else 12.0)
		for gz in range(rows):
			var p := grid_origin + dir_x * (float(gx) * spacing) + dir_z * (float(gz - 1) * spacing)
			p.y = town_y
			var nd := RoadNodeData.new(next_id, p, dir_x, w, "asphalt", z_zone)
			next_id += 1
			grid[Vector2i(gx, gz)] = nd
			intersections.append(p)

	for gx in range(cols):
		for gz in range(rows):
			var cur: RoadNodeData = grid[Vector2i(gx, gz)]
			if gx + 1 < cols:
				var nx: RoadNodeData = grid[Vector2i(gx + 1, gz)]
				_add_segment(cur, nx, false, true)
			if gz + 1 < rows:
				var nz: RoadNodeData = grid[Vector2i(gx, gz + 1)]
				_add_segment(cur, nz, false, true)

	# Register clean non-overlapping BuildingLots in every block
	for gx in range(cols - 1):
		var zone_name := "Outskirts" if gx == 0 else ("Midtown" if gx == 1 else "Downtown")
		for gz in range(rows - 1):
			var p00: Vector3 = (grid[Vector2i(gx, gz)] as RoadNodeData).pos
			var p10: Vector3 = (grid[Vector2i(gx + 1, gz)] as RoadNodeData).pos
			var p01: Vector3 = (grid[Vector2i(gx, gz + 1)] as RoadNodeData).pos
			var p11: Vector3 = (grid[Vector2i(gx + 1, gz + 1)] as RoadNodeData).pos
			var blk_c := (p00 + p10 + p01 + p11) * 0.25
			for sub_x in [-1.0, 1.0]:
				for sub_z in [-1.0, 1.0]:
					var lot_p: Vector3 = blk_c + dir_x * (float(sub_x) * 8.6) + dir_z * (float(sub_z) * 8.6)
					building_lots.append({
						"pos": lot_p,
						"dir_x": dir_x,
						"dir_z": dir_z,
						"size_x": 12.0,
						"size_z": 12.0,
						"zone": zone_name,
					})
	# Extra Downtown skyscrapers along the far avenue
	for gz in range(rows):
		var edge_p: Vector3 = (grid[Vector2i(cols - 1, gz)] as RoadNodeData).pos + dir_x * 20.0
		building_lots.append({
			"pos": edge_p,
			"dir_x": dir_x,
			"dir_z": dir_z,
			"size_x": 15.0,
			"size_z": 16.0,
			"zone": "Downtown",
		})

	# Compute tight town AABB strictly from town grid nodes (id >= 10)
	var min_p := grid_origin
	var max_p := grid_origin
	var first_town := true
	for nd in nodes:
		if nd.id < 10:
			continue
		if first_town:
			min_p = nd.pos
			max_p = nd.pos
			first_town = false
		else:
			min_p = Vector3(minf(min_p.x, nd.pos.x), minf(min_p.y, nd.pos.y), minf(min_p.z, nd.pos.z))
			max_p = Vector3(maxf(max_p.x, nd.pos.x), maxf(max_p.y, nd.pos.y), maxf(max_p.z, nd.pos.z))
	town_bounds = AABB(min_p - Vector3(22, 14, 22), (max_p - min_p) + Vector3(48, 160, 48))

	# Cut guardrail opening on Mountain Highway cleanly at the exit ramp anchor
	if world.trailhead_openings != null:
		world.trailhead_openings.append(anchor)

## Phase 2: Build road, ramp, sidewalk, and intersection meshes AFTER terrain has been sculpted.
func build_meshes() -> void:
	_init_materials()
	_build_segment_meshes()
	_build_intersections()
	_build_flat_town_pad(town_y)
	print("[RoadGraph] Built %d segments | %d intersections | %d BuildingLots | %d streetlights" % [
		segments.size(), intersections.size(), building_lots.size(), streetlight_positions.size()
	])

func build_from_highway(world) -> void:
	plan_layout(world)
	build_meshes()

## Returns forest tree density multiplier (0.0 = completely clear, 1.0 = full forest).
## Ensures dense forest smoothly thins out along the exit ramp before small Outskirts houses appear!
func get_forest_density(wx: float, wz: float) -> float:
	if nodes.is_empty():
		return 1.0
	var p := Vector3(wx, town_y, wz)
	# Completely clear inside the town grid & building lots
	if town_bounds.has_point(Vector3(wx, town_y + 1.0, wz)):
		return 0.0
	# Keep the entire exit ramp corridor completely clear of trees
	for i in range(ramp_points.size() - 1):
		var a := ramp_points[i]
		var b := ramp_points[i + 1]
		var ab := Vector2(b.x - a.x, b.z - a.z)
		var ab2 := maxf(ab.length_squared(), 0.01)
		var t := clampf(Vector2(wx - a.x, wz - a.z).dot(ab) / ab2, 0.0, 1.0)
		var closest := Vector2(a.x + ab.x * t, a.z + ab.y * t)
		if Vector2(wx, wz).distance_to(closest) < 11.5:
			return 0.0
	# Gradual forest fade-out band (0 -> 90m outside town perimeter)
	var dx := maxf(0.0, maxf(town_bounds.position.x - p.x, p.x - (town_bounds.position.x + town_bounds.size.x)))
	var dz := maxf(0.0, maxf(town_bounds.position.z - p.z, p.z - (town_bounds.position.z + town_bounds.size.z)))
	var dist_to_town := sqrt(dx * dx + dz * dz)
	if dist_to_town < 12.0:
		return 0.08 # sparse yard trees right outside town outskirts
	if dist_to_town < 95.0:
		return lerpf(0.14, 1.0, (dist_to_town - 12.0) / 83.0)
	return 1.0

func _init_materials() -> void:
	_asphalt_mat = StandardMaterial3D.new()
	_asphalt_mat.albedo_color = Color(0.11, 0.12, 0.14)
	_asphalt_mat.roughness = 0.72
	_asphalt_mat.metallic = 0.08
	_asphalt_mat.cull_mode = BaseMaterial3D.CULL_DISABLED

	_sidewalk_mat = StandardMaterial3D.new()
	_sidewalk_mat.albedo_color = Color(0.46, 0.47, 0.49)
	_sidewalk_mat.roughness = 0.90
	_sidewalk_mat.cull_mode = BaseMaterial3D.CULL_DISABLED

	_line_mat = StandardMaterial3D.new()
	_line_mat.albedo_color = Color(0.92, 0.78, 0.24)
	_line_mat.roughness = 0.55
	_line_mat.cull_mode = BaseMaterial3D.CULL_DISABLED

	_rail_mat = StandardMaterial3D.new()
	_rail_mat.albedo_color = Color(0.50, 0.54, 0.58)
	_rail_mat.metallic = 0.82
	_rail_mat.roughness = 0.34
	_rail_mat.cull_mode = BaseMaterial3D.CULL_DISABLED

func _add_segment(a: RoadNodeData, b: RoadNodeData, rails: bool, sidewalks: bool) -> void:
	if not nodes.has(a): nodes.append(a)
	if not nodes.has(b): nodes.append(b)
	segments.append(RoadSegmentData.new(a, b, rails, sidewalks))

func _build_flat_town_pad(town_y: float) -> void:
	var pad := MeshInstance3D.new()
	pad.name = "TownGroundPad"
	var pm := PlaneMesh.new()
	pm.size = Vector2(maxf(town_bounds.size.x + 28.0, 140.0), maxf(town_bounds.size.z + 28.0, 140.0))
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.32, 0.33, 0.35)
	mat.roughness = 0.94
	pm.material = mat
	pad.mesh = pm
	pad.position = Vector3(town_center.x + 22.0, town_y - 0.14, town_center.z)
	pad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	pad.visibility_range_end = 650.0
	add_child(pad)

func _build_segment_meshes() -> void:
	for seg in segments:
		var delta := seg.b.pos - seg.a.pos
		var seg_len := delta.length()
		if seg_len < 0.2:
			continue
		var dir := delta / seg_len
		var r_vec := Vector3(dir.z, 0.0, -dir.x).normalized()
		var hw := seg.width * 0.5

		# Asphalt deck mesh
		var a0 := seg.a.pos - r_vec * hw
		var a1 := seg.a.pos + r_vec * hw
		var b0 := seg.b.pos - r_vec * hw
		var b1 := seg.b.pos + r_vec * hw
		var deck := _make_quad_mesh(a0, a1, b0, b1, _asphalt_mat)
		deck.visibility_range_end = 420.0
		add_child(deck)

		# Yellow center line strip
		var lc := _make_quad_mesh(
			seg.a.pos - r_vec * 0.11 + Vector3.UP * 0.03,
			seg.a.pos + r_vec * 0.11 + Vector3.UP * 0.03,
			seg.b.pos - r_vec * 0.11 + Vector3.UP * 0.03,
			seg.b.pos + r_vec * 0.11 + Vector3.UP * 0.03,
			_line_mat
		)
		lc.visibility_range_end = 260.0
		add_child(lc)

		# Jolt static road collider tagged with surface metadata
		var sb := StaticBody3D.new()
		sb.collision_layer = 1
		sb.collision_mask = 0
		sb.set_meta("surface", seg.surface_id)
		var cs := CollisionShape3D.new()
		var bx := BoxShape3D.new()
		bx.size = Vector3(seg.width, 0.4, seg_len)
		cs.shape = bx
		sb.add_child(cs)
		var basis := Basis(r_vec, Vector3.UP, -dir)
		sb.transform = Transform3D(basis, seg.center - Vector3.UP * 0.2)
		add_child(sb)

		# Sidewalks + streetlight anchors in town segments (no guardrails!)
		if seg.has_sidewalks:
			for side in [-1.0, 1.0]:
				var s_in: Vector3 = r_vec * (float(side) * hw)
				var s_out: Vector3 = r_vec * (float(side) * (hw + 2.4))
				var sw := _make_quad_mesh(
					seg.a.pos + s_in + Vector3.UP * 0.14,
					seg.a.pos + s_out + Vector3.UP * 0.14,
					seg.b.pos + s_in + Vector3.UP * 0.14,
					seg.b.pos + s_out + Vector3.UP * 0.14,
					_sidewalk_mat
				)
				sw.visibility_range_end = 340.0
				add_child(sw)
				# Streetlight pole position
				var lp: Vector3 = seg.center + r_vec * (float(side) * (hw + 1.8))
				streetlight_positions.append(lp)

		# Guardrails ONLY on elevated highway exit ramps!
		if seg.has_guardrails:
			for side in [-1.0, 1.0]:
				var gr: Vector3 = r_vec * (float(side) * (hw + 0.35))
				var rail := _make_quad_mesh(
					seg.a.pos + gr + Vector3.UP * 0.45,
					seg.a.pos + gr + Vector3.UP * 0.85,
					seg.b.pos + gr + Vector3.UP * 0.45,
					seg.b.pos + gr + Vector3.UP * 0.85,
					_rail_mat
				)
				rail.visibility_range_end = 300.0
				add_child(rail)

func _build_intersections() -> void:
	for p in intersections:
		var inter := MeshInstance3D.new()
		var pm := PlaneMesh.new()
		pm.size = Vector2(12.2, 12.2)
		pm.material = _asphalt_mat
		inter.mesh = pm
		inter.position = p + Vector3.UP * 0.015
		inter.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		inter.visibility_range_end = 420.0
		add_child(inter)

func _make_quad_mesh(a0: Vector3, a1: Vector3, b0: Vector3, b1: Vector3, mat: Material) -> MeshInstance3D:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var n := Vector3.UP
	st.set_normal(n); st.set_uv(Vector2(0, 0)); st.add_vertex(a0)
	st.set_normal(n); st.set_uv(Vector2(1, 0)); st.add_vertex(a1)
	st.set_normal(n); st.set_uv(Vector2(0, 1)); st.add_vertex(b0)
	st.set_normal(n); st.set_uv(Vector2(1, 0)); st.add_vertex(a1)
	st.set_normal(n); st.set_uv(Vector2(1, 1)); st.add_vertex(b1)
	st.set_normal(n); st.set_uv(Vector2(0, 1)); st.add_vertex(b0)
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi

## Returns ground height and surface if world_pos lies on any RoadGraph segment/town pad.
func sample_road_height(world_pos: Vector3) -> Dictionary:
	var best_d := 1e9
	var best_y := 0.0
	var best_zone := ""
	var best_surf := "asphalt"
	for seg in segments:
		var ab := seg.b.pos - seg.a.pos
		var ab2 := Vector2(ab.x, ab.z).length_squared()
		if ab2 < 0.01:
			continue
		var ap := world_pos - seg.a.pos
		var t := clampf(Vector2(ap.x, ap.z).dot(Vector2(ab.x, ab.z)) / ab2, 0.0, 1.0)
		var closest := seg.a.pos.lerp(seg.b.pos, t)
		var d_xz := Vector2(world_pos.x - closest.x, world_pos.z - closest.z).length()
		if d_xz <= seg.width * 0.58 + 2.6 and d_xz < best_d:
			best_d = d_xz
			best_y = closest.y
			best_zone = seg.zone
			best_surf = "concrete" if d_xz > seg.width * 0.5 else seg.surface_id
	if best_d < 1e8:
		return {"hit": true, "y": best_y, "zone": best_zone, "surface": best_surf}
	if town_bounds.has_point(Vector3(world_pos.x, town_center.y, world_pos.z)):
		return {"hit": true, "y": town_center.y - 0.1, "zone": _zone_from_pos(world_pos), "surface": "concrete"}
	return {"hit": false}

func _zone_from_pos(world_pos: Vector3) -> String:
	var d_town := world_pos.distance_to(town_center)
	if d_town < 55.0:
		return "Midtown"
	elif world_pos.x > town_center.x:
		return "Downtown"
	return "Town Outskirts"
