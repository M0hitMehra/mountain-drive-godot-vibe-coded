class_name ShapeCastWheel
extends Node3D
## Custom RigidBody3D off-road wheel using ShapeCast3D sphere sweep (NOT VehicleBody3D).
## Implements two-pass force calculation:
##   Pass 1: suspension spring + damping across all 4 wheels -> actual normal load (N)
##   Pass 2: drive / brake / lateral grip limited by (tire_grip * load)

const SurfaceType = preload("res://scripts/surface_type.gd")

@export var wheel_radius: float = 0.36
@export var suspension_travel: float = 0.30
@export var suspension_stiffness: float = 38.0 # Soft off-road tuning (< 50)
@export var damping_compression: float = 0.32
@export var damping_relaxation: float = 0.50
@export var is_front: bool = false
@export var is_driven: bool = true

var shape_cast: ShapeCast3D
var is_grounded: bool = false
var contact_point: Vector3 = Vector3.ZERO
var contact_normal: Vector3 = Vector3.UP
var surface_id: String = "asphalt"
var surface_type: SurfaceType
var compression: float = 0.0
var prev_compression: float = 0.0
var actual_load: float = 0.0
var submersion: float = 0.0
var is_wake_mode: bool = false
var spin_angle: float = 0.0

func _ready() -> void:
	surface_type = SurfaceType.get_preset("asphalt")
	shape_cast = ShapeCast3D.new()
	var sph := SphereShape3D.new()
	sph.radius = wheel_radius
	shape_cast.shape = sph
	shape_cast.target_position = Vector3(0.0, -suspension_travel, 0.0)
	shape_cast.collision_mask = 1
	shape_cast.max_results = 2
	add_child(shape_cast)

## Pass 1: Evaluate sphere-sweep contact and calculate vertical suspension spring + damper load.
func compute_suspension_load(body: RigidBody3D, dt: float) -> float:
	prev_compression = compression
	if shape_cast == null:
		actual_load = 0.0
		is_grounded = false
		return 0.0
	shape_cast.force_shapecast_update()
	if not shape_cast.is_colliding():
		is_grounded = false
		compression = lerpf(compression, 0.0, minf(1.0, dt * 12.0))
		actual_load = 0.0
		surface_id = "air"
		return 0.0

	is_grounded = true
	contact_point = shape_cast.get_collision_point(0)
	contact_normal = shape_cast.get_collision_normal(0).normalized()
	var col_obj := shape_cast.get_collider(0)
	if col_obj != null and col_obj.has_meta("surface"):
		surface_id = str(col_obj.get_meta("surface"))
	else:
		surface_id = "asphalt"
	surface_type = SurfaceType.get_preset(surface_id)

	var frac := shape_cast.get_closest_collision_safe_fraction()
	compression = clampf(1.0 - frac, 0.0, 1.0)
	var comp_vel := (compression - prev_compression) / maxf(dt, 0.001)
	var damp_coeff := damping_compression if comp_vel >= 0.0 else damping_relaxation
	var spring_f := suspension_stiffness * (compression * suspension_travel) * (body.mass * 0.25)
	var damp_f := damp_coeff * comp_vel * suspension_stiffness * 0.45 * (body.mass * 0.25)
	actual_load = maxf(0.0, spring_f + damp_f)
	return actual_load

## Pass 2: Calculate drive, brake, and lateral tire forces clamped by (tire_grip * actual_load).
func compute_tire_force(
	body_vel: Vector3,
	fwd_dir: Vector3,
	right_dir: Vector3,
	drive_force: float,
	brake_force: float,
	steer_angle: float,
	diff_lock_mult: float
) -> Vector3:
	if not is_grounded or actual_load <= 0.001:
		return Vector3.ZERO
	var st := surface_type if surface_type != null else SurfaceType.get_preset("asphalt")
	var wheel_fwd := fwd_dir.rotated(Vector3.UP, steer_angle) if is_front else fwd_dir
	var wheel_right := right_dir.rotated(Vector3.UP, steer_angle) if is_front else right_dir
	var v_long := body_vel.dot(wheel_fwd)
	var v_lat := body_vel.dot(wheel_right)

	var f_long := (drive_force * diff_lock_mult if is_driven else 0.0)
	if brake_force > 0.0:
		f_long -= signf(v_long) * brake_force
	f_long -= v_long * st.rolling_resistance * actual_load

	var slip := atan2(v_lat, maxf(absf(v_long), 1.0))
	var f_lat := -sin(slip) * actual_load * st.grip_coeff * 2.2

	# Friction circle clamp: total horizontal tire force <= tire_grip * load
	var max_force := maxf(0.0, st.grip_coeff * actual_load)
	var raw_h := wheel_fwd * f_long + wheel_right * f_lat
	if raw_h.length() > max_force and raw_h.length_squared() > 0.0001:
		raw_h = raw_h.normalized() * max_force
	return raw_h

## Updates water submersion fraction and continuous wake mode (depth > wheel_radius).
func update_water_state(water_depth_m: float, speed_mps: float) -> float:
	if water_depth_m <= 0.005:
		submersion = 0.0
		is_wake_mode = false
		return 0.0
	submersion = clampf(water_depth_m / maxf(wheel_radius * 2.0, 0.1), 0.0, 1.0)
	is_wake_mode = water_depth_m > wheel_radius
	var exposed_fraction := clampf(1.0 - submersion * 0.45, 0.25, 1.0)
	var motion := clampf(absf(speed_mps) / 18.0, 0.0, 1.6)
	return motion * submersion * exposed_fraction
