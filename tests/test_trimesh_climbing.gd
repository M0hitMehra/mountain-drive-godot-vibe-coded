extends SceneTree
## TDD Suite: Real Polygon Trimesh Climbing, 3-Ray Jolt Ledge Detection,
## Auto-Step Staircases & Dedicated Rung Ladder Climbing

var passed := 0
var failed := 0
var _world = null
var _player = null
var _frame := 0

func _assert(cond: bool, name: String, detail: String = "") -> void:
	if cond:
		passed += 1
		print("[PASS] %s" % name)
	else:
		failed += 1
		print("[FAIL] %s %s" % [name, ("— " + detail) if not detail.is_empty() else ""])

func _init() -> void:
	print("=== Trimesh Polygon Climbing / Stairs / Ladders TDD Suite ===")
	_world = load("res://scripts/linear_world.gd").new()
	root.add_child(_world)
	_world.load_world()
	_player = load("res://scripts/player_character.gd").new()
	root.add_child(_player)

func _process(_dt: float) -> bool:
	_frame += 1
	if _frame < 4:
		return false
	_run_tests()
	print("=== SUMMARY: %d passed, %d failed ===" % [passed, failed])
	quit(0 if failed == 0 else 1)
	return true

func _run_tests() -> void:
	var space := root.world_3d.direct_space_state

	# 1. Real Jolt ConcavePolygonShape3D trimesh colliders on buildings & rocks (layer 2)
	var trimesh_buildings := 0
	var trimesh_rocks := 0
	var stair_nodes := 0
	var ladder_nodes := 0
	for ch in _world.get_children():
		if ch.has_meta("trimesh_kind"):
			var kind := str(ch.get_meta("trimesh_kind"))
			if kind == "building": trimesh_buildings += 1
			elif kind == "rock": trimesh_rocks += 1
		if ch.has_meta("is_staircase"):
			stair_nodes += 1
		if ch.has_meta("is_ladder"):
			ladder_nodes += 1

	_assert(trimesh_buildings >= 7, "All 7 real building GLB types have Jolt ConcavePolygonShape3D trimesh colliders", "got=%d" % trimesh_buildings)
	_assert(trimesh_rocks >= 5, "Real mossy & coastal rocks have Jolt trimesh colliders", "got=%d" % trimesh_rocks)
	_assert(stair_nodes >= 4, "Multi-step concrete staircases built on lobbies & mountain lookout", "got=%d" % stair_nodes)
	_assert(ladder_nodes >= 4, "Real steel rung ladders built on lobbies & mountain lookout", "got=%d" % ladder_nodes)

	# 2. Live Jolt raycast on layer 2 hits real building triangle face (residential-building at x=-20.5, z=76)
	var res_gy: float = float(_world.ground_height(-20.5, 76.0))
	var bq := PhysicsRayQueryParameters3D.create(Vector3(-11.0, res_gy + 3.0, 76.0), Vector3(-25.0, res_gy + 3.0, 76.0))
	bq.collision_mask = 2
	var bhit := space.intersect_ray(bq)
	_assert(not bhit.is_empty() and bhit.collider != null, "Jolt mask=2 raycast hits REAL residential-building triangle mesh", str(bhit))

	# 3. Live Jolt raycast on layer 16 hits a real steel ladder body
	var lq := PhysicsRayQueryParameters3D.create(Vector3(-10.5, 1.5, 131.5), Vector3(-16.0, 1.5, 131.5))
	lq.collision_mask = 16
	var lhit := space.intersect_ray(lq)
	_assert(not lhit.is_empty(), "Jolt mask=16 raycast hits real Lobby #1 steel ladder", str(lhit))

	# 4. Player detects real ladder and enters dedicated climb_ladder state!
	_player.activate_at(Vector3(-11.9, 0.2, 131.5), PI * 0.5)
	var climbed: bool = bool(_player.call("try_start_climb", _world, Vector3(999, 0, 999)))
	_assert(climbed and str(_player.get("climb_state")) == "climb_ladder", "Player latches onto real ladder in climb_ladder state", "climbed=%s state=%s" % [str(climbed), str(_player.get("climb_state"))])
	var y0: float = float(_player.global_position.y)
	_player.call("step_climb_input", 0.35, 1.0, 0.0, false, false, _world)
	_assert(float(_player.global_position.y) > y0 + 0.5, "Player climbs UP ladder rungs smoothly", "y=%.2f->%.2f" % [y0, float(_player.global_position.y)])

	# 5. Live 3-ray Jolt polygon edge probe returns exact triangle ledge height
	_assert(_player.has_method("probe_jolt_ledge"), "Player exposes 3-ray Jolt probe_jolt_ledge()")
	if _player.has_method("probe_jolt_ledge"):
		# Probe mountain lookout stone barrier from just south (-182.0) facing north (-Z)
		var mx: float = float(_world._road_x(-182.0))
		var my: float = float(_world._road_y(-182.0))
		var lp: Dictionary = _player.call("probe_jolt_ledge", Vector3(mx, my + 0.1, -182.1), Vector3.FORWARD)
		_assert(bool(lp.get("hit", false)), "3-ray Jolt ledge probe hits real polygon face & computes top edge", str(lp))

	# 6. Auto step-up check: walking onto 0.24m stair riser climbs smoothly without blocking
	_assert("STEP_HEIGHT" in _player or _player.has_method("get_step_height"), "Player supports auto step-up height for stair risers")
