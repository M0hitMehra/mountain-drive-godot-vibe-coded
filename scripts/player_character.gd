extends CharacterBody3D
## Playable GTA-style 3D On-Foot Character Controller (Godot 4.8 + Jolt Physics)
## Uses rigged PBR human GLB with skeletal animations: Idle, Walk, Run
## Features: Jump, Auto-Vault over fences/car hood, Crouch, Rain Wetting, Off-Road Dirt, Puddle Splashes

const WALK_SPEED := 3.6
const RUN_SPEED := 8.2
const CROUCH_SPEED := 2.1
const JUMP_VEL := 7.8
const GRAVITY := 19.6
const STAMINA_DRAIN_SPRINT := 9.5
const STAMINA_REGEN_IDLE := 18.0
const STAMINA_REGEN_WALK := 9.0
const STAMINA_JUMP_COST := 12.0
const CLIMB_SPEED := 2.6
const SHIMMY_SPEED := 2.0
const CLIMB_WALL_OFFSET := 0.42
const STAMINA_CLIMB_DRAIN := 5.5
const STEP_HEIGHT := 0.45

func get_step_height() -> float:
	return STEP_HEIGHT

const RGBMoCapReceiverScript = preload("res://addons/rgbmocap_godot/rgbmocap_receiver.gd")

var model_root: Node3D
var anim_player: AnimationPlayer
var ual_loaded := false
var mixamo_loaded := false
var rgbmocap_receiver: Node
var _skeleton: Skeleton3D
var _bones: Dictionary = {}
var _external_pose: String = "none"
var _external_pose_weight: float = 0.0
var _pose_blend_air: float = 0.0
var _pose_blend_ext: float = 0.0
var col_shape: CollisionShape3D
var body_mats: Array[StandardMaterial3D] = []
var base_albedos: Array[Color] = []
var puddle_splash: GPUParticles3D
var dirt_dust: GPUParticles3D

var current_anim := ""
var crouch_blend := 0.0
var wet_level := 0.0
var dirt_level := 0.0
var stamina := 100.0
var exhausted := false
var player_health := 100.0
var hurt_timer := 0.0
var turn_lean := 0.0
var pitch_lean := 0.0
var breath_phase := 0.0
var on_car_surface := false
var step_timer := 0.0
var step_is_left := false
var cam_yaw := 0.0
var cam_pitch := 0.24
var is_active := false
var decal_pool = null
var splash_fx = null
var current_surface_id := "asphalt"
var _slope_quat := Quaternion.IDENTITY

# Universal Climbing & Mantling state machine (inspired by AC / Uncharted / Onyx Godot 4 systems)
var climb_state := "none" # none | climb_idle | climb_move | climb_shimmy | climb_mantle
var climb_normal := Vector3.BACK
var climb_point := Vector3.ZERO
var climb_top_y := 0.0
var climb_base_y := 0.0
var climb_kind := ""
var climb_phase := 0.0
var climb_cooldown := 0.0
var mantle_t := 0.0
var mantle_start := Vector3.ZERO
var mantle_end := Vector3.ZERO
var near_climb_prompt := false
var _pose_blend_climb := 0.0
var action_clip := ""
var action_timer := 0.0
var _prev_ground_y := 0.0
var _punch_toggle := false
var _q_was_down := false
var _x_was_down := false

func trigger_action_clip(clip: String, duration: float = 0.55) -> void:
	if anim_player == null:
		return
	var target := clip
	if ual_loaded and anim_player.has_animation("ual/" + clip):
		target = "ual/" + clip
	if anim_player.has_animation(target):
		action_clip = target
		action_timer = duration
		current_anim = ""
		_play_anim(target, 0.08)

func _ready() -> void:
	collision_layer = 8
	collision_mask = 1
	floor_snap_length = 0.25

	col_shape = CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.34
	cap.height = 1.75
	col_shape.shape = cap
	col_shape.position = Vector3(0.0, 0.88, 0.0)
	add_child(col_shape)

	var packed := preload("res://assets/player_character.glb") as PackedScene
	if packed != null:
		model_root = packed.instantiate() as Node3D
		model_root.rotation.y = 0.0 # Soldier.glb already faces -Z forward in Godot!
		add_child(model_root)
		for ap in model_root.find_children("*", "AnimationPlayer", true, false):
			anim_player = ap as AnimationPlayer
			break
		if anim_player != null:
			for anim_name in ["Idle", "Walk", "Run"]:
				if anim_player.has_animation(anim_name):
					var anim := anim_player.get_animation(anim_name)
					if anim != null:
						anim.loop_mode = Animation.LOOP_LINEAR
			# Load all 46 REAL CC0 Quaternius Universal Animation Library mocap clips retargeted onto mixamorig_*!
			if ResourceLoader.exists("res://assets/anims/ual_mixamo_lib.res"):
				var ual_lib := load("res://assets/anims/ual_mixamo_lib.res") as AnimationLibrary
				if ual_lib != null and not anim_player.has_animation_library("ual"):
					anim_player.add_animation_library("ual", ual_lib)
					ual_loaded = true
					print("[PlayerCharacter] Loaded %d real CC0 UAL mocap clips" % ual_lib.get_animation_list().size())
			# Load all 11 REAL Mixamo FBX mocap clips (Climbing, Climbing_Ladder, Hanging_Idle, Stairs, Driving, Entering/Exiting Car!)
			if ResourceLoader.exists("res://assets/anims/mixamo_lib.res"):
				var mix_lib := load("res://assets/anims/mixamo_lib.res") as AnimationLibrary
				if mix_lib != null and not anim_player.has_animation_library("mixamo"):
					anim_player.add_animation_library("mixamo", mix_lib)
					mixamo_loaded = true
					print("[PlayerCharacter] Loaded %d real Mixamo mocap clips (Climb, Ladder, Hanging, Stairs, Car Enter/Exit, Driving)" % mix_lib.get_animation_list().size())
			_play_anim("Idle", 0.1)
		# Attach toyxyz_RGBMocap live receiver (listens passively on 127.0.0.1:49168)
		rgbmocap_receiver = RGBMoCapReceiverScript.new()
		rgbmocap_receiver.auto_start_server = true
		add_child(rgbmocap_receiver)
		for sk in model_root.find_children("*", "Skeleton3D", true, false):
			_skeleton = sk as Skeleton3D
			var mapped: int = int(rgbmocap_receiver.bind_skeleton(_skeleton))
			_cache_procedural_bones(_skeleton)
			print("[PlayerCharacter] RGBMoCap bound %d Mixamo joints on %s" % [mapped, sk.name])
			break
		# Enable crisp real-time shadows on every mesh & clone materials for rain wetting / dirt tint
		body_mats.clear()
		base_albedos.clear()
		for mi in model_root.find_children("*", "MeshInstance3D", true, false):
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
			if mi.mesh == null: continue
			for s in range(mi.mesh.get_surface_count()):
				var mat: Material = mi.get_active_material(s)
				if mat is StandardMaterial3D:
					var dup := (mat as StandardMaterial3D).duplicate() as StandardMaterial3D
					mi.set_surface_override_material(s, dup)
					body_mats.append(dup)
					base_albedos.append(dup.albedo_color)

	# Grounded soft AO contact shadow quad directly under character boots
	var ao_grad := Gradient.new()
	ao_grad.offsets = PackedFloat32Array([0.0, 0.55, 1.0])
	ao_grad.colors = PackedColorArray([Color(0.0, 0.0, 0.0, 0.58), Color(0.0, 0.0, 0.0, 0.28), Color(0.0, 0.0, 0.0, 0.0)])
	var ao_tex := GradientTexture2D.new()
	ao_tex.width = 64; ao_tex.height = 64
	ao_tex.fill = GradientTexture2D.FILL_RADIAL
	ao_tex.fill_from = Vector2(0.5, 0.5); ao_tex.fill_to = Vector2(0.5, 0.0)
	ao_tex.gradient = ao_grad
	var ao_mat := StandardMaterial3D.new()
	ao_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ao_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	ao_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	ao_mat.albedo_texture = ao_tex
	var ao_plane := PlaneMesh.new()
	ao_plane.size = Vector2(0.95, 0.95)
	ao_plane.material = ao_mat
	var ao_inst := MeshInstance3D.new()
	ao_inst.name = "CharContactShadow"
	ao_inst.mesh = ao_plane
	ao_inst.position = Vector3(0.0, 0.025, 0.0)
	ao_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(ao_inst)

	_setup_foot_fx()
	visible = false

func _setup_foot_fx() -> void:
	# Soft radial watery splash droplets (never blocky squares; only fires when inside actual puddle!)
	puddle_splash = GPUParticles3D.new()
	puddle_splash.name = "PlayerPuddleSplash"
	puddle_splash.position = Vector3(0.0, 0.05, 0.0)
	puddle_splash.amount = 28
	puddle_splash.lifetime = 0.34
	puddle_splash.local_coords = false
	puddle_splash.emitting = false
	var ps_proc := ParticleProcessMaterial.new()
	ps_proc.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_RING
	ps_proc.emission_ring_axis = Vector3.UP
	ps_proc.emission_ring_height = 0.04
	ps_proc.emission_ring_radius = 0.24
	ps_proc.emission_ring_inner_radius = 0.10
	ps_proc.direction = Vector3(0.0, 1.0, 0.0)
	ps_proc.spread = 48.0
	ps_proc.initial_velocity_min = 1.4
	ps_proc.initial_velocity_max = 2.9
	ps_proc.gravity = Vector3(0.0, -10.5, 0.0)
	puddle_splash.process_material = ps_proc
	var ps_grad := Gradient.new()
	ps_grad.offsets = PackedFloat32Array([0.0, 0.45, 1.0])
	ps_grad.colors = PackedColorArray([Color(0.82, 0.90, 0.98, 0.55), Color(0.75, 0.86, 0.96, 0.28), Color(0.72, 0.84, 0.94, 0.0)])
	var ps_tex := GradientTexture2D.new()
	ps_tex.width = 32; ps_tex.height = 32
	ps_tex.fill = GradientTexture2D.FILL_RADIAL
	ps_tex.fill_from = Vector2(0.5, 0.5); ps_tex.fill_to = Vector2(0.5, 0.0)
	ps_tex.gradient = ps_grad
	var ps_mesh := QuadMesh.new()
	ps_mesh.size = Vector2(0.32, 0.36)
	var ps_mat := StandardMaterial3D.new()
	ps_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ps_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	if ResourceLoader.exists("res://assets/splash/dirt_03.png"):
		ps_mat.albedo_texture = load("res://assets/splash/dirt_03.png") as Texture2D
	else:
		ps_mat.albedo_texture = ps_tex
	ps_mat.albedo_color = Color(0.88, 0.94, 1.0, 0.72)
	ps_mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	ps_mesh.material = ps_mat
	puddle_splash.draw_pass_1 = ps_mesh
	add_child(puddle_splash)

	# Earthy off-road footstep dust
	dirt_dust = GPUParticles3D.new()
	dirt_dust.name = "PlayerDirtDust"
	dirt_dust.position = Vector3(0.0, 0.08, 0.0)
	dirt_dust.amount = 24
	dirt_dust.lifetime = 0.55
	dirt_dust.local_coords = false
	dirt_dust.emitting = false
	var dd_proc := ParticleProcessMaterial.new()
	dd_proc.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	dd_proc.emission_sphere_radius = 0.28
	dd_proc.direction = Vector3(0.0, 0.6, 0.0)
	dd_proc.spread = 60.0
	dd_proc.initial_velocity_min = 0.6
	dd_proc.initial_velocity_max = 1.6
	dd_proc.gravity = Vector3(0.0, -0.4, 0.0)
	dirt_dust.process_material = dd_proc
	var dd_mesh := QuadMesh.new()
	dd_mesh.size = Vector2(0.28, 0.28)
	var dd_mat := StandardMaterial3D.new()
	dd_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	dd_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	dd_mat.albedo_color = Color(0.56, 0.44, 0.30, 0.36)
	dd_mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	dd_mesh.material = dd_mat
	dirt_dust.draw_pass_1 = dd_mesh
	add_child(dirt_dust)

func _cache_procedural_bones(sk: Skeleton3D) -> void:
	_bones.clear()
	if sk == null:
		return
	for short_name in ["Spine", "Spine1", "Head", "LeftArm", "LeftForeArm", "RightArm", "RightForeArm", "LeftUpLeg", "LeftLeg", "RightUpLeg", "RightLeg"]:
		var idx := sk.find_bone("mixamorig_" + short_name)
		if idx < 0:
			idx = sk.find_bone("mixamorig:" + short_name)
		if idx < 0:
			idx = sk.find_bone(short_name)
		if idx >= 0:
			_bones[short_name] = idx

func set_external_pose(pose_name: String, weight: float) -> void:
	_external_pose = pose_name
	_external_pose_weight = clampf(weight, 0.0, 1.0)
	if mixamo_loaded and anim_player != null:
		if pose_name == "entry_open" or pose_name == "entry_climb":
			_play_anim("mixamo/Entering_Car", 0.10, 2.8)
		elif pose_name == "exit_climb":
			_play_anim("mixamo/Exiting_Car", 0.10, 3.0)
		elif pose_name == "driving":
			_play_anim("mixamo/Driving", 0.12, 1.0)
		elif pose_name == "none":
			anim_player.speed_scale = 1.0

func _add_bone_euler(short_name: String, euler: Vector3, weight: float) -> void:
	if _skeleton == null or weight <= 0.005 or not _bones.has(short_name):
		return
	var bi: int = int(_bones[short_name])
	var cur_q := _skeleton.get_bone_pose_rotation(bi)
	var add_q := Quaternion.from_euler(euler * weight)
	_skeleton.set_bone_pose_rotation(bi, (cur_q * add_q).normalized())

func _process(_dt: float) -> void:
	# AnimationPlayer owns ALL real CC0 mocap clips directly (NO broken _add_bone_euler() overwrite hack!)
	if action_timer > 0.0:
		action_timer = maxf(0.0, action_timer - _dt)
		if action_timer <= 0.0:
			action_clip = ""

func _play_anim(anim_name: String, blend_t: float = 0.18, spd: float = 1.0) -> void:
	if anim_player == null:
		return
	anim_player.speed_scale = spd
	if current_anim == anim_name:
		return
	if anim_player.has_animation(anim_name):
		anim_player.play(anim_name, blend_t)
		current_anim = anim_name

func activate_at(pos: Vector3, yaw: float, inherit_vel: Vector3 = Vector3.ZERO) -> void:
	is_active = true
	visible = true
	global_position = pos
	rotation.y = yaw
	cam_yaw = yaw
	cam_pitch = 0.24
	velocity = Vector3(inherit_vel.x * 0.65, 0.0, inherit_vel.z * 0.65)
	_play_anim("Idle", 0.05)

func deactivate() -> void:
	is_active = false
	visible = false
	climb_state = "none"
	near_climb_prompt = false
	if is_instance_valid(puddle_splash): puddle_splash.emitting = false
	if is_instance_valid(dirt_dust): dirt_dust.emitting = false

func probe_jolt_ledge(origin: Vector3, fwd: Vector3) -> Dictionary:
	if not is_inside_tree() or get_world_3d() == null:
		return {"hit": false}
	var space := get_world_3d().direct_space_state
	if space == null:
		return {"hit": false}
	var fdir := Vector3(fwd.x, 0.0, fwd.z)
	if fdir.length_squared() < 0.001:
		fdir = Vector3.FORWARD
	fdir = fdir.normalized()

	# Ray 1: Chest ray (+1.05m) with waist fallback (+0.65m) against REAL polygon trimesh geometry (layer 2)
	var h1 := {}
	for ray_h in [1.05, 0.65]:
		var rf := origin + Vector3.UP * float(ray_h)
		var q1 := PhysicsRayQueryParameters3D.create(rf, rf + fdir * 1.65)
		q1.collision_mask = 2
		h1 = space.intersect_ray(q1)
		if not h1.is_empty():
			break
	if h1.is_empty():
		return {"hit": false}
	var hit_p: Vector3 = h1.position
	var hit_n: Vector3 = (h1.normal as Vector3).normalized()
	if hit_n.y > 0.72:
		return {"hit": false} # Flat slope -> walkable, not a vertical climb face

	# Ray 2: Head clear check (does the polygon ledge end above player's hands?)
	var head_from := origin + Vector3.UP * 1.95
	var q2 := PhysicsRayQueryParameters3D.create(head_from, head_from + fdir * 1.75)
	q2.collision_mask = 2
	var h2 := space.intersect_ray(q2)
	var has_ledge := h2.is_empty()

	# Ray 3: Downward edge probe onto exact real triangle top surface!
	var top_y := origin.y + 4.5
	var ledge_from := Vector3(hit_p.x - hit_n.x * 0.35, origin.y + 2.8, hit_p.z - hit_n.z * 0.35)
	var q3 := PhysicsRayQueryParameters3D.create(ledge_from, Vector3(ledge_from.x, origin.y + 0.08, ledge_from.z))
	q3.collision_mask = 3
	var h3 := space.intersect_ray(q3)
	if not h3.is_empty() and (h3.normal as Vector3).y >= 0.55:
		top_y = float(h3.position.y)
		has_ledge = true
	return {"hit": true, "kind": "trimesh", "point": Vector3(hit_p.x, origin.y, hit_p.z), "normal": Vector3(hit_n.x, 0.0, hit_n.z).normalized(), "top_y": top_y, "base_y": origin.y - 0.1, "has_ledge": has_ledge}

func try_start_climb(world, car_pos: Vector3) -> bool:
	if exhausted:
		return false
	var fwd := Vector3(-sin(rotation.y), 0.0, -cos(rotation.y))

	# 1. Check real steel rung ladders FIRST (Jolt collision layer 16!)
	if is_inside_tree() and get_world_3d() != null:
		var space := get_world_3d().direct_space_state
		if space != null:
			var lq := PhysicsRayQueryParameters3D.create(global_position + Vector3.UP * 1.0, global_position + Vector3.UP * 1.0 + fwd * 1.65)
			lq.collision_mask = 16
			var lhit := space.intersect_ray(lq)
			if not lhit.is_empty() and lhit.collider != null and (lhit.collider as Node).has_meta("is_ladder"):
				var lc := lhit.collider as Node
				climb_normal = (lc.get_meta("normal") as Vector3).normalized()
				climb_point = lc.get_meta("anchor") as Vector3
				climb_top_y = float(lc.get_meta("top_y"))
				climb_base_y = float(lc.get_meta("bottom_y"))
				climb_kind = "ladder"
				climb_state = "climb_ladder"
				climb_phase = 0.0
				velocity = Vector3.ZERO
				rotation.y = atan2(climb_normal.x, climb_normal.z)
				global_position.x = climb_point.x + climb_normal.x * CLIMB_WALL_OFFSET
				global_position.z = climb_point.z + climb_normal.z * CLIMB_WALL_OFFSET
				_play_anim("Idle", 0.10)
				return true

	# 2. Check REAL polygon trimesh faces & exact ledges via 3-ray Jolt probe (buildings, rocks, stairs, walls!)
	var tri_hit := probe_jolt_ledge(global_position, fwd)
	if bool(tri_hit.get("hit", false)):
		climb_normal = (tri_hit["normal"] as Vector3).normalized()
		climb_point = tri_hit["point"] as Vector3
		climb_top_y = float(tri_hit["top_y"])
		climb_base_y = float(tri_hit["base_y"])
		climb_kind = "trimesh"
		climb_phase = 0.0
		climb_state = "climb_idle"
		velocity = Vector3.ZERO
		rotation.y = atan2(climb_normal.x, climb_normal.z)
		global_position.x = climb_point.x + climb_normal.x * CLIMB_WALL_OFFSET
		global_position.z = climb_point.z + climb_normal.z * CLIMB_WALL_OFFSET
		_play_anim("Idle", 0.12)
		return true

	# 3. Fallback for dynamic car & MultiMesh tree trunks
	if world == null or not world.has_method("query_climbable_surface"):
		return false
	var hit: Dictionary = world.query_climbable_surface(global_position, fwd, 1.55, car_pos)
	if not bool(hit.get("hit", false)):
		return false
	climb_normal = (hit["normal"] as Vector3).normalized()
	climb_point = hit["point"] as Vector3
	climb_top_y = float(hit["top_y"])
	climb_base_y = float(hit["base_y"])
	climb_kind = str(hit["kind"])
	climb_phase = 0.0
	climb_state = "climb_idle"
	velocity = Vector3.ZERO
	rotation.y = atan2(climb_normal.x, climb_normal.z)
	global_position.x = climb_point.x + climb_normal.x * CLIMB_WALL_OFFSET
	global_position.z = climb_point.z + climb_normal.z * CLIMB_WALL_OFFSET
	_play_anim("Idle", 0.12)
	return true

func step_climb_input(dt: float, fwd_in: float, right_in: float, jump_pressed: bool, drop_pressed: bool, world) -> void:
	if climb_state == "none":
		return
	if climb_state == "climb_mantle":
		mantle_t = minf(1.0, mantle_t + dt / 0.42)
		var eased := 1.0 - pow(1.0 - mantle_t, 3.0)
		var pos := mantle_start.lerp(mantle_end, eased)
		pos.y += sin(mantle_t * PI) * 0.28
		global_position = pos
		if mantle_t >= 1.0:
			climb_state = "none"
			climb_cooldown = 0.28
			velocity = Vector3.ZERO
		return
	if drop_pressed:
		climb_state = "none"
		climb_cooldown = 0.28
		velocity = climb_normal * 1.6
		return
	if climb_kind == "ladder":
		# Dedicated steel rung ladder climbing!
		if absf(fwd_in) > 0.1:
			global_position.y += fwd_in * (CLIMB_SPEED * 1.1) * dt
			stamina = maxf(0.0, stamina - STAMINA_CLIMB_DRAIN * 0.55 * dt)
		rotation.y = atan2(climb_normal.x, climb_normal.z)
		if global_position.y >= climb_top_y - 0.35 and (fwd_in > 0.1 or jump_pressed):
			climb_state = "climb_mantle"
			mantle_t = 0.0
			mantle_start = global_position
			mantle_end = Vector3(climb_point.x - climb_normal.x * 0.65, climb_top_y + 0.05, climb_point.z - climb_normal.z * 0.65)
			return
		if global_position.y <= climb_base_y + 0.02 and fwd_in < -0.1:
			climb_state = "none"
			climb_cooldown = 0.25
		return
	# Wall-jump away if pressing Space mid-wall (below ledge mantle threshold)
	if jump_pressed and (global_position.y + 1.75 < climb_top_y - 0.45):
		climb_state = "none"
		climb_cooldown = 0.35
		velocity = climb_normal * 4.8 + Vector3.UP * (JUMP_VEL * 0.88)
		rotation.y = atan2(-climb_normal.x, -climb_normal.z)
		return
	# Auto-mantle cleanly onto the standable top when reaching the ledge!
	if (global_position.y + 1.75 >= climb_top_y - 0.45) and (fwd_in > 0.15 or jump_pressed):
		climb_state = "climb_mantle"
		mantle_t = 0.0
		mantle_start = global_position
		mantle_end = Vector3(climb_point.x - climb_normal.x * 0.62, climb_top_y + 0.05, climb_point.z - climb_normal.z * 0.62)
		return

	var tangent := Vector3(climb_normal.z, 0.0, -climb_normal.x).normalized()
	if absf(fwd_in) > 0.1:
		climb_state = "climb_move"
		climb_phase += dt * 7.5 * signf(fwd_in)
		global_position.y += fwd_in * CLIMB_SPEED * dt
		stamina = maxf(0.0, stamina - STAMINA_CLIMB_DRAIN * dt)
	elif absf(right_in) > 0.1:
		climb_state = "climb_shimmy"
		climb_phase += dt * 6.8 * signf(right_in)
		var move_v := tangent * right_in * SHIMMY_SPEED * dt
		global_position += move_v
		climb_point += move_v
		stamina = maxf(0.0, stamina - STAMINA_CLIMB_DRAIN * 0.6 * dt)
	else:
		climb_state = "climb_idle"

	rotation.y = atan2(climb_normal.x, climb_normal.z)
	global_position.y = clampf(global_position.y, climb_base_y, climb_top_y - 0.35)
	if global_position.y <= float(world.ground_height(global_position.x, global_position.z)) + 0.02 and fwd_in < -0.1:
		climb_state = "none"
		climb_cooldown = 0.25
		velocity = Vector3.ZERO
	if stamina <= 1.0:
		exhausted = true
		climb_state = "none"
		climb_cooldown = 0.45

func step_on_foot(dt: float, world, car_pos: Vector3, weather: float, puddle_level: float, daylight: float) -> void:
	if not is_active:
		return
	climb_cooldown = maxf(0.0, climb_cooldown - dt)

	# Read movement input relative to player orbit camera
	var fwd_in := (1.0 if Input.is_physical_key_pressed(KEY_W) or Input.is_key_pressed(KEY_UP) else 0.0) - (1.0 if Input.is_physical_key_pressed(KEY_S) or Input.is_key_pressed(KEY_DOWN) else 0.0)
	var right_in := (1.0 if Input.is_physical_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT) else 0.0) - (1.0 if Input.is_physical_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT) else 0.0)
	var sprinting_req := Input.is_physical_key_pressed(KEY_SHIFT)
	var crouching := Input.is_physical_key_pressed(KEY_C)
	var jump_pressed := Input.is_physical_key_pressed(KEY_SPACE)
	var climb_key := Input.is_physical_key_pressed(KEY_E)

	# Active climbing state plays REAL Mixamo climbing/ladder/hanging/mantle mocap clips!
	if climb_state != "none":
		near_climb_prompt = false
		step_climb_input(dt, fwd_in, right_in, jump_pressed, crouching, world)
		if mixamo_loaded:
			if climb_state == "climb_mantle":
				_play_anim("mixamo/Climbing", 0.08, 1.35)
			elif climb_state == "climb_ladder":
				if absf(fwd_in) > 0.1:
					_play_anim("mixamo/Climbing_Ladder", 0.08, 1.25 if fwd_in > 0.0 else -1.1)
				else:
					_play_anim("mixamo/Hanging_Idle", 0.12, 1.0)
			elif climb_state == "climb_move" or climb_state == "climb_shimmy":
				_play_anim("mixamo/Climbing", 0.10, 1.15 if fwd_in >= 0.0 else -0.95)
			else:
				_play_anim("mixamo/Hanging_Idle", 0.14, 1.0)
		elif ual_loaded:
			if climb_state == "climb_mantle":
				_play_anim("ual/Interact", 0.08, 1.0)
			elif climb_state == "climb_move" or climb_state == "climb_shimmy" or (climb_state == "climb_ladder" and absf(fwd_in) > 0.1):
				_play_anim("ual/Push", 0.10, 1.0)
			else:
				_play_anim("ual/Crouch_Idle", 0.12, 1.0)
		if model_root != null:
			model_root.basis = Basis.IDENTITY
		breath_phase = fposmod(breath_phase + 2.6 * dt, TAU)
		return

	# Check nearby climbable object for contextual prompt + E/Space latch!
	var look_fwd := Vector3(-sin(rotation.y), 0.0, -cos(rotation.y))
	near_climb_prompt = false
	if climb_cooldown <= 0.0 and world != null and world.has_method("query_climbable_surface"):
		var probe: Dictionary = world.query_climbable_surface(global_position, look_fwd, 1.55, car_pos)
		if bool(probe.get("hit", false)):
			near_climb_prompt = true
			if climb_key or (jump_pressed and fwd_in > 0.2):
				if try_start_climb(world, car_pos):
					return

	var cam_fwd := Vector3(-sin(cam_yaw), 0.0, -cos(cam_yaw))
	var cam_right := Vector3(cos(cam_yaw), 0.0, -sin(cam_yaw))
	var move_dir := (cam_fwd * fwd_in + cam_right * right_in)
	var moving := move_dir.length_squared() > 0.01
	if moving:
		move_dir = move_dir.normalized()

	# Stamina & exhaustion gating (CEO lock: 9.5/s drain, 15% lockout, 28% unlock)
	var sprinting := sprinting_req and moving and (not crouching) and (not exhausted) and stamina > 1.0
	if sprinting:
		stamina = maxf(0.0, stamina - STAMINA_DRAIN_SPRINT * dt)
		if stamina <= 15.0:
			exhausted = true
	else:
		stamina = minf(100.0, stamina + (STAMINA_REGEN_WALK if moving else STAMINA_REGEN_IDLE) * dt)
		if exhausted and stamina >= 28.0:
			exhausted = false

	# Injury slows movement slightly & regenerates slowly after 4s unhurt
	hurt_timer = maxf(0.0, hurt_timer - dt)
	if hurt_timer <= 0.0 and player_health < 100.0:
		player_health = minf(100.0, player_health + 6.5 * dt)
	var injury_mult := lerpf(0.76, 1.0, clampf(player_health / 60.0, 0.0, 1.0))
	var near_surf = world.find_closest_road(global_position)
	var surf_pre: Dictionary = world.get_surface_info(global_position, near_surf.lateral)
	current_surface_id = str(surf_pre.get("id", "asphalt"))
	var foot_drag := float(surf_pre.get("foot_drag", 1.0))

	var target_spd := (CROUCH_SPEED if crouching else (RUN_SPEED if sprinting else WALK_SPEED)) * injury_mult * foot_drag
	var target_vel_xz := move_dir * target_spd if moving else Vector3.ZERO
	# Grounded exponential inertia (weighty acceleration & settle after stop)
	var accel_rate := 8.5 if moving else 11.5
	velocity.x = lerpf(velocity.x, target_vel_xz.x, minf(1.0, dt * accel_rate))
	velocity.z = lerpf(velocity.z, target_vel_xz.z, minf(1.0, dt * accel_rate))

	# Ground height: support standing on terrain, paved road, EVERY climbed object top, OR car hood/roof!
	var ground_y := float(world.get_surface_top_at(global_position.x, global_position.z, global_position.y)) + 0.05 if world.has_method("get_surface_top_at") else (float(world.ground_height(global_position.x, global_position.z)) + 0.05)
	var near = world.find_closest_road(global_position)
	if absf(near.lateral) <= 6.2:
		ground_y = maxf(ground_y, near.pos.y + 0.04)
	# Standable car roof/hood check (jump onto car!)
	var cdx := global_position.x - car_pos.x
	var cdz := global_position.z - car_pos.z
	var on_car_now := false
	if (cdx * cdx + cdz * cdz) < 4.8 and global_position.y >= car_pos.y + 0.95:
		ground_y = maxf(ground_y, car_pos.y + 1.38)
		on_car_now = true
	on_car_surface = on_car_now

	var grounded := global_position.y <= ground_y + 0.08
	if grounded:
		global_position.y = ground_y
		if velocity.y < 0.0:
			velocity.y = 0.0
		if jump_pressed and stamina >= STAMINA_JUMP_COST:
			# Auto-vault higher if jumping right next to guardrail or car!
			var near_fence: bool = absf(absf(near.lateral) - 6.8) < 1.35
			var near_car: bool = (cdx * cdx + cdz * cdz) < 6.8
			velocity.y = JUMP_VEL * (1.28 if (near_fence or near_car) else 1.0)
			stamina = maxf(0.0, stamina - STAMINA_JUMP_COST)
	else:
		velocity.y -= GRAVITY * dt

	global_position += velocity * dt
	if global_position.y < ground_y:
		global_position.y = ground_y
		velocity.y = 0.0

	# Solid tree-trunk & town-building collisions + world bounds on foot!
	var tree_hit: Dictionary = world.check_tree_collision(global_position.x, global_position.z, 0.45)
	if bool(tree_hit["hit"]):
		var tn: Vector3 = tree_hit["normal"]
		var pen: float = float(tree_hit["penetration"])
		global_position.x += tn.x * pen
		global_position.z += tn.z * pen
	var bldg_hit: Dictionary = world.check_prop_collision(global_position.x, global_position.z, 0.48) if world.has_method("check_prop_collision") else world.check_building_collision(global_position.x, global_position.z, 0.48)
	if bool(bldg_hit["hit"]):
		var bn: Vector3 = bldg_hit["normal"]
		var b_pen: float = float(bldg_hit["penetration"])
		global_position.x += bn.x * b_pen
		global_position.z += bn.z * b_pen
	var p_clamped: Vector3 = world.clamp_to_world_bounds(global_position, 32.0)
	global_position.x = p_clamped.x
	global_position.z = p_clamped.z

	# Smoothly face movement direction & lean into turns / sprint (GTA weight & inertia)
	var prev_yaw := rotation.y
	if moving:
		var target_yaw := atan2(-move_dir.x, -move_dir.z)
		rotation.y = lerp_angle(rotation.y, target_yaw, minf(1.0, dt * 10.5))
	var yaw_delta := wrapf(rotation.y - prev_yaw, -PI, PI) / maxf(dt, 0.001)
	turn_lean = lerpf(turn_lean, clampf(-yaw_delta * 0.045, -0.18, 0.18), minf(1.0, dt * 8.0))
	var h_speed_raw := Vector2(velocity.x, velocity.z).length()
	pitch_lean = lerpf(pitch_lean, clampf(h_speed_raw * 0.015, 0.0, 0.12), minf(1.0, dt * 7.0))

	# Real capsule crouch resizing (1.75m stand <-> 1.18m crouch) instead of crude squash
	var target_crouch := 1.0 if crouching else 0.0
	crouch_blend = lerpf(crouch_blend, target_crouch, minf(1.0, dt * 10.0))
	if col_shape != null and col_shape.shape is CapsuleShape3D:
		var cap := col_shape.shape as CapsuleShape3D
		cap.height = lerpf(1.75, 1.18, crouch_blend)
		col_shape.position.y = cap.height * 0.5
	# Smooth terrain-normal alignment via Quaternion.slerp on steep slopes (never instant snap)
	if model_root != null:
		model_root.position.y = -crouch_blend * 0.24
		var g_nrm: Vector3 = world.ground_normal_at(global_position.x, global_position.z) if grounded else Vector3.UP
		var blend_nrm := Vector3.UP.lerp(g_nrm, 0.55).normalized()
		var align_q := Quaternion(Vector3.UP, blend_nrm)
		_slope_quat = _slope_quat.slerp(align_q, minf(1.0, dt * 6.5))
		var lean_q := Quaternion.from_euler(Vector3(-pitch_lean, 0.0, turn_lean))
		model_root.basis = Basis(_slope_quat * lean_q)

	# Heavy breathing phase driven by stamina exhaustion & injury
	var breath_rate := lerpf(1.5, 4.4, clampf(1.0 - stamina / 100.0, 0.0, 1.0))
	breath_phase = fposmod(breath_phase + breath_rate * dt, TAU)

	# Skeletal animation state machine driven by REAL CC0 UAL mocap clips (+ base Idle/Walk/Run fallback)!
	var h_speed := Vector2(velocity.x, velocity.z).length()
	var w_depth := float(world.get_water_depth_at(global_position)) if world.has_method("get_water_depth_at") else 0.0
	if anim_player != null:
		anim_player.speed_scale = lerpf(0.75, 1.0, clampf(foot_drag, 0.5, 1.0))
	# Check real stair climbing using REAL height delta (_prev_ground_y) so Descending_Stairs works!
	var on_stair_now := false
	var stair_dy := global_position.y - _prev_ground_y
	_prev_ground_y = global_position.y
	if is_inside_tree() and get_world_3d() != null and grounded and h_speed > 0.35:
		var sp := get_world_3d().direct_space_state
		if sp != null:
			var sq := PhysicsRayQueryParameters3D.create(global_position + Vector3.UP * 0.6, global_position + Vector3.DOWN * 0.4)
			sq.collision_mask = 1
			var sh := sp.intersect_ray(sq)
			if not sh.is_empty() and sh.collider != null and (sh.collider as Node).has_meta("is_stair_step"):
				on_stair_now = true

	var q_down := Input.is_physical_key_pressed(KEY_Q)
	var x_down := Input.is_physical_key_pressed(KEY_X)
	if q_down and not _q_was_down and action_timer <= 0.0:
		_punch_toggle = not _punch_toggle
		trigger_action_clip("Punch_Jab" if _punch_toggle else "Punch_Cross", 0.55)
	if x_down and not _x_was_down and action_timer <= 0.0:
		trigger_action_clip("Hit_Chest", 0.40)
	_q_was_down = q_down
	_x_was_down = x_down

	var loc_spd := lerpf(0.75, 1.0, clampf(foot_drag, 0.5, 1.0))
	if action_timer > 0.0 and not action_clip.is_empty():
		_play_anim(action_clip, 0.08, 1.0)
	elif w_depth > 0.35 and ual_loaded:
		_play_anim("ual/Swim_Fwd" if h_speed > 0.4 else "ual/Swim_Idle", 0.18, 1.0)
	elif not grounded and ual_loaded:
		_play_anim("ual/Jump", 0.10, 1.0)
	elif on_stair_now and mixamo_loaded:
		if stair_dy < -0.005:
			_play_anim("mixamo/Descending_Stairs", 0.10, 1.0)
		elif sprinting or h_speed > 5.0:
			_play_anim("mixamo/Running_Up_Stairs", 0.10, 1.0)
		else:
			_play_anim("mixamo/Walking_Up_The_Stairs", 0.10, 1.0)
	elif crouching and ual_loaded:
		_play_anim("ual/Crouch_Fwd" if h_speed > 0.3 else "ual/Crouch_Idle", 0.16, loc_spd)
	elif sprinting and h_speed > 4.5 and ual_loaded:
		_play_anim("ual/Sprint", 0.14, loc_spd)
	elif h_speed > 5.0 * foot_drag:
		_play_anim("ual/Jog_Fwd" if ual_loaded else "Run", 0.16, loc_spd)
	elif h_speed > 0.35:
		_play_anim("ual/Walk" if ual_loaded else "Walk", 0.16, loc_spd)
	else:
		_play_anim("ual/Idle" if ual_loaded else "Idle", 0.22, 1.0)

	# Environmental effects: splash & ripple the ACTUAL water ONLY when stepping inside a puddle or water ford!
	var sinfo: Dictionary = world.get_surface_info(global_position, near.lateral)
	var sname: String = str(sinfo["name"])
	var water_depth: float = float(world.get_water_depth_at(global_position))
	var in_real_puddle: bool = (water_depth > 0.02) or ((sname == "Asphalt") and (puddle_level > 0.20) and grounded and bool(world.is_point_in_puddle(global_position.x, global_position.z)))
	var moving_in_puddle: bool = in_real_puddle and (h_speed > 0.65)

	# Cadenced footsteps: trigger shared ring-buffer ripples, droplet splashes, and normal-mapped Decal footprints
	step_timer -= dt
	if grounded and h_speed > 0.45 and step_timer <= 0.0:
		step_is_left = not step_is_left
		step_timer = clampf(0.56 - h_speed * 0.036, 0.24, 0.54)
		if moving_in_puddle:
			var r_amp := clampf(h_speed / 5.5, 0.45, 1.25)
			world.add_ripple(global_position, r_amp)
			if splash_fx != null and is_instance_valid(splash_fx):
				if splash_fx.has_method("emit_foot_splash"):
					splash_fx.emit_foot_splash(global_position, move_dir if moving else Vector3.FORWARD, clampf(h_speed / 6.0, 0.35, 1.0))
				else:
					splash_fx.emit_splash(global_position, move_dir if moving else Vector3.FORWARD, clampf(h_speed / 6.0, 0.35, 1.0), water_depth > 0.18, 4)
		elif bool(sinfo.get("footprints", false)) and decal_pool != null and is_instance_valid(decal_pool):
			decal_pool.stamp_footprint(global_position, rotation.y, step_is_left, str(sinfo.get("id", "dirt")))

	if weather > 0.12:
		wet_level = minf(1.0, wet_level + dt * (0.08 + weather * 0.12))
	else:
		wet_level = maxf(0.0, wet_level - dt * lerpf(0.008, 0.05, daylight))

	if sname != "Asphalt" and h_speed > 0.4 and grounded:
		dirt_level = minf(1.0, dirt_level + dt * 0.14)
	elif moving_in_puddle:
		# Real puddles wash off dirt naturally!
		dirt_level = maxf(0.0, dirt_level - dt * 0.28)

	if is_instance_valid(puddle_splash):
		puddle_splash.emitting = moving_in_puddle
	if is_instance_valid(dirt_dust):
		dirt_dust.emitting = (sname != "Asphalt") and (h_speed > 1.2) and grounded

	# Apply live wetting darkening/gloss & earthy dirt tint onto character materials
	for i in range(body_mats.size()):
		var mat := body_mats[i]
		var base_c := base_albedos[i]
		var wet_c := base_c * lerpf(1.0, 0.62, wet_level)
		var final_c := wet_c.lerp(Color(0.42, 0.31, 0.20), dirt_level * 0.45)
		mat.albedo_color = final_c
		mat.roughness = lerpf(0.82, 0.22, wet_level)
