extends SceneTree
## TDD Suite: Linear World Integrity, Grounding, Scale, Jolt Road Coverage,
## Jungle FPS Triangle Budget & Terrain3D Integration
## Runs completely against the REAL LinearWorld scene tree (no mocks!).

const PLAYER_HEIGHT := 1.78
const CAR_HEIGHT := 1.28

var passed := 0
var failed := 0
var _world = null
var _frame := 0

func _assert(cond: bool, name: String, detail: String = "") -> void:
	if cond:
		passed += 1
		print("[PASS] %s" % name)
	else:
		failed += 1
		print("[FAIL] %s %s" % [name, ("— " + detail) if not detail.is_empty() else ""])

func _init() -> void:
	print("=== Mountain Drive World Integrity TDD Suite ===")
	var world_script = load("res://scripts/linear_world.gd")
	_assert(world_script != null, "linear_world.gd loads cleanly")
	if world_script == null:
		quit(1)
		return
	_world = world_script.new()
	root.add_child(_world)
	_world.load_world()
	var test_cam := Camera3D.new()
	root.add_child(test_cam)
	test_cam.current = true
	if _world.has_method("set_camera"):
		_world.set_camera(test_cam)

func _process(_delta: float) -> bool:
	_frame += 1
	# Wait 2 physics frames so Jolt Physics broadphase indexes all static road & terrain colliders
	if _frame < 3:
		return false
	_run_all_tests()
	print("=== SUMMARY: %d passed, %d failed ===" % [passed, failed])
	quit(0 if failed == 0 else 1)
	return true

func _count_mesh_tris(mesh: Mesh) -> int:
	if mesh == null:
		return 0
	var tris := 0
	for s in range(mesh.get_surface_count()):
		var arrays := mesh.surface_get_arrays(s)
		if arrays.is_empty():
			continue
		var idx = arrays[Mesh.ARRAY_INDEX]
		if idx != null and idx.size() > 0:
			tris += idx.size() / 3
		elif arrays[Mesh.ARRAY_VERTEX] != null:
			tris += (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() / 3
	return tris

func _compute_world_aabb(node: Node3D) -> AABB:
	var out := AABB()
	var first := true
	var stack := [[node, Transform3D.IDENTITY]]
	while not stack.is_empty():
		var item: Array = stack.pop_back()
		var cur: Node = item[0]
		var xf: Transform3D = item[1]
		var cur_xf: Transform3D = xf * (cur as Node3D).transform if cur is Node3D else xf
		if cur is MeshInstance3D and (cur as MeshInstance3D).mesh != null:
			var mi := cur as MeshInstance3D
			var b: AABB = cur_xf * mi.get_aabb()
			out = b if first else out.merge(b)
			first = false
		for ch in cur.get_children():
			stack.append([ch, cur_xf])
	return out

func _run_all_tests() -> void:
	_test_physics_and_terrain3d()
	_test_drive_entire_road_jolt_coverage()
	_test_potholes_no_zfighting()
	_test_sidewalk_jolt_colliders()
	_test_prop_collisions_solid()
	_test_trees_grounded_and_off_road()
	_test_jungle_triangle_budget()
	_test_buildings_grounded_and_proportioned()

func _test_physics_and_terrain3d() -> void:
	var phys_eng := str(ProjectSettings.get_setting("physics/3d/physics_engine", ""))
	_assert(phys_eng == "Jolt Physics", "Jolt Physics engine active", "got '%s'" % phys_eng)
	_assert(ClassDB.class_exists("Terrain3D"), "Terrain3D GDExtension class registered")

	var has_terrain3d := false
	for ch in _world.get_children():
		if ch.get_class() == "Terrain3D":
			has_terrain3d = true
			break
	_assert(has_terrain3d, "LinearWorld mounts an active Terrain3D node for terrain management")

func _test_drive_entire_road_jolt_coverage() -> void:
	var space := root.world_3d.direct_space_state
	var misses := 0
	var sink_errors := 0
	var max_delta := 0.0
	var worst_z := 0.0
	var worst_detail := ""
	var samples := 0
	var out_of_bounds := 0

	# Drive across EVERY 2m slice from Mountain End (-182) to Sea End (+262) across left/center/right lanes!
	var z := -182.0
	while z <= 262.0:
		var rx: float = float(_world._road_x(z))
		var ry: float = float(_world._road_y(z))
		for lat in [-3.2, 0.0, 3.2]:
			var wx := rx + float(lat)
			var cp: Vector3 = _world.clamp_to_world_bounds(Vector3(wx, ry, z), 0.0)
			if absf(cp.x - wx) > 0.01 or absf(cp.z - z) > 0.01:
				out_of_bounds += 1
			samples += 1
			# Cast Jolt Physics ray straight down from well above road surface (collision_mask=1 = road/terrain)
			var query := PhysicsRayQueryParameters3D.create(Vector3(wx, ry + 12.0, z), Vector3(wx, ry - 24.0, z))
			query.collision_mask = 1
			var hit := space.intersect_ray(query)
			if hit.is_empty():
				misses += 1
				if worst_detail.is_empty():
					worst_detail = "MISS at z=%.1f x=%.1f expected_y=%.2f" % [z, wx, ry]
			else:
				var hy := float(hit.position.y)
				# Rendered road sits at _road_y(z) + 0.05 (beach transitions down smoothly after z=214)
				var expected_y := ry + 0.05 if z <= 214.0 else float(_world.ground_height(wx, z))
				var diff := hy - expected_y
				if absf(diff) > absf(max_delta):
					max_delta = diff
					worst_z = z
				if absf(diff) > 0.45:
					sink_errors += 1
					if worst_detail.is_empty():
						worst_detail = "z=%.1f x=%.1f jolt_y=%.2f expected_y=%.2f (diff=%.2f)" % [z, wx, hy, expected_y, diff]
		z += 2.0

	_assert(out_of_bounds == 0, "All road lanes remain inside world bounds", "out=%d" % out_of_bounds)
	_assert(misses == 0, "Jolt raycast hits road/beach collider at every 2m (%d samples)" % samples, "misses=%d %s" % [misses, worst_detail])
	_assert(sink_errors == 0, "Jolt collider matches rendered road height within 0.45m everywhere", "errors=%d max_diff=%.2fm at z=%.1f (%s)" % [sink_errors, max_delta, worst_z, worst_detail])

func _test_potholes_no_zfighting() -> void:
	var zfight := 0
	var worst := ""
	var rims: Array[MeshInstance3D] = []
	for ch in _world.get_children():
		if ch is MeshInstance3D and ch.has_meta("pothole_rim"):
			rims.append(ch as MeshInstance3D)
	for i in range(_world.pothole_water_meshes.size()):
		var wm: MeshInstance3D = _world.pothole_water_meshes[i]
		var z := wm.position.z
		var ry: float = float(_world._road_y(z)) + 0.05
		if wm.position.y < ry + 0.03:
			zfight += 1
			if worst.is_empty(): worst = "water#%d y=%.3f too close to asphalt %.3f" % [i, wm.position.y, ry]
	for rm in rims:
		var ry2: float = float(_world._road_y(rm.position.z)) + 0.05
		var top_y := rm.position.y + (rm.mesh as CylinderMesh).height * 0.5
		if absf(top_y - ry2) < 0.015:
			zfight += 1
			if worst.is_empty(): worst = "rim top_y=%.3f coplanar with asphalt %.3f" % [top_y, ry2]
	_assert(rims.size() >= 12 and _world.pothole_water_meshes.size() >= 12, "Pothole rims tagged and water meshes present", "rims=%d waters=%d" % [rims.size(), _world.pothole_water_meshes.size()])
	_assert(zfight == 0, "Zero coplanar pothole rim/water Z-fighting against asphalt", "bad=%d %s" % [zfight, worst])

func _test_sidewalk_jolt_colliders() -> void:
	var space := root.world_3d.direct_space_state
	var misses := 0
	for side in [-9.0, 9.0]:
		for z in [120.0, 150.0, 180.0, 210.0]:
			var q := PhysicsRayQueryParameters3D.create(Vector3(side, 5.0, z), Vector3(side, -2.0, z))
			q.collision_mask = 1
			var hit := space.intersect_ray(q)
			if hit.is_empty() or absf(float(hit.position.y) - 0.19) > 0.06:
				misses += 1
	_assert(misses == 0, "Jolt collider matches concrete sidewalk top (+0.19m) everywhere", "misses=%d" % misses)

func _test_prop_collisions_solid() -> void:
	_assert(_world.has_method("check_prop_collision"), "LinearWorld exposes unified check_prop_collision() for car & player")
	if not _world.has_method("check_prop_collision"):
		return
	var mtn_hit: Dictionary = _world.call("check_prop_collision", float(_world._road_x(-182.0)), -183.2, 1.0)
	_assert(bool(mtn_hit.get("hit", false)), "Mountain lookout barrier (-182m) blocks car & player")
	var rock_count := int(_world.get("solid_prop_count")) if _world.get("solid_prop_count") != null else 0
	_assert(rock_count >= 16, "All rocks, barriers, hydrants, poles & lobby desks registered as solid colliders", "count=%d" % rock_count)

func _test_trees_grounded_and_off_road() -> void:
	var flying_trees := 0
	var buried_trees := 0
	var road_trees := 0
	var multi_mesh_tree_instances := 0
	var worst := ""

	# Check every static tree placement recorded during load (MultiMesh readback is identity in headless dummy mode)
	for i in range(_world.tree_placements.size()):
		multi_mesh_tree_instances += 1
		var xf: Transform3D = _world.tree_placements[i]
		var wb: AABB = xf * (_world.tree_mesh_aabb as AABB)
		var cx := wb.get_center().x
		var cz := wb.get_center().z
		var gy: float = float(_world.ground_height(cx, cz))
		var dy := wb.position.y - gy
		var rx: float = float(_world._road_x(cz))
		var dist_road := absf(cx - rx)
		if dy > 0.25:
			flying_trees += 1
			if worst.is_empty(): worst = "FLYING mm tree #%d at (%.1f,%.1f) base_y=%.2f gy=%.2f (dy=+%.2f)" % [i, cx, cz, wb.position.y, gy, dy]
		elif dy < -1.5:
			buried_trees += 1
			if worst.is_empty(): worst = "BURIED mm tree #%d at (%.1f,%.1f) base_y=%.2f gy=%.2f (dy=%.2f)" % [i, cx, cz, wb.position.y, gy, dy]
		if dist_road < 8.2:
			road_trees += 1
			if worst.is_empty(): worst = "ROAD mm tree #%d at (%.1f,%.1f) dist_road=%.2f" % [i, cx, cz, dist_road]

	# Also verify every individual sapling node!
	var sap_count := 0
	for sap in _world._saplings:
		sap_count += 1
		var nd: Node3D = sap["node"]
		var wb := _compute_world_aabb(nd)
		var cx := wb.get_center().x
		var cz := wb.get_center().z
		var gy: float = float(_world.ground_height(cx, cz))
		var dy := wb.position.y - gy
		var dist_road := absf(cx - float(_world._road_x(cz)))
		if dy > 0.25:
			flying_trees += 1
			if worst.is_empty(): worst = "FLYING sapling at (%.1f,%.1f) dy=+%.2f" % [cx, cz, dy]
		elif dy < -1.2:
			buried_trees += 1
			if worst.is_empty(): worst = "BURIED sapling at (%.1f,%.1f) dy=%.2f" % [cx, cz, dy]
		if dist_road < 8.2:
			road_trees += 1
			if worst.is_empty(): worst = "ROAD sapling at (%.1f,%.1f) dist_road=%.2f" % [cx, cz, dist_road]

	# Crucial check: each placed visual tree must NOT be 3 disjoint offset sub-meshes in one MultiMesh!
	var tree_mm_count := 0
	for ch in _world.get_children():
		if ch is MultiMeshInstance3D:
			var mmi := ch as MultiMeshInstance3D
			if mmi.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY:
				continue
			var mm := mmi.multimesh
			if mm != null and mm.mesh != null:
				var mb := mm.mesh.get_aabb()
				if mm.instance_count > 10 and mb.size.y > 8.0 and mb.size.y < 45.0:
					tree_mm_count += 1
	_assert(multi_mesh_tree_instances >= 30 and sap_count >= 12, "Jungle populates trees and destructible saplings", "mm=%d saps=%d" % [multi_mesh_tree_instances, sap_count])
	_assert(tree_mm_count == 1, "Single tree mesh per placement (no 3-offset-trees-in-1 GLB causing flying siblings)", "tree_mm_layers=%d" % tree_mm_count)
	_assert(flying_trees == 0, "Zero flying trees or saplings above terrain", "flying=%d %s" % [flying_trees, worst])
	_assert(buried_trees == 0, "Zero deeply buried trees or saplings below terrain", "buried=%d %s" % [buried_trees, worst])
	_assert(road_trees == 0, "Zero trees or saplings intruding onto road asphalt", "on_road=%d %s" % [road_trees, worst])

func _test_jungle_triangle_budget() -> void:
	var total_tris := 0
	var shadow_tris := 0
	for ch in _world.get_children():
		if ch is MultiMeshInstance3D:
			var mmi := ch as MultiMeshInstance3D
			var mm := mmi.multimesh
			if mm == null or mm.mesh == null:
				continue
			var t := _count_mesh_tris(mm.mesh) * mm.instance_count
			total_tris += t
			if mmi.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
				shadow_tris += t
	for sap in _world._saplings:
		var nd: Node3D = sap["node"]
		for mi in nd.find_children("*", "MeshInstance3D", true, false):
			var t := _count_mesh_tris((mi as MeshInstance3D).mesh)
			total_tris += t
			if (mi as MeshInstance3D).cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
				shadow_tris += t
	print("[Budget] Total MultiMesh+Sapling tris=%d | Shadow-casting tris=%d" % [total_tris, shadow_tris])
	# Keep real-time jungle/world scene smooth on integrated GPUs (Iris Xe): <= 1.2M total, <= 600k shadow casters!
	_assert(total_tris <= 1_200_000, "World MultiMesh+Sapling triangle budget <= 1.2M for smooth jungle FPS", "got %d tris" % total_tris)
	_assert(shadow_tris <= 600_000, "Shadow-casting foliage/prop tris <= 600K for smooth jungle FPS", "got %d shadow tris" % shadow_tris)

func _test_buildings_grounded_and_proportioned() -> void:
	var building_count := 0
	var sunk_or_floating := 0
	var bad_scale := 0
	var road_overlap := 0
	var worst := ""

	for ch in _world.get_children():
		if not (ch is Node3D) or not ch.has_meta("building_role"):
			continue
		building_count += 1
		var role := str(ch.get_meta("building_role"))
		var min_h := float(ch.get_meta("expected_min_h"))
		var max_h := float(ch.get_meta("expected_max_h"))
		var wb := _compute_world_aabb(ch as Node3D)
		var cx := wb.get_center().x
		var cz := wb.get_center().z
		var gy: float = float(_world.ground_height(cx, cz))
		var dy := wb.position.y - gy
		var h := wb.size.y

		if dy < -0.25 or dy > 0.25:
			sunk_or_floating += 1
			if worst.is_empty():
				worst = "%s (%s) at (%.1f,%.1f) base_y=%.2f gy=%.2f (dy=%.2f)" % [ch.name, role, cx, cz, wb.position.y, gy, dy]
		if h < min_h or h > max_h:
			bad_scale += 1
			if worst.is_empty():
				worst = "%s (%s) height=%.2fm outside [%.1f, %.1f]m (player=%.2fm, car=%.2fm)" % [ch.name, role, h, min_h, max_h, PLAYER_HEIGHT, CAR_HEIGHT]
		# Keep road + sidewalk clear
		var rx: float = float(_world._road_x(cz))
		var min_edge_dist := absf(cx - rx) - wb.size.x * 0.5
		if min_edge_dist < 8.5:
			road_overlap += 1
			if worst.is_empty():
				worst = "%s edge_dist=%.2fm overlaps road/sidewalk" % [ch.name, min_edge_dist]

	_assert(building_count >= 11, "All real buildings carry role & scale metadata for verification", "tracked=%d" % building_count)
	_assert(sunk_or_floating == 0, "Zero buildings sunk below ground or floating", "bad=%d %s" % [sunk_or_floating, worst])
	_assert(bad_scale == 0, "All buildings scaled proportionally to player (%.2fm) & car (%.2fm)" % [PLAYER_HEIGHT, CAR_HEIGHT], "bad=%d %s" % [bad_scale, worst])
	_assert(road_overlap == 0, "Zero buildings overlapping road or sidewalk", "bad=%d %s" % [road_overlap, worst])
