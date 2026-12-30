extends RefCounted

const MODULE_NAME := "assets"
const TITLE := "Photoscanned Assets & Grounding"

const FIR_HERO_PATH := "res://assets/fir_hero.glb"
const ROCK_FACE_PATH := "res://assets/rock_face_01/rock_face_01_1k.gltf"
const ROCK_MOSS_PATH := "res://assets/rock_moss_set_01/rock_moss_set_01_1k.gltf"

const MIN_ROAD_CLEARANCE_M := 7.8
const CAR_ROAD_SURFACE_OFFSET := 0.04
const CAR_ROOT_OFFSET := 0.10
const TIRE_CONTACT_SINK := 0.003

var _assets_root: Node3D = null
var _foliage_nodes: Array = []
var _rock_nodes: Array = []
var _car_body_mats: Array = []
var _car_glass_mats: Array = []
var _car_chrome_mats: Array = []
var _car_wheels: Array = []


func init(ctx: Dictionary) -> void:
	dispose()

	_foliage_nodes = []
	_rock_nodes = []
	_car_body_mats = []
	_car_glass_mats = []
	_car_chrome_mats = []
	_car_wheels = []

	_setup_car_assets(ctx)
	_setup_world_scans(ctx)

	ctx["car_body_mats"] = _car_body_mats
	ctx["car_glass_mats"] = _car_glass_mats
	ctx["car_chrome_mats"] = _car_chrome_mats
	ctx["car_wheels"] = _car_wheels
	ctx["car_materials"] = {
		"body": _car_body_mats,
		"glass": _car_glass_mats,
		"chrome": _car_chrome_mats,
	}
	ctx["foliage_nodes"] = _foliage_nodes
	ctx["rock_nodes"] = _rock_nodes


func update(ctx: Dictionary, _dt: float) -> void:
	if ctx.get("paused", false):
		return


func dispose() -> void:
	if is_instance_valid(_assets_root):
		_assets_root.queue_free()
	_assets_root = null
	_foliage_nodes.clear()
	_rock_nodes.clear()
	_car_body_mats.clear()
	_car_glass_mats.clear()
	_car_chrome_mats.clear()
	_car_wheels.clear()


func _setup_car_assets(ctx: Dictionary) -> void:
	var car_visual_var: Variant = ctx.get("car_visual", null)
	if not (car_visual_var is Node3D):
		return
	var car_visual: Node3D = car_visual_var as Node3D
	if not is_instance_valid(car_visual):
		return

	var seen_body: Dictionary = {}
	var seen_glass: Dictionary = {}
	var seen_chrome: Dictionary = {}
	var wheel_map: Dictionary = {}

	var tire_min_y: float = 1e9
	var all_min_y: float = 1e9
	var found_tire: bool = false

	var all_nodes: Array = car_visual.find_children("*", "Node3D", true, false)
	for n_var in all_nodes:
		var node: Node3D = n_var as Node3D
		if node == null:
			continue

		if not (node is MeshInstance3D) and node.name.begins_with("Wheel"):
			wheel_map[node.name] = node

		if not (node is MeshInstance3D):
			continue

		var mi: MeshInstance3D = node as MeshInstance3D
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON

		var rel_xf: Transform3D = _relative_transform(mi, car_visual)
		var parent_node: Node = mi.get_parent()
		var parent_name: String = parent_node.name if parent_node != null else ""
		var is_wheel_parent: bool = parent_name.begins_with("Wheel")
		var is_tire_mesh: bool = is_wheel_parent and mi.name.begins_with("Mesh")

		if mi.mesh != null:
			var mesh_min_y: float = _mesh_min_y(mi.mesh, rel_xf)
			all_min_y = minf(all_min_y, mesh_min_y)
			if is_tire_mesh:
				tire_min_y = minf(tire_min_y, mesh_min_y)
				found_tire = true

			for s in range(mi.mesh.get_surface_count()):
				var mat: Material = mi.get_active_material(s)
				if mat == null:
					continue
				_categorize_car_material(
					mat,
					mi.name,
					seen_body,
					seen_glass,
					seen_chrome
				)

	for wheel_name in ["WheelFrontL", "WheelFrontR", "WheelRearL", "WheelRearR"]:
		if wheel_map.has(wheel_name):
			_car_wheels.append(wheel_map[wheel_name])
			wheel_map.erase(wheel_name)
	for extra_name in wheel_map.keys():
		_car_wheels.append(wheel_map[extra_name])

	var lowest_y: float = tire_min_y if found_tire else (all_min_y if all_min_y < 1e8 else 0.0)
	var target_local_y: float = (CAR_ROAD_SURFACE_OFFSET - CAR_ROOT_OFFSET) - TIRE_CONTACT_SINK
	car_visual.position.y = target_local_y - lowest_y


func _categorize_car_material(
	mat: Material,
	mesh_name: String,
	seen_body: Dictionary,
	seen_glass: Dictionary,
	seen_chrome: Dictionary
) -> void:
	var id: int = mat.get_instance_id()
	var mname: String = mat.resource_name.to_lower()
	var nname: String = mesh_name.to_lower()

	var is_glass: bool = (
		mname.contains("glass")
		or (
			(nname.contains("windshield") or nname.contains("window"))
			and not nname.contains("gasket")
			and not nname.contains("wiper")
		)
	)
	if is_glass:
		if not seen_glass.has(id):
			seen_glass[id] = true
			_car_glass_mats.append(mat)
			_normalize_glass_material(mat)
		return

	var is_chrome: bool = (
		mname.contains("mirror")
		or mname.contains("chrome")
		or mname.contains("hardware")
		or mname == "rim2"
	)
	if is_chrome:
		if not seen_chrome.has(id):
			seen_chrome[id] = true
			_car_chrome_mats.append(mat)
			_normalize_chrome_material(mat, mname)
		return

	var is_body: bool = mname.contains("paint") or mname.contains("body")
	if is_body:
		if not seen_body.has(id):
			seen_body[id] = true
			_car_body_mats.append(mat)
			_normalize_body_material(mat, mname)
		return

	if mat is StandardMaterial3D and (mname.contains("tire")):
		var sm: StandardMaterial3D = mat as StandardMaterial3D
		sm.metallic = 0.0
		sm.roughness = 0.84 if mname.contains("tread") else 0.76


func _normalize_glass_material(mat: Material) -> void:
	if not (mat is StandardMaterial3D):
		return
	var sm: StandardMaterial3D = mat as StandardMaterial3D
	sm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	sm.albedo_color = Color(0.06, 0.09, 0.13, 0.50)
	sm.metallic = 0.15
	sm.roughness = 0.04
	sm.clearcoat_enabled = true
	sm.clearcoat = 1.0
	sm.clearcoat_roughness = 0.03


func _normalize_chrome_material(mat: Material, mname: String) -> void:
	if not (mat is StandardMaterial3D):
		return
	var sm: StandardMaterial3D = mat as StandardMaterial3D
	sm.metallic = 1.0
	if mname.contains("mirror"):
		sm.roughness = 0.02
	elif mname == "rim2":
		sm.roughness = 0.08
		sm.albedo_color = Color(0.88, 0.90, 0.93, 1.0)
	else:
		sm.roughness = 0.18


func _normalize_body_material(mat: Material, mname: String) -> void:
	if not (mat is StandardMaterial3D):
		return
	var sm: StandardMaterial3D = mat as StandardMaterial3D
	var is_primary: bool = mname.contains("1")
	sm.metallic = 0.84 if is_primary else 0.72
	sm.roughness = 0.20 if is_primary else 0.26
	sm.clearcoat_enabled = true
	sm.clearcoat = 0.85 if is_primary else 0.65
	sm.clearcoat_roughness = 0.08 if is_primary else 0.12


func _setup_world_scans(ctx: Dictionary) -> void:
	var world_var: Variant = ctx.get("world", null)
	var parent_node: Node3D = null
	if world_var is Node3D and is_instance_valid(world_var):
		parent_node = world_var as Node3D
	else:
		var main_var: Variant = ctx.get("main", null)
		if main_var is Node3D and is_instance_valid(main_var):
			parent_node = main_var as Node3D

	if parent_node == null:
		return

	_assets_root = Node3D.new()
	_assets_root.name = "PhotoscannedAssetsRoot"
	parent_node.add_child(_assets_root)

	if not (world_var is Node3D):
		return
	var world: Node3D = world_var as Node3D
	if not world.has_method("ground_height"):
		return
	# LinearWorld owns ALL grounded, collided Terrain3D trees/rocks/props — never double-scatter uncollided copies!
	if world.has_method("check_prop_collision"):
		return

	var road_var: Variant = world.get("road")
	if not (road_var is Array):
		return
	var road: Array = road_var as Array
	if road.size() < 4:
		return

	_audit_existing_world_scans(world, road)

	var fir_variants: Array = _extract_mesh_variants(FIR_HERO_PATH)
	var moss_variants: Array = _extract_mesh_variants(ROCK_MOSS_PATH)
	var cliff_variants: Array = _extract_mesh_variants(ROCK_FACE_PATH)

	var rng := RandomNumberGenerator.new()
	rng.seed = 40821

	if not fir_variants.is_empty():
		_scatter_hero_firs(world, road, fir_variants, rng)
	if not moss_variants.is_empty():
		_scatter_moss_rocks(world, road, moss_variants, rng)
	if not cliff_variants.is_empty():
		_scatter_cliff_faces(world, road, cliff_variants, rng)


func _audit_existing_world_scans(world: Node3D, road: Array) -> void:
	for child_var in world.get_children():
		if not (child_var is Node3D):
			continue
		var child: Node3D = child_var as Node3D
		if child == _assets_root:
			continue

		var meshes: Array = child.find_children("*", "MeshInstance3D", true, false)
		for mi_var in meshes:
			var mi: MeshInstance3D = mi_var as MeshInstance3D
			if mi == null or mi.mesh == null:
				continue

			var lname: String = mi.name.to_lower()
			var is_fir: bool = lname.contains("fir")
			var is_rock: bool = lname.contains("rock")
			if not is_fir and not is_rock:
				continue

			var aabb: AABB = mi.get_aabb()
			var parent_n3: Node3D = mi.get_parent() as Node3D
			var world_scale_vec: Vector3 = _accumulated_scale(mi, world)
			var world_pos: Vector3 = _relative_transform(mi, world).origin

			var min_dist: float = _min_road_distance_xz(road, world_pos)
			if min_dist <= MIN_ROAD_CLEARANCE_M:
				var away: Vector3 = _direction_away_from_road(road, world_pos)
				var push: float = (MIN_ROAD_CLEARANCE_M + 1.2) - min_dist
				world_pos.x += away.x * push
				world_pos.z += away.z * push
				if parent_n3 != null:
					var inv: Transform3D = _relative_transform(parent_n3, world).affine_inverse()
					mi.position.x = (inv * world_pos).x
					mi.position.z = (inv * world_pos).z

			var radius: float = maxf(aabb.size.x * world_scale_vec.x, aabb.size.z * world_scale_vec.z) * 0.35
			var min_gh: float = _sample_min_ground_height(world, world_pos.x, world_pos.z, clampf(radius, 0.5, 2.5))
			var sink: float = 0.35 if is_fir else 0.32
			var target_world_y: float = min_gh - sink - aabb.position.y * world_scale_vec.y

			if parent_n3 != null and parent_n3 != world:
				var parent_xf: Transform3D = _relative_transform(parent_n3, world)
				var local_p: Vector3 = parent_xf.affine_inverse() * Vector3(world_pos.x, target_world_y, world_pos.z)
				mi.position.y = local_p.y
			else:
				mi.position.y = target_world_y

			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
			if is_fir:
				mi.visibility_range_end = 195.0
				_foliage_nodes.append(mi)
			else:
				mi.visibility_range_end = 220.0 if lname.contains("face") else 145.0
				_rock_nodes.append(mi)


func _scatter_hero_firs(
	world: Node3D,
	road: Array,
	variants: Array,
	rng: RandomNumberGenerator
) -> void:
	var n: int = road.size()
	var step: int = 10
	for idx in range(1, n, step):
		var side: float = 1.0 if ((idx / step) % 2 == 0) else -1.0
		var lateral: float = side * rng.randf_range(10.5, 19.0)
		var pos: Vector3 = _road_offset_pos(road, idx, lateral)
		if _min_road_distance_xz(road, pos) <= MIN_ROAD_CLEARANCE_M + 1.4:
			continue

		# Always use lightweight fir_tree_01_c_LOD0 (11k tris vs 96k/55k) for strong FPS on integrated GPUs.
		var v_idx: int = variants.size() - 1 if variants.size() >= 3 else (rng.randi() % variants.size())

		var entry: Dictionary = variants[v_idx]
		var mesh: Mesh = entry["mesh"]
		var aabb: AABB = entry["aabb"]

		var sc: float = rng.randf_range(0.85, 1.22)
		var sink: float = rng.randf_range(0.45, 0.72)
		var min_gh: float = _sample_min_ground_height(world, pos.x, pos.z, 1.8 * sc)
		var y: float = min_gh - sink - aabb.position.y * sc

		var mi := MeshInstance3D.new()
		mi.name = "HeroFir_%03d" % idx
		mi.mesh = mesh
		mi.position = Vector3(pos.x, y, pos.z)
		mi.rotation = Vector3(
			rng.randf_range(-0.035, 0.035),
			rng.randf_range(0.0, TAU),
			rng.randf_range(-0.035, 0.035)
		)
		mi.scale = Vector3(sc, sc, sc)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if ((idx / step) % 2 == 0) else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.visibility_range_end = 125.0
		_assets_root.add_child(mi)
		_foliage_nodes.append(mi)


func _scatter_moss_rocks(
	world: Node3D,
	road: Array,
	variants: Array,
	rng: RandomNumberGenerator
) -> void:
	var n: int = road.size()
	var step: int = 7
	for idx in range(3, n, step):
		var side: float = -1.0 if ((idx / step) % 2 == 0) else 1.0
		var lateral: float = side * rng.randf_range(8.8, 15.2)
		var pos: Vector3 = _road_offset_pos(road, idx, lateral)
		if _min_road_distance_xz(road, pos) <= MIN_ROAD_CLEARANCE_M + 0.6:
			continue

		var entry: Dictionary = variants[rng.randi() % variants.size()]
		var mesh: Mesh = entry["mesh"]
		var aabb: AABB = entry["aabb"]

		var base_sc: float = rng.randf_range(1.10, 2.05)
		var sx: float = base_sc * rng.randf_range(0.90, 1.12)
		var sy: float = base_sc * rng.randf_range(0.88, 1.15)
		var sz: float = base_sc * rng.randf_range(0.90, 1.12)
		var sink: float = rng.randf_range(0.28, 0.55)
		var fp_r: float = maxf(aabb.size.x * sx, aabb.size.z * sz) * 0.42
		var min_gh: float = _sample_min_ground_height(world, pos.x, pos.z, clampf(fp_r, 0.7, 2.6))
		var y: float = min_gh - sink - aabb.position.y * sy

		var mi := MeshInstance3D.new()
		mi.name = "MossRock_%03d" % idx
		mi.mesh = mesh
		mi.position = Vector3(pos.x, y, pos.z)
		mi.rotation = Vector3(
			rng.randf_range(-0.10, 0.10),
			rng.randf_range(0.0, TAU),
			rng.randf_range(-0.10, 0.10)
		)
		mi.scale = Vector3(sx, sy, sz)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		mi.visibility_range_end = 145.0
		_assets_root.add_child(mi)
		_rock_nodes.append(mi)


func _scatter_cliff_faces(
	world: Node3D,
	road: Array,
	variants: Array,
	rng: RandomNumberGenerator
) -> void:
	var n: int = road.size()
	var entry: Dictionary = variants[0]
	var mesh: Mesh = entry["mesh"]
	var aabb: AABB = entry["aabb"]

	var step: int = 14
	for idx in range(12, n, step):
		var road_p: Vector3 = road[idx]
		var r_vec: Vector3 = _road_right(road, idx)
		var left_p: Vector3 = road_p - r_vec * 14.0
		var right_p: Vector3 = road_p + r_vec * 14.0
		var hl: float = float(world.ground_height(left_p.x, left_p.z)) - road_p.y
		var hr: float = float(world.ground_height(right_p.x, right_p.z)) - road_p.y

		var best_dh: float = maxf(hl, hr)
		if best_dh < 1.25:
			continue

		var side: float = -1.0 if hl >= hr else 1.0
		var lateral: float = side * rng.randf_range(14.0, 21.0)
		var pos: Vector3 = _road_offset_pos(road, idx, lateral)
		if _min_road_distance_xz(road, pos) <= MIN_ROAD_CLEARANCE_M + 2.8:
			continue

		var sc: float = rng.randf_range(1.85, 2.65)
		var sy: float = sc * rng.randf_range(0.62, 0.80)
		var sink: float = rng.randf_range(1.45, 2.25)
		var min_gh: float = _sample_min_ground_height(world, pos.x, pos.z, 2.8)
		var y: float = min_gh - sink - aabb.position.y * sy

		var to_road: Vector3 = Vector3(road_p.x - pos.x, 0.0, road_p.z - pos.z)
		var yaw: float = atan2(to_road.x, to_road.z) + rng.randf_range(-0.24, 0.24)

		var mi := MeshInstance3D.new()
		mi.name = "CliffFace_%03d" % idx
		mi.mesh = mesh
		mi.position = Vector3(pos.x, y, pos.z)
		mi.rotation = Vector3(rng.randf_range(-0.05, 0.05), yaw, rng.randf_range(-0.05, 0.05))
		mi.scale = Vector3(sc, sy, sc)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		mi.visibility_range_end = 245.0
		_assets_root.add_child(mi)
		_rock_nodes.append(mi)


func _extract_mesh_variants(path: String) -> Array:
	var out: Array = []
	if not ResourceLoader.exists(path):
		return out
	var packed: PackedScene = load(path) as PackedScene
	if packed == null:
		return out
	var inst: Node = packed.instantiate()
	if inst == null:
		return out
	for child_var in inst.find_children("*", "MeshInstance3D", true, false):
		var mi: MeshInstance3D = child_var as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		out.append({
			"name": mi.name,
			"mesh": mi.mesh,
			"aabb": mi.get_aabb(),
		})
	inst.free()
	return out


func _sample_min_ground_height(world: Node3D, cx: float, cz: float, radius: float) -> float:
	var h0: float = float(world.ground_height(cx, cz))
	var h1: float = float(world.ground_height(cx + radius, cz))
	var h2: float = float(world.ground_height(cx - radius, cz))
	var h3: float = float(world.ground_height(cx, cz + radius))
	var h4: float = float(world.ground_height(cx, cz - radius))
	return minf(h0, minf(minf(h1, h2), minf(h3, h4)))


func _road_right(road: Array, idx: int) -> Vector3:
	var n: int = road.size()
	var prev_p: Vector3 = road[(idx - 1 + n) % n]
	var next_p: Vector3 = road[(idx + 1) % n]
	var t: Vector3 = (next_p - prev_p).normalized()
	return Vector3(t.z, 0.0, -t.x).normalized()


func _road_offset_pos(road: Array, idx: int, lateral: float) -> Vector3:
	var p: Vector3 = road[idx]
	var r: Vector3 = _road_right(road, idx)
	return p + r * lateral


func _min_road_distance_xz(road: Array, pos: Vector3) -> float:
	var min_d2: float = 1e12
	var px: float = pos.x
	var pz: float = pos.z
	for rp_var in road:
		var rp: Vector3 = rp_var as Vector3
		var dx: float = px - rp.x
		var dz: float = pz - rp.z
		var d2: float = dx * dx + dz * dz
		if d2 < min_d2:
			min_d2 = d2
	return sqrt(min_d2)


func _direction_away_from_road(road: Array, pos: Vector3) -> Vector3:
	var best_d2: float = 1e12
	var nearest: Vector3 = pos
	for rp_var in road:
		var rp: Vector3 = rp_var as Vector3
		var dx: float = pos.x - rp.x
		var dz: float = pos.z - rp.z
		var d2: float = dx * dx + dz * dz
		if d2 < best_d2:
			best_d2 = d2
			nearest = rp
	var v := Vector3(pos.x - nearest.x, 0.0, pos.z - nearest.z)
	if v.length_squared() < 0.0001:
		return Vector3.RIGHT
	return v.normalized()


func _relative_transform(node: Node3D, stop_at: Node3D) -> Transform3D:
	var xf := Transform3D.IDENTITY
	var cur: Node = node
	while cur != null and cur != stop_at:
		if cur is Node3D:
			xf = (cur as Node3D).transform * xf
		cur = cur.get_parent()
	return xf


func _accumulated_scale(node: Node3D, stop_at: Node3D) -> Vector3:
	var sc := Vector3.ONE
	var cur: Node = node
	while cur != null and cur != stop_at:
		if cur is Node3D:
			sc *= (cur as Node3D).scale
		cur = cur.get_parent()
	return sc


func _mesh_min_y(mesh: Mesh, xf: Transform3D) -> float:
	var min_y: float = 1e9
	var found: bool = false
	for s in range(mesh.get_surface_count()):
		var arrays: Array = mesh.surface_get_arrays(s)
		if arrays.size() <= Mesh.ARRAY_VERTEX:
			continue
		var verts_var: Variant = arrays[Mesh.ARRAY_VERTEX]
		if not (verts_var is PackedVector3Array):
			continue
		var verts: PackedVector3Array = verts_var as PackedVector3Array
		for v in verts:
			var wy: float = (xf * v).y
			if wy < min_y:
				min_y = wy
				found = true
	if not found:
		var box: AABB = xf * mesh.get_aabb()
		return box.position.y
	return min_y
