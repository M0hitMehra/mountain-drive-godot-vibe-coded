extends RigidBody3D
## Custom RayCast3D Vehicle Physics Controller for Godot 4.8 (Jolt Physics)
## Visual body: Spectral GT RS (CC0 1.0, authored front = +X -> rotate VisualModel Y = +90 deg to face Godot -Z)
##
## Scene tree expected:
##   CarBody (RigidBody3D) [this script]
##   ├── CollisionShape3D  (BoxShape3D, simplified hull — NOT the visual mesh)
##   ├── VisualModel       (spectral_gt_rs_game_ready.glb, rotation.y = +PI/2)
##   ├── FL_Wheel          (RayCast3D)
##   ├── FR_Wheel          (RayCast3D)
##   ├── RL_Wheel          (RayCast3D)
##   ├── RR_Wheel          (RayCast3D)
##   ├── FL_WheelMesh      (MeshInstance3D or Node3D pivot, synced in _physics_process)
##   ├── FR_WheelMesh      (MeshInstance3D or Node3D pivot, synced in _physics_process)
##   ├── RL_WheelMesh      (MeshInstance3D or Node3D pivot, synced in _physics_process)
##   └── RR_WheelMesh      (MeshInstance3D or Node3D pivot, synced in _physics_process)

class_name SpectralGTRSVehicle

# ---------------------------------------------------------------------------
# Tunable Suspension Parameters (Mandatory Damping!)
# ---------------------------------------------------------------------------
@export_group("Suspension")
## Spring stiffness in N/m per wheel (start: 42000 for ~1500 kg chassis)
@export var spring_stiffness: float = 42000.0
## Mandatory spring damper in N*s/m per wheel (start: 5800; 0 = endless bouncing!)
@export var spring_damping: float = 5800.0
## Uncompressed suspension ray length from wheel mount point to wheel center (m)
@export var rest_length: float = 0.50
## Maximum upward compression travel (m)
@export var max_compression: float = 0.36
## Tire outer radius measured from Spectral GT RS GLB (1.08m diameter -> 0.54m)
@export var wheel_radius: float = 0.54

# ---------------------------------------------------------------------------
# Tunable Engine, Braking & Aerodynamics
# ---------------------------------------------------------------------------
@export_group("Powertrain")
## Peak longitudinal engine force in Newtons (applied directly, NOT multiplied by delta)
@export var engine_force: float = 13500.0
## Peak braking force in Newtons
@export var brake_force: float = 18000.0
## Rolling resistance force coefficient
@export var rolling_resistance: float = 160.0
## Aerodynamic drag coefficient (scales with v^2)
@export var aero_drag: float = 0.52
## Rear-wheel-drive (false) or All-wheel-drive (true)
@export var all_wheel_drive: bool = true

# ---------------------------------------------------------------------------
# Tunable Steering & Tire Lateral Grip (Slip-Angle Driven)
# ---------------------------------------------------------------------------
@export_group("Steering & Tires")
## Maximum front-wheel steering angle at low speed (degrees)
@export var max_steer_angle_deg: float = 34.0
## Steering response rate (rad/s blending)
@export var steer_response: float = 7.5
## Speed-sensitive steering multiplier curve (X: speed m/s [0..80], Y: angle factor [0..1])
@export var steering_curve: Curve
## Slip-angle lateral grip curve (X: normalized |slip_angle| [0..1 => 0..90 deg], Y: force factor [0..1])
@export var lateral_grip_curve: Curve
## Peak lateral tire friction multiplier (g-force-scaled by wheel normal load)
@export var tire_grip_mu: float = 1.45
## Extra lateral slip reduction when handbrake (Space) is held
@export var handbrake_rear_grip_scale: float = 0.28

# ---------------------------------------------------------------------------
# Mass & Collision Layer Configuration
# ---------------------------------------------------------------------------
@export_group("Chassis & Collision Layers")
## Vehicle physics mass in kg
@export var chassis_mass_kg: float = 1500.0
## Downward center of mass offset (prevents rollover during high-G cornering)
@export var com_offset: Vector3 = Vector3(0.0, -0.35, 0.0)
## Collision layer bit for the vehicle itself (default: Layer 2 = bit value 2)
@export_flags_3d_physics var vehicle_collision_layer: int = 2
## Collision mask bits for what the vehicle body & wheel rays hit (default: Layer 1 = Ground)
@export_flags_3d_physics var ground_collision_mask: int = 1

# ---------------------------------------------------------------------------
# Input Action / Key Overrides
# ---------------------------------------------------------------------------
@export_group("Visual Sync")
## Automatically reparent static GLB wheel/tire/rim/disc meshes into the 4 wheel pivots
@export var auto_bind_spectral_wheels: bool = true

# Node references (populated automatically by exact child names)
@onready var visual_model: Node3D = get_node_or_null("VisualModel") as Node3D
@onready var _wheels_ray: Array[RayCast3D] = [
	get_node_or_null("FL_Wheel") as RayCast3D,
	get_node_or_null("FR_Wheel") as RayCast3D,
	get_node_or_null("RL_Wheel") as RayCast3D,
	get_node_or_null("RR_Wheel") as RayCast3D,
]
@onready var _wheels_visual: Array[Node3D] = [
	get_node_or_null("FL_WheelMesh") as Node3D,
	get_node_or_null("FR_WheelMesh") as Node3D,
	get_node_or_null("RL_WheelMesh") as Node3D,
	get_node_or_null("RR_WheelMesh") as Node3D,
]

# Wheel metadata: [is_front, is_driven, glb_prefix, default_ray_pos]
# Note: Spectral GT RS is authored with front = +X, rotated +90 deg around Y in VisualModel:
#   GLB Front_Right (+1.37, 0.53, -1.015) -> Godot FL (-1.015, 0.53, -1.37)
#   GLB Front_Left  (+1.37, 0.53, +1.015) -> Godot FR (+1.015, 0.53, -1.37)
#   GLB Rear_Right  (-1.48, 0.53, -1.015) -> Godot RL (-1.015, 0.53, +1.48)
#   GLB Rear_Left   (-1.48, 0.53, +1.015) -> Godot RR (+1.015, 0.53, +1.48)
const WHEEL_IS_FRONT := [true, true, false, false]
const WHEEL_GLB_PREFIX := ["Front_Right", "Front_Left", "Rear_Right", "Rear_Left"]

# Runtime physics state (updated strictly in _physics_process)
var _current_steer_rad: float = 0.0
var _wheel_spin_rad: PackedFloat32Array = PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
var _prev_compression: PackedFloat32Array = PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
var _wheel_grounded: PackedByteArray = PackedByteArray([0, 0, 0, 0])
var _wheel_steer_pivots: Array[Node3D] = []
var _wheel_spin_pivots: Array[Node3D] = []


func _ready() -> void:
	# 1. Configure mass & lowered center of mass to resist rollover
	mass = chassis_mass_kg
	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = com_offset
	can_sleep = false
	linear_damp = 0.05
	angular_damp = 0.25

	# 2. Configure dedicated collision layers (vehicle on Layer 2, ground on Layer 1)
	collision_layer = vehicle_collision_layer
	collision_mask = ground_collision_mask

	# 3. Build default curves if none were assigned in the Inspector
	if steering_curve == null:
		steering_curve = _make_default_steering_curve()
	if lateral_grip_curve == null:
		lateral_grip_curve = _make_default_lateral_grip_curve()

	# 4. Configure all 4 RayCast3D wheels to detect ONLY the ground layer
	for i in range(4):
		var ray := _wheels_ray[i]
		if ray == null:
			continue
		ray.enabled = true
		ray.exclude_parent = true
		ray.collision_mask = ground_collision_mask
		ray.target_position = Vector3(0.0, -(rest_length + wheel_radius), 0.0)

	# 5. Bind Spectral GT RS static wheel meshes into visual steering/spinning pivots
	_setup_visual_wheel_pivots()


func _physics_process(delta: float) -> void:
	# ALL vehicle physics & visual wheel sync run strictly inside _physics_process
	if delta <= 0.0:
		return

	var throttle_in: float = _read_throttle()
	var brake_in: float = _read_brake()
	var steer_in: float = _read_steer()
	var handbrake: bool = Input.is_key_pressed(KEY_SPACE)

	var forward_dir: Vector3 = -global_transform.basis.z
	var up_dir: Vector3 = global_transform.basis.y
	var forward_speed: float = linear_velocity.dot(forward_dir)

	# Speed-sensitive steering curve reduces max steering angle smoothly at high speed
	var speed_mps: float = absf(forward_speed)
	var steer_scale: float = steering_curve.sample(clampf(speed_mps / 80.0, 0.0, 1.0)) if steering_curve != null else 1.0
	var target_steer_rad: float = steer_in * deg_to_rad(max_steer_angle_deg) * steer_scale
	_current_steer_rad = lerpf(_current_steer_rad, target_steer_rad, minf(1.0, steer_response * delta))

	var driven_count: int = 4 if all_wheel_drive else 2

	for i in range(4):
		var ray := _wheels_ray[i]
		if ray == null:
			continue

		ray.force_raycast_update()
		var is_front: bool = WHEEL_IS_FRONT[i]
		var is_driven: bool = all_wheel_drive or not is_front
		var steer_angle: float = _current_steer_rad if is_front else 0.0

		if ray.is_colliding():
			_wheel_grounded[i] = 1
			var contact_point: Vector3 = ray.get_collision_point()
			var contact_normal: Vector3 = ray.get_collision_normal().normalized()
			var ray_origin: Vector3 = ray.global_position
			var ray_dist: float = ray_origin.distance_to(contact_point)
			var spring_len: float = clampf(ray_dist - wheel_radius, rest_length - max_compression, rest_length)
			var compression: float = clampf(rest_length - spring_len, 0.0, max_compression)

			# Force offset relative to RigidBody3D center of mass in world space
			var force_offset: Vector3 = contact_point - global_position

			# Velocity of the chassis at this exact wheel contact point
			var point_vel: Vector3 = linear_velocity + angular_velocity.cross(force_offset)

			# --- 1. Spring-Damper Suspension Force (Damping is mandatory!) ---
			var spring_force_mag: float = compression * spring_stiffness
			var compression_vel: float = (compression - _prev_compression[i]) / delta
			var vertical_rel_vel: float = -point_vel.dot(contact_normal)
			var damper_vel: float = lerpf(compression_vel, vertical_rel_vel, 0.5)
			var damper_force_mag: float = damper_vel * spring_damping
			var suspension_mag: float = maxf(0.0, spring_force_mag + damper_force_mag)
			var suspension_force: Vector3 = contact_normal * suspension_mag
			apply_force(suspension_force, force_offset)
			_prev_compression[i] = compression

			# Build ground-projected wheel basis (steered on front wheels)
			var wheel_fwd: Vector3 = forward_dir.rotated(up_dir, steer_angle)
			wheel_fwd = (wheel_fwd - contact_normal * wheel_fwd.dot(contact_normal)).normalized()
			var wheel_right: Vector3 = wheel_fwd.cross(contact_normal).normalized()

			var v_long: float = point_vel.dot(wheel_fwd)
			var v_lat: float = point_vel.dot(wheel_right)

			# --- 2. Longitudinal Force (engine_force applied directly, NOT * delta!) ---
			var long_force_mag: float = 0.0
			if is_driven and throttle_in != 0.0:
				long_force_mag += (engine_force / float(driven_count)) * throttle_in

			if brake_in > 0.0 or (handbrake and not is_front):
				var b_mag: float = (brake_force / 4.0) * (1.0 if (handbrake and not is_front) else brake_in)
				var vel_sign: float = signf(v_long) if absf(v_long) > 0.2 else 0.0
				long_force_mag -= vel_sign * b_mag

			# Rolling resistance opposes forward/reverse motion
			long_force_mag -= v_long * rolling_resistance * 0.25
			apply_force(wheel_fwd * long_force_mag, force_offset)

			# --- 3. Lateral Force from Slip Angle + Curve (no direct yaw torque!) ---
			var slip_angle: float = atan2(v_lat, maxf(absf(v_long), 0.35))
			var slip_norm: float = clampf(absf(slip_angle) / (PI * 0.5), 0.0, 1.0)
			var grip_factor: float = lateral_grip_curve.sample(slip_norm) if lateral_grip_curve != null else slip_norm
			if handbrake and not is_front:
				grip_factor *= handbrake_rear_grip_scale

			var max_lat_force: float = suspension_mag * tire_grip_mu
			var lat_force_mag: float = -signf(v_lat) * max_lat_force * grip_factor
			# Scale smoothly to zero near standstill to prevent jitter
			lat_force_mag *= clampf(absf(v_lat) / 0.65, 0.0, 1.0)
			apply_force(wheel_right * lat_force_mag, force_offset)

			# --- 4. Visual Wheel Sync (position + steer + spin from ground contact) ---
			_sync_visual_wheel(i, spring_len, steer_angle, v_long, delta)
		else:
			_wheel_grounded[i] = 0
			_prev_compression[i] = lerpf(_prev_compression[i], 0.0, minf(1.0, delta * 10.0))
			_sync_visual_wheel(i, rest_length, steer_angle, forward_speed * 0.4, delta)

	# Aerodynamic drag opposing overall chassis velocity (applied directly, NOT * delta)
	var spd_sq: float = linear_velocity.length_squared()
	if spd_sq > 0.01:
		apply_central_force(-linear_velocity.normalized() * spd_sq * aero_drag)


func _setup_visual_wheel_pivots() -> void:
	_wheel_steer_pivots.resize(4)
	_wheel_spin_pivots.resize(4)

	for i in range(4):
		var anchor := _wheels_visual[i]
		if anchor == null:
			var fallback := Node3D.new()
			fallback.name = ["FL_WheelMesh", "FR_WheelMesh", "RL_WheelMesh", "RR_WheelMesh"][i]
			if _wheels_ray[i] != null:
				fallback.position = _wheels_ray[i].position + Vector3(0.0, -rest_length, 0.0)
			add_child(fallback)
			_wheels_visual[i] = fallback
			anchor = fallback

		var steer_pivot := Node3D.new()
		steer_pivot.name = "SteerPivot"
		anchor.add_child(steer_pivot)

		var spin_pivot := Node3D.new()
		spin_pivot.name = "SpinPivot"
		steer_pivot.add_child(spin_pivot)

		_wheel_steer_pivots[i] = steer_pivot
		_wheel_spin_pivots[i] = spin_pivot

	if not auto_bind_spectral_wheels or visual_model == null:
		return

	# Collect static Spectral GT RS wheel meshes and reparent them into their spinning pivots
	var all_meshes: Array = visual_model.find_children("*", "MeshInstance3D", true, false)
	for i in range(4):
		var prefix: String = WHEEL_GLB_PREFIX[i]
		var spin_pivot := _wheel_spin_pivots[i]
		var anchor := _wheels_visual[i]
		if spin_pivot == null or anchor == null:
			continue
		for m_var in all_meshes:
			var mi := m_var as MeshInstance3D
			if mi == null or not mi.name.begins_with(prefix):
				continue
			# Keep brake caliper stationary on the steer pivot; spin tire, rim, disc, hat, hub & tread blocks
			var target_parent: Node3D = _wheel_steer_pivots[i] if mi.name.contains("Caliper") else spin_pivot
			var world_xf: Transform3D = mi.global_transform
			mi.get_parent().remove_child(mi)
			target_parent.add_child(mi)
			mi.global_transform = world_xf


func _sync_visual_wheel(index: int, spring_len: float, steer_angle: float, roll_speed: float, delta: float) -> void:
	var ray := _wheels_ray[index]
	var anchor := _wheels_visual[index]
	if ray == null or anchor == null:
		return

	# Place visual wheel center directly along the RayCast3D travel line
	anchor.position = ray.position + Vector3(0.0, -spring_len, 0.0)

	var steer_pivot := _wheel_steer_pivots[index]
	if steer_pivot != null:
		steer_pivot.rotation.y = steer_angle

	# Spin wheel around local X axle based on ground contact & linear speed
	var angular_speed: float = roll_speed / maxf(wheel_radius, 0.05)
	_wheel_spin_rad[index] = wrapf(_wheel_spin_rad[index] - angular_speed * delta, -TAU, TAU)
	var spin_pivot := _wheel_spin_pivots[index]
	if spin_pivot != null:
		spin_pivot.rotation.x = _wheel_spin_rad[index]


func _read_throttle() -> float:
	var gas: float = 1.0 if Input.is_physical_key_pressed(KEY_W) or Input.is_key_pressed(KEY_UP) else 0.0
	var rev: float = 1.0 if Input.is_physical_key_pressed(KEY_S) or Input.is_key_pressed(KEY_DOWN) else 0.0
	var fwd_spd: float = linear_velocity.dot(-global_transform.basis.z)
	if rev > 0.0 and fwd_spd < 1.0:
		return -rev * 0.65
	return gas


func _read_brake() -> float:
	var rev: float = 1.0 if Input.is_physical_key_pressed(KEY_S) or Input.is_key_pressed(KEY_DOWN) else 0.0
	var fwd_spd: float = linear_velocity.dot(-global_transform.basis.z)
	return rev if fwd_spd >= 1.0 else 0.0


func _read_steer() -> float:
	var left: float = 1.0 if Input.is_physical_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT) else 0.0
	var right: float = 1.0 if Input.is_physical_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT) else 0.0
	return left - right


func _make_default_steering_curve() -> Curve:
	var c := Curve.new()
	c.add_point(Vector2(0.0, 1.0))
	c.add_point(Vector2(0.25, 0.78))
	c.add_point(Vector2(0.60, 0.42))
	c.add_point(Vector2(1.0, 0.24))
	return c


func _make_default_lateral_grip_curve() -> Curve:
	# Realistic Pacejka-like curve: sharp rise up to ~12 deg slip, gentle plateau & controlled slide
	var c := Curve.new()
	c.add_point(Vector2(0.0, 0.0))
	c.add_point(Vector2(0.10, 0.78))
	c.add_point(Vector2(0.22, 1.0))
	c.add_point(Vector2(0.55, 0.86))
	c.add_point(Vector2(1.0, 0.62))
	return c
