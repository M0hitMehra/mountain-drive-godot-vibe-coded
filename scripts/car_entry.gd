class_name CarEntryController
extends Node
## Explicit door phase state machine driving the REAL authored door hinge nodes
## inside every GLB car (NO fake placeholder door box!).
## Entry: walk -> align -> open -> step -> turn -> climb -> close -> done
## Exit:  open -> climb -> away -> close -> done

signal entry_completed
signal exit_completed
signal phase_changed(phase_name: String)

enum Mode { IDLE, ENTERING, EXITING }
enum Phase { NONE, WALK, ALIGN, OPEN, STEP, TURN, CLIMB, AWAY, CLOSE }

var mode: int = Mode.IDLE
var phase: int = Phase.NONE
var phase_timer: float = 0.0
var phase_duration: float = 0.0
var camera_blend_weight: float = 0.0

var _real_door_node: Node3D
var _real_door_rest_rot: Vector3 = Vector3.ZERO
var _door_open_delta: Vector3 = Vector3(0.0, 1.02, 0.0)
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

func setup(car_root: Node3D, player_node: Node3D) -> void:
	_car_root = car_root
	_player_node = player_node
	# Remove any old fake placeholder hinge panel if present
	if _car_root != null:
		var old_h := _car_root.get_node_or_null("DriverDoorHinge")
		if old_h != null:
			old_h.queue_free()
	_setup_door_sfx()

## Binds the REAL authored driver door hinge node from the active GLB car model.
func bind_car_model(model: Node3D, preset_idx: int) -> String:
	# Restore previously bound door cleanly before switching cars
	if is_instance_valid(_real_door_node):
		_real_door_node.rotation = _real_door_rest_rot
	_real_door_node = null
	if model == null or not is_instance_valid(model):
		return ""
	var candidates: Array[String] = []
	match preset_idx:
		0: # CarConcept.glb (Apex Vision) — BodyDoorLColor1 holds all 14 left door parts!
			candidates = ["BodyDoorLColor1", "BodyDoorRColor1"]
			_door_open_delta = Vector3(0.0, 0.96, 0.0)
		1: # spectral_gt_rs_game_ready.glb — DOOR_L_CTRL scissor/dihedral lift!
			candidates = ["DOOR_L_CTRL", "DOOR_R_CTRL"]
			_door_open_delta = Vector3(0.18, 0.42, -0.88)
		2: # supercar_mid_engine.glb — door_L holds skin + glass + mirror!
			candidates = ["door_L", "door_R"]
			_door_open_delta = Vector3(0.68, -0.22, -0.10) # upward scissor swing!
		_:
			return ""
	for cname in candidates:
		var found := model.find_child(cname, true, false) as Node3D
		if found != null:
			_real_door_node = found
			_real_door_rest_rot = found.rotation
			print("[CarEntry] Bound REAL driver door node: %s (preset %d)" % [cname, preset_idx])
			return cname
	return ""

func _setup_door_sfx() -> void:
	_latch_player = AudioStreamPlayer.new()
	_latch_player.stream = _synth_door_sound(false)
	_latch_player.volume_db = -6.0
	add_child(_latch_player)

	_slam_player = AudioStreamPlayer.new()
	_slam_player.stream = _synth_door_sound(true)
	_slam_player.volume_db = -4.0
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
		var sig := (sin(t * TAU * (78.0 - t * 90.0)) * 0.75 + (randf() * 2.0 - 1.0) * exp(-t * 36.0) * 0.55) if is_slam else (sin(t * TAU * 620.0) * exp(-t * 55.0) * 0.45 + sin(t * TAU * 240.0) * 0.35)
		data.encode_s16(i * 2, clampi(int(sig * env * 26000.0), -32767, 32767))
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
	_door_pos = car_pos + left_dir * 1.72 + fwd_dir * 0.08
	_door_pos.y = car_pos.y
	_seat_pos = car_pos + left_dir * 1.15 + fwd_dir * 0.14
	_seat_pos.y = car_pos.y + 0.08
	_enter_phase(Phase.WALK, 0.28)

func start_exit(car_pos: Vector3, car_yaw: float) -> void:
	if is_busy() or _car_root == null or _player_node == null:
		return
	mode = Mode.EXITING
	_car_yaw = car_yaw
	var left_dir := -_car_root.global_transform.basis.x
	var fwd_dir := -_car_root.global_transform.basis.z
	_seat_pos = car_pos + left_dir * 1.24 + fwd_dir * 0.12
	_seat_pos.y = car_pos.y + 0.06
	_door_pos = car_pos + left_dir * 2.02 + fwd_dir * 0.08
	_door_pos.y = car_pos.y
	if _player_node.get("model_root") != null:
		var mr := _player_node.get("model_root") as Node3D
		if mr != null:
			mr.position.y = 0.0
			mr.scale = Vector3.ONE
	_player_node.visible = true
	_player_node.global_position = _seat_pos
	_player_node.rotation.y = car_yaw + PI * 0.5
	_enter_phase(Phase.OPEN, 0.34)
	_tween_door(true, 0.32)

func cancel() -> void:
	mode = Mode.IDLE
	phase = Phase.NONE
	camera_blend_weight = 0.0
	_set_player_pose("none", 0.0)
	_tween_door(false, 0.20)

func _set_player_pose(pose_name: String, weight: float) -> void:
	if _player_node != null and _player_node.has_method("set_external_pose"):
		_player_node.set_external_pose(pose_name, weight)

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

func _tween_door(open_it: bool, dur: float) -> void:
	if _real_door_node == null or not is_instance_valid(_real_door_node):
		return
	if _door_tween != null and _door_tween.is_valid():
		_door_tween.kill()
	var target_rot: Vector3 = (_real_door_rest_rot + _door_open_delta) if open_it else _real_door_rest_rot
	_door_tween = create_tween()
	_door_tween.set_trans(Tween.TRANS_CUBIC)
	_door_tween.set_ease(Tween.EASE_OUT if open_it else Tween.EASE_IN)
	_door_tween.tween_property(_real_door_node, "rotation", target_rot, dur)

func tick(dt: float) -> Dictionary:
	if mode == Mode.IDLE or _car_root == null or _player_node == null:
		camera_blend_weight = lerpf(camera_blend_weight, 0.0, minf(1.0, dt * 6.0))
		return {"active": false, "cam_blend": camera_blend_weight}

	phase_timer += dt
	var t := clampf(phase_timer / maxf(phase_duration, 0.001), 0.0, 1.0)
	var s := t * t * (3.0 - 2.0 * t)
	var left_dir := -_car_root.global_transform.basis.x
	var fwd_dir := -_car_root.global_transform.basis.z
	var cam_side_pos := _car_root.global_position + left_dir * 4.6 - fwd_dir * 1.45 + Vector3.UP * 1.62
	var cam_look_pos := _car_root.global_position + left_dir * 0.85 + Vector3.UP * 0.92

	if mode == Mode.ENTERING:
		match phase:
			Phase.WALK:
				_player_node.global_position = _start_pos.lerp(_door_pos + left_dir * 0.45, s)
				_player_node.rotation.y = lerp_angle(_start_yaw, _car_yaw - PI * 0.5, s)
				_set_player_pose("none", 0.0)
				camera_blend_weight = lerpf(camera_blend_weight, 0.85, minf(1.0, dt * 6.0))
				if t >= 1.0:
					_enter_phase(Phase.ALIGN, 0.16)
			Phase.ALIGN:
				_player_node.global_position = _player_node.global_position.lerp(_door_pos, s)
				_player_node.rotation.y = lerp_angle(_player_node.rotation.y, _car_yaw - PI * 0.5, s)
				_set_player_pose("entry_open", s * 0.7)
				camera_blend_weight = lerpf(camera_blend_weight, 1.0, minf(1.0, dt * 8.0))
				if t >= 1.0:
					_enter_phase(Phase.OPEN, 0.34)
					_tween_door(true, 0.32)
			Phase.OPEN:
				_set_player_pose("entry_open", 1.0)
				camera_blend_weight = 1.0
				if t >= 1.0:
					_enter_phase(Phase.STEP, 0.22)
			Phase.STEP:
				_player_node.global_position = _door_pos.lerp(_door_pos.lerp(_seat_pos, 0.4), s)
				_set_player_pose("entry_climb", s * 0.65)
				camera_blend_weight = 1.0
				if t >= 1.0:
					_enter_phase(Phase.TURN, 0.18)
			Phase.TURN:
				_player_node.rotation.y = lerp_angle(_car_yaw - PI * 0.5, _car_yaw, s)
				_set_player_pose("entry_climb", 0.85)
				camera_blend_weight = 1.0
				if t >= 1.0:
					_enter_phase(Phase.CLIMB, 0.34)
			Phase.CLIMB:
				_player_node.global_position = _door_pos.lerp(_seat_pos, 0.4 + 0.6 * s)
				_set_player_pose("entry_climb", 1.0)
				var mr_in = _player_node.get("model_root")
				if mr_in is Node3D:
					(mr_in as Node3D).position.y = -0.26 * sin(t * PI)
				camera_blend_weight = lerpf(1.0, 0.0, clampf((t - 0.5) * 2.0, 0.0, 1.0))
				if t >= 1.0:
					if mr_in is Node3D:
						(mr_in as Node3D).position.y = 0.0
					_set_player_pose("none", 0.0)
					_player_node.visible = false
					_enter_phase(Phase.CLOSE, 0.28)
					_tween_door(false, 0.26)
			Phase.CLOSE:
				camera_blend_weight = lerpf(camera_blend_weight, 0.0, minf(1.0, dt * 8.0))
				if t >= 1.0:
					mode = Mode.IDLE
					phase = Phase.NONE
					entry_completed.emit()
	elif mode == Mode.EXITING:
		match phase:
			Phase.OPEN:
				_set_player_pose("exit_climb", 0.5 + 0.5 * s)
				camera_blend_weight = lerpf(camera_blend_weight, 1.0, minf(1.0, dt * 8.0))
				if t >= 1.0:
					_enter_phase(Phase.CLIMB, 0.34)
			Phase.CLIMB:
				_player_node.global_position = _seat_pos.lerp(_door_pos, s)
				_set_player_pose("exit_climb", 1.0 - s * 0.4)
				var mr_out = _player_node.get("model_root")
				if mr_out is Node3D:
					(mr_out as Node3D).position.y = -0.22 * sin(t * PI)
				if t >= 1.0:
					if mr_out is Node3D:
						(mr_out as Node3D).position.y = 0.0
					_enter_phase(Phase.AWAY, 0.24)
			Phase.AWAY:
				_player_node.global_position = _door_pos.lerp(_door_pos + left_dir * 0.45, s)
				_player_node.rotation.y = lerp_angle(_car_yaw + PI * 0.5, _car_yaw + 0.35, s)
				_set_player_pose("exit_climb", maxf(0.0, 0.6 * (1.0 - s)))
				camera_blend_weight = lerpf(camera_blend_weight, 0.35, minf(1.0, dt * 6.0))
				if t >= 1.0:
					_set_player_pose("none", 0.0)
					_enter_phase(Phase.CLOSE, 0.28)
					_tween_door(false, 0.26)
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
