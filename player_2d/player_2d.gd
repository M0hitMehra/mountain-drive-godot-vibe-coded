extends CharacterBody2D
## Godot 4.8 完整 2D 玩家移动、攀爬、载具上下车与动画状态机控制器
## 遵循技能：godot-2d-movement / godot-animation / godot-physics / godot-nodes-scenes / game-feel
## 注意：所有动画占位片段已在 _ensure_placeholder_animations() 中自动生成，均标记了 TODO 供后续替换真实素材

# ---------------------------------------------------------------------------
# 移动与跳跃参数（可调）
# ---------------------------------------------------------------------------
@export_group("Movement")
@export var walk_speed: float = 180.0          # 行走速度（像素/秒）
@export var run_speed: float = 310.0           # 奔跑速度（按住 Shift）
@export var acceleration: float = 1600.0       # 加速度（move_toward 平滑过渡）
@export var deceleration: float = 1800.0       # 减速度
@export var air_control: float = 0.72          # 空中水平控制比例
@export var top_down_8dir: bool = false        # false=横版平台（支持跳跃/土狼时间），true=俯视8方向

@export_group("Jump & Feel")
@export var jump_velocity: float = -460.0      # 跳跃初速度（负数向上）
@export var gravity: float = 1280.0            # 重力加速度
@export var jump_cut_multiplier: float = 0.45  # 松开跳跃键时速度衰减（可变跳跃高度）
@export var coyote_time: float = 0.12          # 土狼时间（离开平台边缘后仍可起跳）
@export var jump_buffer_time: float = 0.12     # 跳跃缓冲（落地前提前按键）

@export_group("Climbing")
@export var climb_max_height: float = 64.0     # 最大可攀爬障碍高度
@export var climb_check_distance: float = 18.0 # 前方障碍检测距离
@export var climb_duration: float = 0.48       # 攀爬总耗时（比普通移动慢，体现沉重感）

@export_group("Vehicle Interaction")
@export var interact_cooldown: float = 0.30    # 上下车冷却时间，防止同帧重复触发

# ---------------------------------------------------------------------------
# 节点引用（支持 @onready 安全获取）
# ---------------------------------------------------------------------------
@onready var sprite: Sprite2D = get_node_or_null("Sprite2D") as Sprite2D
@onready var anim_player: AnimationPlayer = get_node_or_null("AnimationPlayer") as AnimationPlayer
@onready var anim_tree: AnimationTree = get_node_or_null("AnimationTree") as AnimationTree
@onready var camera: Camera2D = get_node_or_null("Camera2D") as Camera2D
@onready var col_shape: CollisionShape2D = get_node_or_null("CollisionShape2D") as CollisionShape2D

# 状态枚举与运行时变量
enum PlayerState { GROUND, AIR, CLIMBING, IN_VEHICLE, TRANSITIONING }
var state: PlayerState = PlayerState.GROUND

var _state_machine: AnimationNodeStateMachinePlayback = null
var _coyote_timer: float = 0.0
var _jump_buffer_timer: float = 0.0
var _interact_cd_timer: float = 0.0
var _was_on_floor: bool = true
var _last_fall_speed: float = 0.0
var _facing_dir: float = 1.0 # 1=右, -1=左
var _base_sprite_scale: Vector2 = Vector2.ONE
var _shake_strength: float = 0.0
var _active_vehicle: Node2D = null
var _nearby_vehicle: Node2D = null
var _active_tween: Tween = null


func _ready() -> void:
	# 1. 确保工程存在所需的 InputMap 动作（若缺失则动态注册默认按键提示）
	_ensure_default_inputs()

	if sprite != null:
		_base_sprite_scale = sprite.scale

	# 2. 俯视 8 方向模式使用 MOTION_MODE_FLOATING；横版使用 MOTION_MODE_GROUNDED
	motion_mode = CharacterBody2D.MOTION_MODE_FLOATING if top_down_8dir else CharacterBody2D.MOTION_MODE_GROUNDED
	floor_stop_on_slope = true
	floor_snap_length = 6.0

	# 3. 确保所有必需动画片段存在（缺失则生成占位动画并标 TODO）
	_ensure_placeholder_animations()

	# 4. 配置并激活 AnimationTree + AnimationNodeStateMachine
	_setup_animation_tree()


func _physics_process(delta: float) -> void:
	# 更新各类冷却与屏幕震动衰减
	_interact_cd_timer = maxf(0.0, _interact_cd_timer - delta)
	_update_screen_shake(delta)

	# 处于过渡动画（上下车/攀爬）时不接受普通移动输入
	if state == PlayerState.CLIMBING or state == PlayerState.TRANSITIONING:
		return

	# 在载具内时，监听下车键（带冷却保护）
	if state == PlayerState.IN_VEHICLE:
		if _active_vehicle != null and is_instance_valid(_active_vehicle):
			global_position = _active_vehicle.global_position
		if Input.is_action_just_pressed("interact") and _interact_cd_timer <= 0.0:
			exit_vehicle()
		return

	# 检测附近可交互载具并触发上车
	if _nearby_vehicle != null and is_instance_valid(_nearby_vehicle):
		if Input.is_action_just_pressed("interact") and _interact_cd_timer <= 0.0:
			enter_vehicle(_nearby_vehicle)
			return

	# 读取 8 方向输入向量（自动应用死区并归一化长度 <= 1）
	var input_vec: Vector2 = Input.get_vector("move_left", "move_right", "move_up", "move_down")
	var is_sprinting: bool = Input.is_action_pressed("sprint")
	var target_speed: float = run_speed if is_sprinting else walk_speed

	if input_vec.x != 0.0:
		_facing_dir = signf(input_vec.x)
		if sprite != null:
			sprite.flip_h = (_facing_dir < 0.0)

	# ---------------- 俯视 8 方向模式 ----------------
	if top_down_8dir:
		var target_vel: Vector2 = input_vec * target_speed
		var rate: float = acceleration if input_vec.length() > 0.05 else deceleration
		velocity = velocity.move_toward(target_vel, rate * delta)
		move_and_slide()
		_update_ground_animation(velocity.length(), is_sprinting)
		if Input.is_action_just_pressed("climb") and input_vec.length() > 0.1:
			_try_climb(input_vec.normalized())
		return

	# ---------------- 横版平台模式（含重力/土狼时间/跳跃缓冲/可变高度） ----------------
	var on_floor_now: bool = is_on_floor()

	# 土狼时间与跳跃缓冲计时
	if on_floor_now:
		_coyote_timer = coyote_time
	else:
		_coyote_timer = maxf(0.0, _coyote_timer - delta)

	if Input.is_action_just_pressed("jump"):
		_jump_buffer_timer = jump_buffer_time
	else:
		_jump_buffer_timer = maxf(0.0, _jump_buffer_timer - delta)

	# 重力应用
	if not on_floor_now:
		velocity.y += gravity * delta
		_last_fall_speed = maxf(_last_fall_speed, velocity.y)

	# 水平加速与减速（使用 move_toward 平滑过渡）
	var accel_val: float = (acceleration if input_vec.x != 0.0 else deceleration) * (1.0 if on_floor_now else air_control)
	velocity.x = move_toward(velocity.x, input_vec.x * target_speed, accel_val * delta)

	# 触发跳跃（支持土狼时间 + 跳跃缓冲）
	if _jump_buffer_timer > 0.0 and _coyote_timer > 0.0:
		velocity.y = jump_velocity
		_coyote_timer = 0.0
		_jump_buffer_timer = 0.0
		_play_squash_stretch(Vector2(0.82, 1.24), 0.12) # 起跳拉伸
		_travel_state(&"jump")

	# 可变跳跃高度：上升途中提前松开跳跃键则衰减垂直速度
	if Input.is_action_just_released("jump") and velocity.y < 0.0:
		velocity.y *= jump_cut_multiplier

	# 攀爬检测：面对障碍物 + 按住方向键 + 攀爬键
	if Input.is_action_just_pressed("climb") and absf(input_vec.x) > 0.1:
		if _try_climb(Vector2(_facing_dir, 0.0)):
			return

	# 执行物理移动
	move_and_slide()

	# 落地反馈与状态切换（game-feel：落地挤压 + 速度相关微震）
	var landed_this_frame: bool = (not _was_on_floor) and is_on_floor()
	if landed_this_frame:
		var impact_norm: float = clampf(_last_fall_speed / 700.0, 0.15, 1.0)
		_play_squash_stretch(Vector2(1.0 + 0.24 * impact_norm, 1.0 - 0.22 * impact_norm), 0.14)
		_add_screen_shake(impact_norm * 7.5)
		_travel_state(&"land")
		_last_fall_speed = 0.0
	elif not is_on_floor():
		state = PlayerState.AIR
		if velocity.y < -10.0:
			_travel_state(&"jump")
		else:
			_travel_state(&"fall")
	else:
		state = PlayerState.GROUND
		_update_ground_animation(absf(velocity.x), is_sprinting)

	_was_on_floor = is_on_floor()


# ---------------------------------------------------------------------------
# 攀爬系统（类似 CharacterStep：检测前方障碍物顶部是否可站立）
# ---------------------------------------------------------------------------
func _try_climb(dir: Vector2) -> bool:
	# 1. 检测前方是否存在墙体/障碍物
	var forward_hit := move_and_collide(dir * climb_check_distance, true)
	if forward_hit == null:
		return false

	# 2. 检测障碍物顶部是否有足够可站立空间（从头顶上方斜向前探测再向下落点）
	var top_probe_offset := Vector2(dir.x * (climb_check_distance + 10.0), -climb_max_height)
	var saved_pos := global_position
	var ceiling_block := move_and_collide(Vector2(0.0, -climb_max_height), true)
	if ceiling_block != null:
		_play_cannot_climb_feedback()
		return false

	# 测试顶部前方是否通畅
	global_position = saved_pos + Vector2(0.0, -climb_max_height)
	var ledge_block := move_and_collide(Vector2(dir.x * (climb_check_distance + 10.0), 0.0), true)
	if ledge_block != null:
		global_position = saved_pos
		_play_cannot_climb_feedback()
		return false

	# 从上方落回顶部表面确认落点
	global_position = saved_pos + top_probe_offset
	var floor_hit := move_and_collide(Vector2(0.0, climb_max_height + 16.0), true)
	var stand_pos: Vector2 = global_position
	if floor_hit != null:
		stand_pos = saved_pos + top_probe_offset + floor_hit.get_travel()
	else:
		global_position = saved_pos
		_play_cannot_climb_feedback()
		return false

	global_position = saved_pos
	_start_climb_sequence(stand_pos)
	return true


func _start_climb_sequence(target_top_pos: Vector2) -> void:
	state = PlayerState.CLIMBING
	velocity = Vector2.ZERO
	_travel_state(&"climb")
	# TODO: 替换占位动画为真实 climb_start -> climb_loop -> climb_finish 片段
	if anim_player != null and anim_player.has_animation("climb_start"):
		_add_screen_shake(2.5) # 抓住边缘的“抓取”微震反馈

	_kill_tween()
	_active_tween = create_tween()
	# 短暂停顿模拟双手抓握发力感
	_active_tween.tween_interval(0.09)
	# 向上攀爬并轻微颤抖，体现力量与沉重感
	var mid_pos := Vector2(global_position.x, target_top_pos.y - 6.0)
	_active_tween.tween_property(self, "global_position", mid_pos, climb_duration * 0.62) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_active_tween.parallel().tween_callback(func(): _add_screen_shake(1.8))
	# 翻上平台顶部
	_active_tween.tween_property(self, "global_position", target_top_pos, climb_duration * 0.38) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_active_tween.tween_callback(func():
		_play_squash_stretch(Vector2(1.14, 0.88), 0.10)
		state = PlayerState.GROUND
		_travel_state(&"idle")
	)


func _play_cannot_climb_feedback() -> void:
	# 无法攀爬时短暂红闪提示 + 轻微抖动
	_add_screen_shake(2.2)
	if sprite != null:
		var old_mod := sprite.modulate
		var tw := create_tween()
		tw.tween_property(sprite, "modulate", Color(1.0, 0.32, 0.32, 1.0), 0.08)
		tw.tween_property(sprite, "modulate", old_mod, 0.16)


# ---------------------------------------------------------------------------
# 载具上下车系统（配合 Vehicle2D 的 Area2D 交互范围使用）
# ---------------------------------------------------------------------------
func set_nearby_vehicle(vehicle: Node2D) -> void:
	_nearby_vehicle = vehicle


func clear_nearby_vehicle(vehicle: Node2D) -> void:
	if _nearby_vehicle == vehicle:
		_nearby_vehicle = null


func enter_vehicle(vehicle: Node2D) -> void:
	if vehicle == null or state == PlayerState.IN_VEHICLE or state == PlayerState.TRANSITIONING:
		return
	state = PlayerState.TRANSITIONING
	_active_vehicle = vehicle
	_interact_cd_timer = interact_cooldown
	velocity = Vector2.ZERO
	if col_shape != null:
		col_shape.set_deferred("disabled", true)

	_travel_state(&"car_enter")
	var seat_pos: Vector2 = vehicle.global_position
	if vehicle.has_method("get_seat_global_position"):
		seat_pos = vehicle.get_seat_global_position()

	_kill_tween()
	_active_tween = create_tween()
	# 从车门旁平滑过渡到驾驶座位置
	_active_tween.tween_property(self, "global_position", seat_pos, 0.38) \
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN_OUT)
	if camera != null:
		_active_tween.parallel().tween_property(camera, "zoom", Vector2(0.86, 0.86), 0.38)
	_active_tween.tween_callback(func():
		if sprite != null:
			sprite.visible = false
		_travel_state(&"car_idle")
		state = PlayerState.IN_VEHICLE
		if _active_vehicle != null and _active_vehicle.has_method("set_driver_active"):
			_active_vehicle.set_driver_active(true)
	)


func exit_vehicle() -> void:
	if _active_vehicle == null or state != PlayerState.IN_VEHICLE:
		return
	state = PlayerState.TRANSITIONING
	_interact_cd_timer = interact_cooldown
	if _active_vehicle.has_method("set_driver_active"):
		_active_vehicle.set_driver_active(false)

	var door_pos: Vector2 = _active_vehicle.global_position + Vector2(-42.0, 0.0)
	if _active_vehicle.has_method("get_door_exit_global_position"):
		door_pos = _active_vehicle.get_door_exit_global_position()

	if sprite != null:
		sprite.visible = true
	_travel_state(&"car_exit")

	_kill_tween()
	_active_tween = create_tween()
	_active_tween.tween_property(self, "global_position", door_pos, 0.36) \
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	if camera != null:
		_active_tween.parallel().tween_property(camera, "zoom", Vector2.ONE, 0.36)
	_active_tween.tween_callback(func():
		if col_shape != null:
			col_shape.set_deferred("disabled", false)
		_active_vehicle = null
		state = PlayerState.GROUND
		_travel_state(&"idle")
	)


# ---------------------------------------------------------------------------
# AnimationTree 状态机构建与过渡
# ---------------------------------------------------------------------------
func _setup_animation_tree() -> void:
	if anim_tree == null or anim_player == null:
		return
	anim_tree.anim_player = anim_tree.get_path_to(anim_player)
	if anim_tree.tree_root == null:
		var sm := AnimationNodeStateMachine.new()
		var state_names := ["idle", "walk", "run", "jump", "fall", "land", "climb", "car_enter", "car_exit", "car_idle"]
		for st_name in state_names:
			var clip_node := AnimationNodeAnimation.new()
			clip_node.animation = &"climb_loop" if st_name == "climb" else StringName(st_name)
			sm.add_node(StringName(st_name), clip_node)

		# 地面状态过渡（混合时间 0.15s，流畅自然）
		_add_trans(sm, &"idle", &"walk", 0.15)
		_add_trans(sm, &"walk", &"idle", 0.15)
		_add_trans(sm, &"walk", &"run", 0.15)
		_add_trans(sm, &"run", &"walk", 0.15)
		_add_trans(sm, &"idle", &"run", 0.15)
		_add_trans(sm, &"run", &"idle", 0.15)

		# 跳跃/下落/落地过渡（混合时间 0.05s，保证敏捷响应）
		for g in [&"idle", &"walk", &"run"]:
			_add_trans(sm, g, &"jump", 0.05)
			_add_trans(sm, g, &"fall", 0.05)
			_add_trans(sm, g, &"climb", 0.30)      # 攀爬进入混合 0.3s，增加重量感
			_add_trans(sm, g, &"car_enter", 0.15)
		_add_trans(sm, &"jump", &"fall", 0.05)
		_add_trans(sm, &"fall", &"land", 0.05)
		_add_trans(sm, &"land", &"idle", 0.12)
		_add_trans(sm, &"climb", &"idle", 0.20)
		_add_trans(sm, &"car_enter", &"car_idle", 0.12)
		_add_trans(sm, &"car_idle", &"car_exit", 0.12)
		_add_trans(sm, &"car_exit", &"idle", 0.15)

		anim_tree.tree_root = sm

	anim_tree.active = true
	_state_machine = anim_tree.get("parameters/playback") as AnimationNodeStateMachinePlayback
	if _state_machine != null:
		_state_machine.start(&"idle")


func _add_trans(sm: AnimationNodeStateMachine, from_st: StringName, to_st: StringName, xfade: float) -> void:
	var tr := AnimationNodeStateMachineTransition.new()
	tr.xfade_time = xfade
	sm.add_transition(from_st, to_st, tr)


func _travel_state(target: StringName) -> void:
	if _state_machine != null:
		_state_machine.travel(target)


func _update_ground_animation(spd: float, sprinting: bool) -> void:
	if spd < 12.0:
		_travel_state(&"idle")
	elif sprinting and spd > walk_speed * 0.85:
		_travel_state(&"run")
	else:
		_travel_state(&"walk")


# ---------------------------------------------------------------------------
# 占位动画生成器（若缺少真实剪辑则自动创建并标 TODO）
# ---------------------------------------------------------------------------
func _ensure_placeholder_animations() -> void:
	if anim_player == null:
		return
	var lib: AnimationLibrary = anim_player.get_animation_library(&"") if anim_player.has_animation_library(&"") else null
	if lib == null:
		lib = AnimationLibrary.new()
		anim_player.add_animation_library(&"", lib)

	# TODO: 替换以下全部占位动画为真实骨骼/序列帧资产
	var required_clips := {
		"idle": [0.8, true],
		"walk": [0.5, true],
		"run": [0.35, true],
		"jump": [0.25, false],
		"fall": [0.4, true],
		"land": [0.18, false],
		"climb_start": [0.15, false],
		"climb_loop": [0.4, true],
		"climb_finish": [0.2, false],
		"car_enter": [0.38, false],
		"car_exit": [0.36, false],
		"car_idle": [0.8, true],
		"car_drive": [0.5, true],
	}
	for clip_name in required_clips.keys():
		if lib.has_animation(clip_name):
			continue
		var info: Array = required_clips[clip_name]
		var anim := Animation.new()
		anim.length = float(info[0])
		anim.loop_mode = Animation.LOOP_LINEAR if bool(info[1]) else Animation.LOOP_NONE
		if sprite != null:
			var t := anim.add_track(Animation.TYPE_VALUE)
			anim.track_set_path(t, NodePath("Sprite2D:position:y"))
			anim.track_insert_key(t, 0.0, 0.0)
			anim.track_insert_key(t, anim.length * 0.5, -4.0 if clip_name in ["walk", "run", "climb_loop"] else -2.0)
			anim.track_insert_key(t, anim.length, 0.0)
		lib.add_animation(clip_name, anim)


# ---------------------------------------------------------------------------
# Game Feel 工具函数（挤压拉伸 + 屏幕震动 + 安全 Tween）
# ---------------------------------------------------------------------------
func _play_squash_stretch(target_scale: Vector2, duration: float) -> void:
	if sprite == null:
		return
	var tw := create_tween()
	tw.tween_property(sprite, "scale", _base_sprite_scale * target_scale, duration * 0.4) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_property(sprite, "scale", _base_sprite_scale, duration * 0.6) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


func _add_screen_shake(amount: float) -> void:
	_shake_strength = minf(12.0, _shake_strength + amount)


func _update_screen_shake(delta: float) -> void:
	if camera == null:
		return
	if _shake_strength > 0.05:
		camera.offset = Vector2(randf_range(-_shake_strength, _shake_strength), randf_range(-_shake_strength, _shake_strength))
		_shake_strength = move_toward(_shake_strength, 0.0, delta * 28.0)
	else:
		camera.offset = Vector2.ZERO


func _kill_tween() -> void:
	if _active_tween != null and _active_tween.is_valid():
		_active_tween.kill()
	_active_tween = null


func _ensure_default_inputs() -> void:
	var defaults := {
		"move_left": KEY_A,
		"move_right": KEY_D,
		"move_up": KEY_W,
		"move_down": KEY_S,
		"jump": KEY_SPACE,
		"sprint": KEY_SHIFT,
		"climb": KEY_E,
		"interact": KEY_F,
	}
	for act in defaults.keys():
		if not InputMap.has_action(act):
			InputMap.add_action(act)
			var ev := InputEventKey.new()
			ev.keycode = defaults[act]
			InputMap.action_add_event(act, ev)
