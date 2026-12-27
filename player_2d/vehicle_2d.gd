extends CharacterBody2D
## 2D 载具交互与驾驶控制脚本（配合 Player2D 的 Area2D 范围检测使用）

@export var max_speed: float = 420.0      # 载具最高速度
@export var acceleration: float = 650.0   # 载具加速度
@export var friction: float = 520.0       # 松油门阻力

@onready var interact_area: Area2D = get_node_or_null("InteractArea") as Area2D
@onready var seat_marker: Marker2D = get_node_or_null("SeatMarker") as Marker2D
@onready var door_marker: Marker2D = get_node_or_null("DoorExitMarker") as Marker2D
@onready var anim_player: AnimationPlayer = get_node_or_null("AnimationPlayer") as AnimationPlayer

var _driver_active: bool = false


func _ready() -> void:
	motion_mode = CharacterBody2D.MOTION_MODE_FLOATING
	if interact_area != null:
		interact_area.monitoring = true
		interact_area.body_entered.connect(_on_body_entered)
		interact_area.body_exited.connect(_on_body_exited)


func _physics_process(delta: float) -> void:
	if not _driver_active:
		velocity = velocity.move_toward(Vector2.ZERO, friction * delta)
		move_and_slide()
		return

	var input_vec: Vector2 = Input.get_vector("move_left", "move_right", "move_up", "move_down")
	if input_vec.length() > 0.05:
		velocity = velocity.move_toward(input_vec * max_speed, acceleration * delta)
		# TODO: 替换占位 car_drive 为真实行驶动画
		if anim_player != null and anim_player.has_animation("car_drive") and anim_player.current_animation != "car_drive":
			anim_player.play("car_drive")
	else:
		velocity = velocity.move_toward(Vector2.ZERO, friction * delta)
		# TODO: 替换占位 car_idle 为真实怠速动画
		if anim_player != null and anim_player.has_animation("car_idle") and anim_player.current_animation != "car_idle":
			anim_player.play("car_idle")
	move_and_slide()


func set_driver_active(active: bool) -> void:
	_driver_active = active


func get_seat_global_position() -> Vector2:
	return seat_marker.global_position if seat_marker != null else global_position


func get_door_exit_global_position() -> Vector2:
	return door_marker.global_position if door_marker != null else global_position + Vector2(-42.0, 0.0)


func _on_body_entered(body: Node) -> void:
	if body.has_method("set_nearby_vehicle"):
		body.set_nearby_vehicle(self)


func _on_body_exited(body: Node) -> void:
	if body.has_method("clear_nearby_vehicle"):
		body.clear_nearby_vehicle(self)
