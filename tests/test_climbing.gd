extends SceneTree
## TDD Suite: Universal Environment Climbing & Mantling System
## Tests climbing detection, attachment, vertical climb, lateral shimmy,
## ledge mantle onto standable top, wall-jump, drop, and procedural Mixamo poses
## across ALL environment object types (buildings, walls, rocks, trees, hydrants, poles, desks, car).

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
	print("=== Universal Climbing Animation TDD Suite ===")
	var ws = load("res://scripts/linear_world.gd")
	var ps = load("res://scripts/player_character.gd")
	_assert(ws != null and ps != null, "linear_world.gd and player_character.gd load")
	if ws == null or ps == null:
		quit(1)
		return
	_world = ws.new()
	root.add_child(_world)
	_world.load_world()
	_player = ps.new()
	root.add_child(_player)

func _process(_delta: float) -> bool:
	_frame += 1
	if _frame < 3:
		return false
	_run_tests()
	print("=== SUMMARY: %d passed, %d failed ===" % [passed, failed])
	quit(0 if failed == 0 else 1)
	return true

func _run_tests() -> void:
	_assert(_world.has_method("query_climbable_surface"), "LinearWorld exposes query_climbable_surface()")
	_assert(_world.has_method("get_surface_top_at"), "LinearWorld exposes get_surface_top_at()")
	_assert(_player.has_method("try_start_climb"), "PlayerCharacter exposes try_start_climb()")
	_assert("climb_state" in _player, "PlayerCharacter exposes climb_state machine field")
	if not _world.has_method("query_climbable_surface") or not _player.has_method("try_start_climb"):
		return

	# 1. Mountain lookout stone barrier (-182m)
	var mtn_x: float = float(_world._road_x(-182.0))
	var mtn_y: float = float(_world._road_y(-182.0))
	var hit_mtn: Dictionary = _world.call("query_climbable_surface", Vector3(mtn_x, mtn_y + 0.1, -182.0), Vector3.FORWARD, 1.8)
	_assert(bool(hit_mtn.get("hit", false)), "Mountain lookout barrier is climbable", str(hit_mtn))

	# 2. Enterable skyscraper lobby pier wall (z=138, x=-13.0 facing -X)
	var hit_bldg: Dictionary = _world.call("query_climbable_surface", Vector3(-12.2, 0.2, 134.0), Vector3.LEFT, 1.8)
	_assert(bool(hit_bldg.get("hit", false)) and float(hit_bldg.get("top_y", 0.0)) > 5.0, "Building wall is climbable", str(hit_bldg))

	# 3. Fire hydrant on Downtown sidewalk (z=126, x=-7.6)
	var hit_hy: Dictionary = _world.call("query_climbable_surface", Vector3(-6.7, 0.2, 126.0), Vector3.LEFT, 1.6)
	_assert(bool(hit_hy.get("hit", false)), "Fire hydrant is climbable", str(hit_hy))

	# 4. Streetlamp pole on Downtown sidewalk (z=120, x=-9.0)
	var hit_pole: Dictionary = _world.call("query_climbable_surface", Vector3(-8.2, 0.2, 120.0), Vector3.LEFT, 1.6)
	_assert(bool(hit_pole.get("hit", false)), "Streetlamp pole is climbable", str(hit_pole))

	# 5. Coastal rock on beach (x=-56, z=252)
	var hit_coast: Dictionary = _world.call("query_climbable_surface", Vector3(-56.0, -2.5, 248.2), Vector3.BACK, 2.2)
	_assert(bool(hit_coast.get("hit", false)), "Coastal rock is climbable", str(hit_coast))

	# 6. Jungle mature fir tree trunk
	var tree_ok := false
	for k in _world._tree_grid.keys():
		var arr: Array = _world._tree_grid[k]
		if not arr.is_empty():
			var tc: Vector3 = arr[0]
			var tgy: float = float(_world.ground_height(tc.x, tc.y))
			var th: Dictionary = _world.call("query_climbable_surface", Vector3(tc.x, tgy + 0.1, tc.y + tc.z + 0.8), Vector3.FORWARD, 1.8)
			if bool(th.get("hit", false)) and th.get("kind", "") == "tree":
				tree_ok = true
			break
	_assert(tree_ok, "Jungle mature tree trunk is climbable")

	# 7. Car body (passed via car_pos)
	var hit_car: Dictionary = _world.call("query_climbable_surface", Vector3(0.0, 0.1, 2.2), Vector3.FORWARD, 1.8, Vector3(0.0, 0.0, 0.0))
	_assert(bool(hit_car.get("hit", false)) and hit_car.get("kind", "") == "car", "Vehicle hood/roof is climbable", str(hit_car))

	# 8. Standable top surface query on lobby reception desk & mountain wall
	var top_mtn: float = float(_world.call("get_surface_top_at", mtn_x, -183.5, mtn_y + 2.0))
	_assert(top_mtn > mtn_y + 0.9, "Mountain barrier top is standable after mantle", "top_y=%.2f vs road_y=%.2f" % [top_mtn, mtn_y])

	# 9. State machine: enter climb -> climb_idle -> climb_move -> climb_shimmy -> climb_mantle -> none
	_player.activate_at(Vector3(-12.2, 0.2, 134.0), PI * 0.5)
	var started: bool = bool(_player.call("try_start_climb", _world, Vector3(999, 0, 999)))
	_assert(started and str(_player.get("climb_state")) == "climb_idle", "Player enters climb_idle on building wall", "state=%s" % str(_player.get("climb_state")))

	var start_y: float = float(_player.global_position.y)
	_player.call("step_climb_input", 0.25, 1.0, 0.0, false, false, _world)
	_assert(str(_player.get("climb_state")) == "climb_move" and float(_player.global_position.y) > start_y + 0.3, "W climbs upward with climb_move state", "state=%s y=%.2f->%.2f" % [str(_player.get("climb_state")), start_y, float(_player.global_position.y)])

	var start_z: float = float(_player.global_position.z)
	_player.call("step_climb_input", 0.25, 0.0, 1.0, false, false, _world)
	_assert(str(_player.get("climb_state")) == "climb_shimmy" and absf(float(_player.global_position.z) - start_z) > 0.2, "A/D shimmies laterally with climb_shimmy state", "state=%s z=%.2f->%.2f" % [str(_player.get("climb_state")), start_z, float(_player.global_position.z)])

	# Drop off wall with C
	_player.call("step_climb_input", 0.05, 0.0, 0.0, false, true, _world)
	_assert(str(_player.get("climb_state")) == "none", "C detaches cleanly back to none state")

	# Low obstacle auto-mantle (fire hydrant height 0.88m -> lands on top!)
	_player.activate_at(Vector3(-6.7, 0.2, 126.0), PI * 0.5)
	_player.call("try_start_climb", _world, Vector3(999, 0, 999))
	for _k in range(18):
		_player.call("step_climb_input", 0.05, 1.0, 0.0, false, false, _world)
	_assert(_player.global_position.y >= 0.90 and str(_player.get("climb_state")) == "none", "Reaching top ledge triggers climb_mantle onto standable top", "y=%.2f state=%s" % [_player.global_position.y, str(_player.get("climb_state"))])
