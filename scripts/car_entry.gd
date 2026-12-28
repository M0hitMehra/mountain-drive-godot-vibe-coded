class_name CarEntryController
extends Node
## Explicit door phase state machine for driver vehicle entry & exit.
## Entry: walk -> align -> open -> step -> turn -> climb -> close -> done
## Exit:  open -> climb -> away -> close -> done
## Rotates an independent driver door hinge node via Tween, plays latch/slam SFX,
## and coordinates camera framing beside the door until climb is halfway through.

signal entry_completed
signal exit_completed
signal phase_changed(phase_name: String)

enum Mode { IDLE, ENTERING, EXITING }
enum Phase { NONE, WALK, ALIGN, OPEN, STEP, TURN, CLIMB, AWAY, CLOSE }

var mode: int = Mode.IDLE
var phase: int = Phase.NONE
var phase_timer: float = 0.0
var phase_duration: float = 0.0
var door_angle: float = 0.0
var target_door_angle: float = 0.0
var camera_blend_weight: float = 0.0 # 1.0 = beside door framing, 0.0 = normal chase/on-foot

var _door_hinge: Node3D
var _door_tween: Tween
var _latch_player: AudioStreamPlayer
var _slam_player: AudioStreamPlayer
var _car_root: Node3D
var _player_node: Node3D
var _start_pos: Vector3 = Vector3.ZERO
var _start_yaw: float = 0.0
var _door_pos: Vector3 = Vector3.ZERO
var _seat_pos: Vector3 = Vector3.ZERO
var _car_yaw: float = 0.0
var _sfx_enabled: bool = true

const DOOR_OPEN_RAD := 1.06 # ~61 degrees outward swing

func setup(car_root: Node3D, player_node: Node3D) -> void:
	_car_root = car_root
	_player_node = player_node
	_ensure_door_hinge()
	_setup_door_sfx()

func _ensure_door_hinge() -> void:
	if _car_root == null:
		return
	var existing := _car_root.get_node_or_null("DriverDoorHinge") as Node3D
	if existing != null:
		_door_hinge = existing
		return
	_door_hinge = Node3D.new()
	_door_hinge.name = "DriverDoorHinge"
	# Driver side A-pillar hinge pivot (left side in -Z forward car space)
	_door_hinge.position = Vector3(-0.98, 0.56, -0.78)
	_car_root.add_child(_door_hinge)

	# Visual articulated door panel mounted on the hinge pivot (moves cleanly on open/close)
	var panel := MeshInstance3D.new()
	panel.name = "HingeDoorPanel"
	var bm := BoxMesh.new()
	bm.size = Vector3(0.10, 0.62, 1.18)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.16, 0.19, 0.24)
	mat.metallic = 0.72
	mat.roughness = 0.28
	bm.material = mat
	panel.mesh = bm
	panel.position = Vector3(0.0, 0.0, 0.59)
	panel.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	panel.visible = false # shown when door swings open so it never z-fights sealed GLB body
	_door_hinge.add_child(panel)

func _setup_door_sfx() -> void:
	_latch_player = AudioStreamPlayer.new()
	_latch_player.stream = _synth_door_sound(false)
	_latch_player.volume_db = -4.0
	add_child(_latch_player)

	_slam_player = AudioStreamPlayer.new()
	_slam_player.stream = _synth_door_sound(true)
	_slam_player.volume_db = -2.0
	add_child(_slam_player)

func _synth_door_sound(is_slam: bool) -> AudioStreamWAV:
	var sr := 22050
	var dur := 0.28 if is_slam else 0.14
	var samples := int(sr * dur)
	var data := PackedByteArray()
	data.resize(samples * 2)
	for i in range(samples):
		var t := float(i) / float(sr)
		var env := exp(-t * (18.0 if is_slam else 28.0))
		var sig := 0.0
		if is_slam:
			sig = sin(t * TAU * (78.0 - t * 90.0)) * 0.75 + (randf() * 2.0 - 1.0) * exp(-t * 36.0) * 0.55
		else:
			sig = sin(t * TAU * 620.0) * exp(-t * 55.0) * 0.45 + sin(t * TAU * 240.0) * 0.35
		var v := clampi(int(sig * env * 28000.0), -32767, 32767)
		data.encode_s16(i * 2, v)
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = sr
	wav.data = data
	return wav

func is_busy() -> bool:
	return mode != Mode.IDLE

func get_phase_label() -> String:
	match phase:
		Phase.WALK: return "walk"
		Phase.ALIGN: return "align"
		Phase.OPEN: return "open"
		Phase.STEP: return "step"
		Phase.TURN: return "turn"
		Phase.CLIMB: return "climb"
		Phase.AWAY: return "away"
		Phase.CLOSE: return "close"
		_: return "idle"

func start_entry(car_pos: Vector3, car_yaw: float, player_pos: Vector3, player_yaw: float) -> void:
	if is_busy() or _car_root == null or _player_node == null:
		return
	mode = Mode.ENTERING
	_car_yaw = car_yaw
	_start_pos = player_pos
	_start_yaw = player_yaw
	var left_dir := -_car_root.global_transform.basis.x
	var fwd_dir := -_car_root.global_transform.basis.z
	_door_pos = car_pos + left_dir * 1.65 + fwd_dir * 0.08
	_door_pos.y = car_pos.y
	_seat_pos = car_pos + left_dir * 0.42 + fwd_dir * 0.12
	_seat_pos.y = car_pos.y + 0.18
	_enter_phase(Phase.WALK, 0.28)

func start_exit(car_pos: Vector3, car_yaw: float) -> void:
	if is_busy() or _car_root == null or _player_node == null:
		return
	mode = Mode.EXITING
	_car_yaw = car_yaw
	var left_dir := -_car_root.global_transform.basis.x
	var fwd_dir := -_car_root.global_transform.basis.z
	# Start just outside the door threshold so the character never clips through the closed fender!
	_seat_pos = car_pos + left_dir * 1.18 + fwd_dir * 0.14
	_seat_pos.y = car_pos.y + 0.08
	_door_pos = car_pos + left_dir * 1.98 + fwd_dir * 0.08
	_door_pos.y = car_pos.y
	if _player_node.get("model_root") != null:
		var mr := _player_node.get("model_root") as Node3D
		if mr != null:
			mr.position.y = 0.0
			mr.scale = Vector3.ONE
	_player_node.visible = true
	_player_node.global_position = _seat_pos
	_player_node.rotation.y = car_yaw + PI * 0.5
	_enter_phase(Phase.OPEN, 0.28)
	_tween_door(DOOR_OPEN_RAD, 0.26)

func cancel() -> void:
	mode = Mode.IDLE
	phase = Phase.NONE
	camera_blend_weight = 0.0
	_tween_door(0.0, 0.18)

func _enter_phase(new_phase: int, dur: float) -> void:
	phase = new_phase
	phase_timer = 0.0
	phase_duration = maxf(dur, 0.05)
	phase_changed.emit(get_phase_label())
	if _sfx_enabled:
		if new_phase == Phase.OPEN and _latch_player != null:
			_latch_player.play()
		elif new_phase == Phase.CLOSE and _slam_player != null:
			_slam_player.play()

func _tween_door(angle_rad: float, dur: float) -> void:
	if _door_hinge == null:
		return
	var panel := _door_hinge.get_node_or_null("HingeDoorPanel") as MeshInstance3D
	if panel != null and angle_rad > 0.05:
		panel.visible = true
	if _door_tween != null and _door_tween.is_valid():
		_door_tween.kill()
	target_door_angle = angle_rad
	_door_tween = create_tween()
	_door_tween.set_trans(Tween.TRANS_CUBIC)
	_door_tween.set_ease(Tween.EASE_OUT if angle_rad > 0.05 else Tween.EASE_IN)
	_door_tween.tween_property(_door_hinge, "rotation:y", angle_rad, dur)
	if angle_rad <= 0.01 and panel != null:
		_door_tween.tween_callback(func():
			if is_instance_valid(panel):
				panel.visible = false
		)

func tick(dt: float) -> Dictionary:
	if mode == Mode.IDLE or _car_root == null or _player_node == null:
		camera_blend_weight = lerpf(camera_blend_weight, 0.0, minf(1.0, dt * 6.0))
		return {"active": false, "cam_blend": camera_blend_weight}

	phase_timer += dt
	var t := clampf(phase_timer / maxf(phase_duration, 0.001), 0.0, 1.0)
	var s := t * t * (3.0 - 2.0 * t)
	var left_dir := -_car_root.global_transform.basis.x
	var fwd_dir := -_car_root.global_transform.basis.z
	var cam_side_pos := _car_root.global_position + left_dir * 4.4 - fwd_dir * 1.35 + Vector3.UP * 1.55
	var cam_look_pos := _car_root.global_position + left_dir * 0.75 + Vector3.UP * 0.92

	if mode == Mode.ENTERING:
		match phase:
			Phase.WALK:
				_player_node.global_position = _start_pos.lerp(_door_pos + left_dir * 0.45, s)
				_player_node.rotation.y = lerp_angle(_start_yaw, _car_yaw - PI * 0.5, s)
				camera_blend_weight = lerpf(camera_blend_weight, 0.85, minf(1.0, dt * 6.0))
				if t >= 1.0:
					_enter_phase(Phase.ALIGN, 0.16)
			Phase.ALIGN:
				_player_node.global_position = _player_node.global_position.lerp(_door_pos, s)
				_player_node.rotation.y = lerp_angle(_player_node.rotation.y, _car_yaw - PI * 0.5, s)
				camera_blend_weight = lerpf(camera_blend_weight, 1.0, minf(1.0, dt * 8.0))
				if t >= 1.0:
					_enter_phase(Phase.OPEN, 0.28)
					_tween_door(DOOR_OPEN_RAD, 0.26)
			Phase.OPEN:
				camera_blend_weight = 1.0
				if t >= 1.0:
					_enter_phase(Phase.STEP, 0.20)
			Phase.STEP:
				_player_node.global_position = _door_pos.lerp(_door_pos.lerp(_seat_pos, 0.35), s)
				camera_blend_weight = 1.0
				if t >= 1.0:
					_enter_phase(Phase.TURN, 0.18)
			Phase.TURN:
				_player_node.rotation.y = lerp_angle(_car_yaw - PI * 0.5, _car_yaw, s)
				camera_blend_weight = 1.0
				if t >= 1.0:
					_enter_phase(Phase.CLIMB, 0.34)
			Phase.CLIMB:
				_player_node.global_position = _door_pos.lerp(_seat_pos, 0.35 + 0.65 * s)
				# Duck head via visual model_root ONLY (never scale CharacterBody3D root in Jolt Physics!)
				var mr_in = _player_node.get("model_root")
				if mr_in is Node3D:
					(mr_in as Node3D).position.y = -0.32 * sin(t * PI)
				# Blend camera back to chase camera ONLY after climb is halfway through!
				camera_blend_weight = lerpf(1.0, 0.0, clampf((t - 0.5) * 2.0, 0.0, 1.0))
				if t >= 1.0:
					if mr_in is Node3D:
						(mr_in as Node3D).position.y = 0.0
					_player_node.visible = false
					_enter_phase(Phase.CLOSE, 0.24)
					_tween_door(0.0, 0.22)
			Phase.CLOSE:
				camera_blend_weight = lerpf(camera_blend_weight, 0.0, minf(1.0, dt * 8.0))
				if t >= 1.0:
					mode = Mode.IDLE
					phase = Phase.NONE
					entry_completed.emit()
	elif mode == Mode.EXITING:
		match phase:
			Phase.OPEN:
				camera_blend_weight = lerpf(camera_blend_weight, 1.0, minf(1.0, dt * 8.0))
				if t >= 1.0:
					_enter_phase(Phase.CLIMB, 0.30)
			Phase.CLIMB:
				_player_node.global_position = _seat_pos.lerp(_door_pos, s)
				var mr_out = _player_node.get("model_root")
				if mr_out is Node3D:
					(mr_out as Node3D).position.y = -0.32 * sin(t * PI)
				if t >= 1.0:
					if mr_out is Node3D:
						(mr_out as Node3D).position.y = 0.0
					_enter_phase(Phase.AWAY, 0.24)
			Phase.AWAY:
				_player_node.global_position = _door_pos.lerp(_door_pos + left_dir * 0.45, s)
				_player_node.rotation.y = lerp_angle(_car_yaw + PI * 0.5, _car_yaw + 0.35, s)
				camera_blend_weight = lerpf(camera_blend_weight, 0.35, minf(1.0, dt * 6.0))
				if t >= 1.0:
					_enter_phase(Phase.CLOSE, 0.24)
					_tween_door(0.0, 0.22)
			Phase.CLOSE:
				camera_blend_weight = lerpf(camera_blend_weight, 0.0, minf(1.0, dt * 7.0))
				if t >= 1.0:
					mode = Mode.IDLE
					phase = Phase.NONE
					exit_completed.emit()

	return {
		"active": mode != Mode.IDLE,
		"cam_blend": camera_blend_weight,
		"cam_pos": cam_side_pos,
		"cam_look": cam_look_pos,
		"phase": get_phase_label(),
	}
