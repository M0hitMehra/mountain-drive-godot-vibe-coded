extends Node3D

const WorldScript = preload("res://scripts/world.gd")
const PlayerScript = preload("res://scripts/player_character.gd")
const SurfaceType = preload("res://scripts/surface_type.gd")
const CarEntryController = preload("res://scripts/car_entry.gd")
const WaterSplashFX = preload("res://scripts/water_splash_fx.gd")
const DecalPool = preload("res://scripts/decal_pool.gd")
const BoidsFlock = preload("res://scripts/boids_flock.gd")
const StreetLife = preload("res://scripts/street_life.gd")
const LensRainShader = preload("res://shaders/lens_rain_refraction.gdshader")
const FEATURE_SCRIPTS := [
	preload("res://features/01_photoscanned_assets.gd"),
	preload("res://features/02_clearcoat_flake.gd"),
	preload("res://features/03_dynamic_reflections.gd"),
	preload("res://features/04_parallax_occlusion.gd"),
	preload("res://features/05_leaf_translucency.gd"),
	preload("res://features/06_cascaded_shadows.gd"),
	preload("res://features/07_ripple_simulation.gd"),
	preload("res://features/08_volumetric_smoke.gd"),
	preload("res://features/09_heat_haze.gd"),
	preload("res://features/10_god_rays.gd"),
	preload("res://features/11_motion_blur.gd"),
]

var world
var world_env: WorldEnvironment
var environment: Environment
var sun: DirectionalLight3D
var sky_material: ShaderMaterial
var camera: Camera3D
var car_root: Node3D
var car_visual: Node3D
var headlight_l: SpotLight3D
var headlight_r: SpotLight3D
var headlight_fill: SpotLight3D
var taillight_glow: SpotLight3D
var headlight_fx: Array[Node3D] = []
var rain: GPUParticles3D
var rain_mat: StandardMaterial3D
var hud_layer: CanvasLayer
var hud: Label
var status: Label
var modules: Array = []
var ctx: Dictionary = {}
var speed = 0.0
var distance = 0.0
var lateral = -2.6 # Right-hand lane (world.right = dir x DOWN = driver left)
var lateral_velocity = 0.0
var car_pos := Vector3.ZERO
var car_yaw := 0.0
var car_vel := Vector3.ZERO
var car_yaw_rate := 0.0
var wheel_spin_angle := 0.0
var wheel_nodes: Array[Node3D] = []
var steer_knuckle_nodes: Array[Node3D] = []
var steering_wheel_node: Node3D
var steering_wheel_rest_rot: Vector3 = Vector3.ZERO
var _wheel_spin_axis: Vector3 = Vector3.RIGHT
var body_pitch := 0.0
var body_roll := 0.0
var susp_y := 0.0
var susp_vel := 0.0
var susp_corners: PackedFloat32Array = PackedFloat32Array([0.0, 0.0, 0.0, 0.0]) # FL, FR, RL, RR
var susp_corner_vels: PackedFloat32Array = PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
var boids_flock: BoidsFlock
var street_life: StreetLife
var lens_rain_layer: CanvasLayer
var lens_rain_mat: ShaderMaterial
var car_visual_base_y := 0.0
var current_gear := 1
var current_rpm := 900.0
var cam_mode := 0
const CAM_NAMES := ["Chase Far", "Chase Near", "Hood", "Bumper", "Orbit"]
var cam_yaw := 0.0
var cam_orbit_yaw := 0.0
var cam_orbit_pitch := 0.22
var cam_orbit_dragging := false
var cam_orbit_release_timer := 0.0
var cam_look_back := false
var cam_roll := 0.0
var cam_shake := 0.0
var wall_damage_cooldown := 0.0
var car_ground_normal := Vector3.UP
var part_health := {"front": 100.0, "rear": 100.0, "left": 100.0, "right": 100.0}
var destroyed := false
var respawn_timer := 0.0
var blast_time := 0.0
var blast_light: OmniLight3D
var blast_fireball: MeshInstance3D
var blast_fireball_mat: StandardMaterial3D
var blast_ring: MeshInstance3D
var blast_ring_mat: StandardMaterial3D
var blast_smoke: GPUParticles3D
var impact_sparks: GPUParticles3D
var destroy_banner: Label
var part_label: Label
var current_sun_dir := Vector3(0.35, 0.55, -0.75)
var current_moon_dir := Vector3(-0.35, 0.45, 0.82)
var steering = 0.0
var throttle = 0.0
var brake_input = 0.0
var drift_active = false
var elapsed = 0.0
var health = 100.0
var weather = 0.30
var puddle_level := 0.72
var rain_target = true
var cycle = true
var time_of_day = 0.64
var weather_clock = 0.0
var env_clock = 1.0
var paused = false
var current_car_idx := 0
const CAR_PRESETS := [
	{"name": "Apex Vision", "model": "res://assets/CarConcept.glb", "rot_y": PI, "scale": 1.22, "color": Color(0.86, 0.90, 0.95), "flake": Color(0.75, 0.88, 1.0), "top_spd": 64.0, "accel": 21.5, "grip": 7.8, "wing": false, "splitter": false},
	{"name": "Spectral GT RS", "model": "res://assets/spectral_gt_rs_game_ready.glb", "rot_y": PI * 0.5, "scale": 1.08, "color": Color(0.78, 0.14, 0.16), "flake": Color(1.0, 0.42, 0.28), "top_spd": 72.0, "accel": 25.0, "grip": 7.4, "wing": false, "splitter": false},
	{"name": "Mid-Engine Supercar", "model": "res://assets/supercar_mid_engine.glb", "rot_y": PI, "scale": 1.22, "color": Color(0.14, 0.36, 0.86), "flake": Color(0.58, 0.78, 1.0), "top_spd": 76.0, "accel": 26.5, "grip": 8.4, "wing": false, "splitter": false},
	{"name": "Basic GT (Procedural)", "model": "__procedural__", "rot_y": 0.0, "scale": 1.0, "color": Color(0.18, 0.72, 0.56), "flake": Color(0.75, 1.0, 0.90), "top_spd": 60.0, "accel": 19.5, "grip": 7.6, "wing": false, "splitter": false},
]
var active_car_model: Node3D
var car_model_cache: Dictionary = {}
var crash_player: AudioStreamPlayer
var boom_player: AudioStreamPlayer
var glass_player: AudioStreamPlayer
var debris_player: AudioStreamPlayer
var sfx_enabled := true
var light_mode := 0 # 0=AUTO, 1=ON, 2=OFF
const LIGHT_MODE_NAMES := ["AUTO", "ON", "OFF"]
var headlight_broken_l := false
var headlight_broken_r := false
var zone_detached := {"front": false, "rear": false, "left": false, "right": false}
var glass_shattered := false
var debris_bodies: Array[RigidBody3D] = []
var glass_burst: GPUParticles3D
var damage_smoke: GPUParticles3D
var damage_smoke_mat: StandardMaterial3D
var damage_fire: GPUParticles3D
var damage_fire_mat: StandardMaterial3D
var offroad_dust: GPUParticles3D
var surface_name := "Asphalt"
var surface_id := "asphalt"
var surface_grip_mult := 1.0
var surface_bump_mult := 1.0
var current_zone_name := "Mountain Highway"
var car_entry: CarEntryController
var splash_fx: WaterSplashFX
var decal_pool: DecalPool
var _car_ripple_timer := 0.0
var _tire_track_timer := 0.0
var _entry_cam_state: Dictionary = {}
var player_node: CharacterBody3D
var seated_driver: Node3D
var on_foot := false
var prompt_label: Label
var car_aero_root: Node3D
var car_wing_mesh: MeshInstance3D
var car_splitter_mesh: MeshInstance3D
var pause_layer: CanvasLayer
var pause_puddle_label: Label
var pause_car_btn: Button
var pause_rain_btn: Button
var pause_cycle_btn: Button
var pause_cam_btn: Button
var pause_audio_btn: Button
var camera_ready = false
var playtest_active = false
var playtest_speed_override = -1.0
var playtest_steer_override = 0.0
var playtest_drift_override = false
var audio_player: AudioStreamPlayer
var audio_playback: AudioStreamGeneratorPlayback
var audio_phase = 0.0
var audio_on = false

func _ready() -> void:
	setup_environment()
	world=WorldScript.new()
	add_child(world)
	world.load_world()
	setup_car()
	decal_pool = DecalPool.new()
	add_child(decal_pool)
	splash_fx = WaterSplashFX.new()
	add_child(splash_fx)
	setup_player()
	if player_node != null:
		player_node.decal_pool = decal_pool
		player_node.splash_fx = splash_fx
	car_entry = CarEntryController.new()
	add_child(car_entry)
	car_entry.setup(car_root, player_node)
	car_entry.entry_completed.connect(_on_door_entry_completed)
	car_entry.exit_completed.connect(_on_door_exit_completed)
	boids_flock = BoidsFlock.new()
	add_child(boids_flock)
	street_life = StreetLife.new()
	add_child(street_life)
	if world != null and world.road_graph != null:
		street_life.populate(world.road_graph)
	setup_lens_rain_refraction()
	setup_fx()
	setup_rain()
	setup_hud()
	setup_pause_menu()
	setup_audio()
	reset_car_to_road(0.0)
	update_car(0.0)
	update_camera(1.0)
	update_environment()
	setup_features()
	car_visual_base_y = car_visual.position.y
	# Scale default initial CarConcept.glb to match real-life road proportions & bind real door/steering
	if car_visual.get_child_count() > 0:
		active_car_model = car_visual.get_child(0) as Node3D
		active_car_model.scale = Vector3.ONE * float(CAR_PRESETS[0]["scale"])
		car_model_cache["res://assets/CarConcept.glb"] = preload("res://assets/CarConcept.glb")
		_bind_car_animated_parts(active_car_model, 0)
		if car_entry != null:
			car_entry.bind_car_model(active_car_model, 0)
	if "--playtest" in OS.get_cmdline_user_args():
		call_deferred("_run_playtest")

func setup_environment() -> void:
	world_env=WorldEnvironment.new()
	environment=Environment.new()
	environment.background_mode=Environment.BG_SKY
	var sky=Sky.new()
	sky.radiance_size=Sky.RADIANCE_SIZE_64
	sky.process_mode=Sky.PROCESS_MODE_INCREMENTAL
	sky_material=ShaderMaterial.new()
	sky_material.shader=preload("res://shaders/sky.gdshader")
	sky_material.set_shader_parameter("panorama",preload("res://assets/sky.hdr"))
	sky.sky_material=sky_material
	environment.sky=sky
	environment.ambient_light_source=Environment.AMBIENT_SOURCE_SKY
	environment.ambient_light_energy=0.82
	environment.reflected_light_source=Environment.REFLECTION_SOURCE_SKY
	# Prompt #10: Filmic tone mapping (AgX) + subtle cinematic color grading
	environment.tonemap_mode=Environment.TONE_MAPPER_AGX
	environment.tonemap_exposure=1.04
	environment.tonemap_white=6.5
	environment.adjustment_enabled=true
	environment.adjustment_contrast=1.06
	environment.adjustment_saturation=1.08
	environment.fog_enabled=true
	environment.fog_light_color=Color(0.58,0.68,0.78)
	environment.fog_density=0.0013
	# Prompt #6: High-quality SSR (real-time reflections on wet asphalt; hardware RT not supported on Intel Iris Xe)
	environment.ssr_enabled=true
	environment.ssr_max_steps=40
	environment.ssr_fade_in=0.12
	environment.ssr_fade_out=1.6
	environment.ssr_depth_tolerance=0.18
	# Prompt #8: Emissive Bloom halo around neon signs, headlights & taillights
	environment.glow_enabled=true
	environment.glow_intensity=0.56
	environment.glow_strength=0.96
	environment.glow_bloom=0.18
	environment.glow_hdr_threshold=0.96
	world_env.environment=environment
	add_child(world_env)
	# Prompt #5: Soft PCF-filtered shadows with smooth cascade blending
	sun=DirectionalLight3D.new()
	sun.shadow_enabled=true
	sun.directional_shadow_mode=DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_blend_splits=true
	sun.directional_shadow_fade_start=0.78
	sun.directional_shadow_max_distance=120.0
	sun.shadow_bias=0.05
	sun.shadow_blur=2.4
	add_child(sun)
	camera=Camera3D.new()
	camera.fov=68.0
	camera.near=0.18
	camera.far=950.0
	add_child(camera)
	camera.current=true

func setup_car() -> void:
	car_root=Node3D.new()
	add_child(car_root)
	car_visual=Node3D.new()
	car_root.add_child(car_visual)
	var model=preload("res://assets/CarConcept.glb").instantiate() as Node3D
	car_visual.add_child(model)
	model.rotation.y=PI
	wheel_nodes.clear()
	for wn in ["WheelFrontL", "WheelFrontR", "WheelRearL", "WheelRearR"]:
		var wn_node := model.find_child(wn, true, false) as Node3D
		if wn_node != null:
			wheel_nodes.append(wn_node)

	# Grounded soft AO contact shadow quad directly under chassis (stays crisp even in overcast rain)
	var ao_grad := Gradient.new()
	ao_grad.offsets = PackedFloat32Array([0.0, 0.55, 1.0])
	ao_grad.colors = PackedColorArray([Color(0.0, 0.0, 0.0, 0.72), Color(0.0, 0.0, 0.0, 0.42), Color(0.0, 0.0, 0.0, 0.0)])
	var ao_tex := GradientTexture2D.new()
	ao_tex.width = 128
	ao_tex.height = 128
	ao_tex.fill = GradientTexture2D.FILL_RADIAL
	ao_tex.fill_from = Vector2(0.5, 0.5)
	ao_tex.fill_to = Vector2(0.5, 0.0)
	ao_tex.gradient = ao_grad
	var ao_mat := StandardMaterial3D.new()
	ao_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ao_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	ao_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	ao_mat.albedo_texture = ao_tex
	ao_mat.render_priority = -1
	var ao_plane := PlaneMesh.new()
	ao_plane.size = Vector2(2.65, 5.15)
	ao_plane.material = ao_mat
	var ao_inst := MeshInstance3D.new()
	ao_inst.name = "ContactShadowAO"
	ao_inst.mesh = ao_plane
	ao_inst.position = Vector3(0.0, -0.048, 0.0)
	ao_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	car_root.add_child(ao_inst)

	# Twin Forward+ headlights + soft wide fill beam + subtle lens glow
	headlight_fx.clear()
	var lens_mat := StandardMaterial3D.new()
	lens_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	lens_mat.albedo_color = Color(1.0, 0.96, 0.88)

	for side in [-1.0, 1.0]:
		var spot := SpotLight3D.new()
		spot.name = "HeadlightL" if side < 0.0 else "HeadlightR"
		spot.position = Vector3(side * 0.68, 0.72, -2.05)
		spot.rotation_degrees = Vector3(-6.0, side * -2.2, 0.0)
		spot.spot_range = 142.0
		spot.spot_angle = 42.0
		spot.spot_angle_attenuation = 0.42
		spot.spot_attenuation = 0.52
		spot.light_color = Color(1.0, 0.97, 0.92)
		spot.light_energy = 0.0
		car_root.add_child(spot)
		if side < 0.0:
			headlight_l = spot
		else:
			headlight_r = spot

		var lens := MeshInstance3D.new()
		var sph := SphereMesh.new()
		sph.radius = 0.055
		sph.height = 0.09
		sph.material = lens_mat
		lens.mesh = sph
		lens.position = Vector3(side * 0.68, 0.68, -2.14)
		lens.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		lens.visible = false
		car_root.add_child(lens)
		headlight_fx.append(lens)

	headlight_fill = SpotLight3D.new()
	headlight_fill.name = "HeadlightFill"
	headlight_fill.position = Vector3(0.0, 1.05, -1.75)
	headlight_fill.rotation_degrees = Vector3(-11.0, 0.0, 0.0)
	headlight_fill.spot_range = 82.0
	headlight_fill.spot_angle = 58.0
	headlight_fill.spot_angle_attenuation = 0.55
	headlight_fill.spot_attenuation = 0.58
	headlight_fill.light_color = Color(0.95, 0.96, 1.0)
	headlight_fill.light_energy = 0.0
	car_root.add_child(headlight_fill)

	taillight_glow = SpotLight3D.new()
	taillight_glow.name = "TailLightGlow"
	taillight_glow.position = Vector3(0.0, 0.44, 2.58)
	taillight_glow.rotation_degrees = Vector3(-40.0, 180.0, 0.0)
	taillight_glow.spot_range = 6.2
	taillight_glow.spot_angle = 44.0
	taillight_glow.spot_angle_attenuation = 1.15
	taillight_glow.spot_attenuation = 1.35
	taillight_glow.light_color = Color(1.0, 0.12, 0.06)
	taillight_glow.light_energy = 0.0
	taillight_glow.shadow_enabled = false
	car_root.add_child(taillight_glow)

func setup_rain() -> void:
	rain=GPUParticles3D.new()
	rain.amount=900
	rain.lifetime=1.10
	rain.local_coords=false
	rain.visibility_aabb=AABB(Vector3(-28,-22,-28),Vector3(56,44,56))
	var process=ParticleProcessMaterial.new()
	process.particle_flag_align_y=true
	process.emission_shape=ParticleProcessMaterial.EMISSION_SHAPE_BOX
	process.emission_box_extents=Vector3(24,13,24)
	process.direction=Vector3(-0.08,-1,0)
	process.spread=1.8
	process.initial_velocity_min=16.0
	process.initial_velocity_max=22.0
	process.gravity=Vector3(0,-1,0)
	rain.process_material=process

	var rain_grad := Gradient.new()
	rain_grad.offsets = PackedFloat32Array([0.0, 0.35, 0.7, 1.0])
	rain_grad.colors = PackedColorArray([Color(0.80, 0.88, 0.96, 0.0), Color(0.82, 0.90, 0.98, 0.9), Color(0.82, 0.90, 0.98, 0.5), Color(0.80, 0.88, 0.96, 0.0)])
	var rain_tex := GradientTexture2D.new()
	rain_tex.width = 16
	rain_tex.height = 64
	rain_tex.fill = GradientTexture2D.FILL_LINEAR
	rain_tex.fill_from = Vector2(0.5, 0.0)
	rain_tex.fill_to = Vector2(0.5, 1.0)
	rain_tex.gradient = rain_grad
	var quad=QuadMesh.new()
	quad.size=Vector2(0.0055,0.44)
	rain_mat=StandardMaterial3D.new()
	rain_mat.shading_mode=BaseMaterial3D.SHADING_MODE_UNSHADED
	rain_mat.transparency=BaseMaterial3D.TRANSPARENCY_ALPHA
	rain_mat.albedo_texture=rain_tex
	rain_mat.albedo_color=Color(0.76,0.85,0.95,0.28)
	rain_mat.cull_mode=BaseMaterial3D.CULL_DISABLED
	quad.material=rain_mat
	rain.draw_pass_1=quad
	rain.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(rain)

func setup_hud() -> void:
	hud_layer=CanvasLayer.new()
	hud_layer.layer=10
	add_child(hud_layer)
	var panel=PanelContainer.new()
	panel.position=Vector2(20,18)
	var style=StyleBoxFlat.new()
	style.bg_color=Color(0.035,0.055,0.075,0.86)
	style.set_corner_radius_all(10)
	style.content_margin_left=16
	style.content_margin_right=16
	style.content_margin_top=10
	style.content_margin_bottom=10
	panel.add_theme_stylebox_override("panel",style)
	hud_layer.add_child(panel)
	var box=VBoxContainer.new()
	panel.add_child(box)
	var title=Label.new()
	title.text="MOUNTAIN DRIVE  /  GODOT 4"
	title.add_theme_font_size_override("font_size",17)
	title.modulate=Color(0.72,0.90,1.0)
	box.add_child(title)
	hud=Label.new()
	hud.add_theme_font_size_override("font_size",15)
	box.add_child(hud)
	status=Label.new()
	status.add_theme_font_size_override("font_size",13)
	status.modulate=Color(0.72,0.81,0.87)
	box.add_child(status)
	part_label=Label.new()
	part_label.add_theme_font_size_override("font_size",12)
	part_label.modulate=Color(0.76,0.92,0.76)
	box.add_child(part_label)
	var help_panel=PanelContainer.new()
	help_panel.position=Vector2(20,148)
	var help_style=StyleBoxFlat.new()
	help_style.bg_color=Color(0.035,0.055,0.075,0.72)
	help_style.set_corner_radius_all(8)
	help_style.content_margin_left=12
	help_style.content_margin_right=12
	help_style.content_margin_top=6
	help_style.content_margin_bottom=6
	help_panel.add_theme_stylebox_override("panel",help_style)
	var help=Label.new()
	help.text="W/A/S/D Move  Shift Run  Space Jump/Vault  C Crouch  F Car  G Swap  L Lights  V Cam  P Pause" if on_foot else "W/S Drive  A/D Steer  Space Drift  F Exit Car  G Car  L Lights  V Cam  T Rain  P Pause"
	help.add_theme_font_size_override("font_size",13)
	help.add_theme_color_override("font_shadow_color",Color(0,0,0,0.75))
	help.add_theme_constant_override("shadow_offset_x",1)
	help.add_theme_constant_override("shadow_offset_y",1)
	help_panel.add_child(help)
	hud_layer.add_child(help_panel)
	destroy_banner=Label.new()
	destroy_banner.text="VEHICLE DESTROYED  —  RESPAWNING..."
	destroy_banner.add_theme_font_size_override("font_size",34)
	destroy_banner.modulate=Color(1.0,0.52,0.22)
	destroy_banner.add_theme_color_override("font_shadow_color",Color(0,0,0,0.9))
	destroy_banner.add_theme_constant_override("shadow_offset_x",2)
	destroy_banner.add_theme_constant_override("shadow_offset_y",2)
	destroy_banner.horizontal_alignment=HORIZONTAL_ALIGNMENT_CENTER
	destroy_banner.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	destroy_banner.position=Vector2(-320,-40)
	destroy_banner.custom_minimum_size=Vector2(640,60)
	destroy_banner.visible=false
	hud_layer.add_child(destroy_banner)
	prompt_label=Label.new()
	prompt_label.text=""
	prompt_label.add_theme_font_size_override("font_size",20)
	prompt_label.modulate=Color(0.95,0.97,1.0)
	prompt_label.add_theme_color_override("font_shadow_color",Color(0,0,0,0.85))
	prompt_label.add_theme_constant_override("shadow_offset_x",1)
	prompt_label.add_theme_constant_override("shadow_offset_y",1)
	prompt_label.horizontal_alignment=HORIZONTAL_ALIGNMENT_CENTER
	prompt_label.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	prompt_label.position=Vector2(-240,-92)
	prompt_label.custom_minimum_size=Vector2(480,36)
	prompt_label.visible=false
	hud_layer.add_child(prompt_label)

func setup_player() -> void:
	# Playable GTA-style on-foot character (CharacterBody3D + Jolt Physics + rigged Idle/Walk/Run)
	player_node = PlayerScript.new()
	player_node.name = "PlayerCharacter"
	add_child(player_node)
	# Visible seated driver inside the car cockpit while driving
	var packed := preload("res://assets/player_character.glb") as PackedScene
	if packed != null:
		seated_driver = packed.instantiate() as Node3D
		seated_driver.name = "SeatedDriver"
		seated_driver.position = Vector3(-0.36, 0.08, -0.05)
		seated_driver.rotation.y = 0.0
		seated_driver.scale = Vector3(0.76, 0.62, 0.76)
		for mi in seated_driver.find_children("*", "MeshInstance3D", true, false):
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		car_root.add_child(seated_driver)

func toggle_enter_exit_car() -> void:
	if destroyed or player_node == null:
		return
	if car_entry != null and car_entry.is_busy():
		return
	if not on_foot:
		# Exit vehicle using explicit door phase state machine: open -> climb -> away -> close
		var exit_car_vel := car_vel
		if exit_car_vel.length() < 2.5:
			car_vel = Vector3.ZERO
			speed = 0.0
		if is_instance_valid(seated_driver):
			seated_driver.visible = false
		if car_entry != null and exit_car_vel.length() < 2.5:
			car_entry.start_exit(car_pos, car_yaw)
		else:
			on_foot = true
			var door_offset := car_root.global_transform.basis.x * -1.95
			var exit_pos := car_pos + door_offset
			exit_pos.y = maxf(car_pos.y, float(world.ground_height(exit_pos.x, exit_pos.z)) + 0.04)
			player_node.activate_at(exit_pos, car_yaw + 0.35, exit_car_vel)
	else:
		# Enter vehicle only when close to the car: walk -> align -> open -> step -> turn -> climb -> close
		if player_node.global_position.distance_to(car_pos) <= 5.2:
			if car_entry != null:
				player_node.is_active = false
				car_entry.start_entry(car_pos, car_yaw, player_node.global_position, player_node.rotation.y)
			else:
				on_foot = false
				player_node.deactivate()
				if is_instance_valid(seated_driver):
					seated_driver.visible = true

func _on_door_entry_completed() -> void:
	on_foot = false
	if player_node != null:
		player_node.deactivate()
	if is_instance_valid(seated_driver):
		seated_driver.visible = true

func _on_door_exit_completed() -> void:
	on_foot = true
	if player_node != null:
		var exit_pos := player_node.global_position
		exit_pos.y = maxf(car_pos.y, float(world.ground_height(exit_pos.x, exit_pos.z)) + 0.04)
		player_node.activate_at(exit_pos, car_yaw + 0.35, Vector3.ZERO)

func setup_fx() -> void:
	# Impact sparks particle burst for directional collisions
	impact_sparks = GPUParticles3D.new()
	impact_sparks.name = "ImpactSparks"
	impact_sparks.amount = 64
	impact_sparks.lifetime = 0.45
	impact_sparks.one_shot = true
	impact_sparks.explosiveness = 0.92
	impact_sparks.local_coords = false
	impact_sparks.emitting = false
	var spark_proc := ParticleProcessMaterial.new()
	spark_proc.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	spark_proc.emission_sphere_radius = 0.18
	spark_proc.direction = Vector3(0.0, 0.7, 0.0)
	spark_proc.spread = 85.0
	spark_proc.initial_velocity_min = 4.5
	spark_proc.initial_velocity_max = 11.0
	spark_proc.gravity = Vector3(0.0, -14.0, 0.0)
	impact_sparks.process_material = spark_proc
	var spark_mesh := QuadMesh.new()
	spark_mesh.size = Vector2(0.14, 0.14)
	var sp_grad := Gradient.new()
	sp_grad.offsets = PackedFloat32Array([0.0, 0.35, 1.0])
	sp_grad.colors = PackedColorArray([Color(1.0, 0.96, 0.75, 1.0), Color(1.0, 0.68, 0.15, 0.8), Color(1.0, 0.28, 0.0, 0.0)])
	var sp_tex := GradientTexture2D.new()
	sp_tex.width = 32; sp_tex.height = 32
	sp_tex.fill = GradientTexture2D.FILL_RADIAL
	sp_tex.fill_from = Vector2(0.5, 0.5); sp_tex.fill_to = Vector2(0.5, 0.0)
	sp_tex.gradient = sp_grad
	var spark_mat := StandardMaterial3D.new()
	spark_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	spark_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	spark_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	spark_mat.albedo_texture = sp_tex
	spark_mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	spark_mesh.material = spark_mat
	impact_sparks.draw_pass_1 = spark_mesh
	add_child(impact_sparks)

	# Explosion FX: soft volumetric fireball plume + glowing core light + smoke burst (no flat geometric spheres)
	blast_light = OmniLight3D.new()
	blast_light.name = "BlastFlashLight"
	blast_light.omni_range = 30.0
	blast_light.light_color = Color(1.0, 0.58, 0.18)
	blast_light.light_energy = 0.0
	car_root.add_child(blast_light)

	blast_fireball = MeshInstance3D.new()
	blast_fireball.name = "BlastFireball"
	var fb_mesh := QuadMesh.new()
	fb_mesh.size = Vector2(4.2, 4.2)
	var fb_grad := Gradient.new()
	fb_grad.offsets = PackedFloat32Array([0.0, 0.25, 0.62, 1.0])
	fb_grad.colors = PackedColorArray([Color(1.0, 0.96, 0.72, 0.95), Color(1.0, 0.54, 0.12, 0.78), Color(0.85, 0.18, 0.02, 0.35), Color(0.2, 0.04, 0.0, 0.0)])
	var fb_tex := GradientTexture2D.new()
	fb_tex.width = 64; fb_tex.height = 64
	fb_tex.fill = GradientTexture2D.FILL_RADIAL
	fb_tex.fill_from = Vector2(0.5, 0.5); fb_tex.fill_to = Vector2(0.5, 0.0)
	fb_tex.gradient = fb_grad
	blast_fireball_mat = StandardMaterial3D.new()
	blast_fireball_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	blast_fireball_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	blast_fireball_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	blast_fireball_mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	blast_fireball_mat.albedo_texture = fb_tex
	blast_fireball_mat.albedo_color = Color(1.0, 0.9, 0.7, 0.0)
	fb_mesh.material = blast_fireball_mat
	blast_fireball.mesh = fb_mesh
	blast_fireball.position = Vector3(0.0, 1.05, 0.0)
	blast_fireball.visible = false
	car_root.add_child(blast_fireball)

	blast_ring = MeshInstance3D.new()
	blast_ring.name = "BlastShockwave"
	var ring_mesh := PlaneMesh.new()
	ring_mesh.size = Vector2(2.0, 2.0)
	var rg_grad := Gradient.new()
	rg_grad.offsets = PackedFloat32Array([0.0, 0.55, 0.76, 0.88, 1.0])
	rg_grad.colors = PackedColorArray([Color(1.0, 0.6, 0.2, 0.0), Color(1.0, 0.6, 0.2, 0.0), Color(1.0, 0.78, 0.36, 0.55), Color(1.0, 0.45, 0.12, 0.18), Color(1.0, 0.2, 0.0, 0.0)])
	var rg_tex := GradientTexture2D.new()
	rg_tex.width = 64; rg_tex.height = 64
	rg_tex.fill = GradientTexture2D.FILL_RADIAL
	rg_tex.fill_from = Vector2(0.5, 0.5); rg_tex.fill_to = Vector2(0.5, 0.0)
	rg_tex.gradient = rg_grad
	blast_ring_mat = StandardMaterial3D.new()
	blast_ring_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	blast_ring_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	blast_ring_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	blast_ring_mat.albedo_texture = rg_tex
	blast_ring_mat.albedo_color = Color(1.0, 0.85, 0.6, 0.0)
	ring_mesh.material = blast_ring_mat
	blast_ring.mesh = ring_mesh
	blast_ring.position = Vector3(0.0, 0.16, 0.0)
	blast_ring.visible = false
	car_root.add_child(blast_ring)

	blast_smoke = GPUParticles3D.new()
	blast_smoke.name = "BlastSmokeBurst"
	blast_smoke.amount = 110
	blast_smoke.lifetime = 2.0
	blast_smoke.one_shot = true
	blast_smoke.explosiveness = 0.88
	blast_smoke.local_coords = false
	blast_smoke.emitting = false
	var bs_proc := ParticleProcessMaterial.new()
	bs_proc.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	bs_proc.emission_sphere_radius = 0.9
	bs_proc.direction = Vector3(0.0, 1.0, 0.0)
	bs_proc.spread = 70.0
	bs_proc.initial_velocity_min = 3.0
	bs_proc.initial_velocity_max = 9.5
	bs_proc.gravity = Vector3(0.0, 2.2, 0.0)
	bs_proc.damping_min = 1.5
	bs_proc.damping_max = 3.0
	bs_proc.scale_min = 1.2
	bs_proc.scale_max = 2.8
	blast_smoke.process_material = bs_proc
	var bs_mesh := QuadMesh.new()
	bs_mesh.size = Vector2(2.2, 2.2)
	var bs_grad := Gradient.new()
	bs_grad.offsets = PackedFloat32Array([0.0, 0.35, 0.72, 1.0])
	bs_grad.colors = PackedColorArray([Color(0.30, 0.16, 0.08, 0.88), Color(0.18, 0.12, 0.10, 0.72), Color(0.08, 0.08, 0.08, 0.38), Color(0.04, 0.04, 0.04, 0.0)])
	var bs_tex := GradientTexture2D.new()
	bs_tex.width = 64; bs_tex.height = 64
	bs_tex.fill = GradientTexture2D.FILL_RADIAL
	bs_tex.fill_from = Vector2(0.5, 0.5); bs_tex.fill_to = Vector2(0.5, 0.0)
	bs_tex.gradient = bs_grad
	var bs_mat := StandardMaterial3D.new()
	bs_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	bs_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	bs_mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	bs_mat.albedo_texture = bs_tex
	bs_mesh.material = bs_mat
	blast_smoke.draw_pass_1 = bs_mesh
	car_root.add_child(blast_smoke)

	# Sparkling glass shatter burst (triggers on critical side/front/rear hits or blast)
	glass_burst = GPUParticles3D.new()
	glass_burst.name = "GlassShatterBurst"
	glass_burst.amount = 72
	glass_burst.lifetime = 0.95
	glass_burst.one_shot = true
	glass_burst.explosiveness = 0.96
	glass_burst.local_coords = false
	glass_burst.emitting = false
	var gl_proc := ParticleProcessMaterial.new()
	gl_proc.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	gl_proc.emission_box_extents = Vector3(0.75, 0.35, 1.1)
	gl_proc.direction = Vector3(0.0, 0.8, 0.0)
	gl_proc.spread = 88.0
	gl_proc.initial_velocity_min = 3.8
	gl_proc.initial_velocity_max = 10.5
	gl_proc.gravity = Vector3(0.0, -14.0, 0.0)
	gl_proc.angular_velocity_min = -360.0
	gl_proc.angular_velocity_max = 360.0
	glass_burst.process_material = gl_proc
	var gl_mesh := QuadMesh.new()
	gl_mesh.size = Vector2(0.09, 0.09)
	var gl_mat := StandardMaterial3D.new()
	gl_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	gl_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	gl_mat.albedo_color = Color(0.78, 0.92, 1.0, 0.88)
	gl_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	gl_mesh.material = gl_mat
	glass_burst.draw_pass_1 = gl_mesh
	car_root.add_child(glass_burst)

	# Persistent universal hood damage smoke (compact & translucent so it NEVER blinds the camera!)
	damage_smoke = GPUParticles3D.new()
	damage_smoke.name = "UniversalDamageSmoke"
	damage_smoke.position = Vector3(0.0, 0.92, -1.45)
	damage_smoke.amount = 36
	damage_smoke.lifetime = 0.85
	damage_smoke.local_coords = false
	damage_smoke.emitting = false
	var ds_proc := ParticleProcessMaterial.new()
	ds_proc.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	ds_proc.emission_box_extents = Vector3(0.28, 0.06, 0.24)
	ds_proc.direction = Vector3(0.32, 1.0, 0.06)
	ds_proc.spread = 18.0
	ds_proc.initial_velocity_min = 0.9
	ds_proc.initial_velocity_max = 2.0
	ds_proc.gravity = Vector3(0.0, 2.2, 0.0)
	ds_proc.scale_min = 0.42
	ds_proc.scale_max = 0.82
	damage_smoke.process_material = ds_proc
	var ds_mesh := QuadMesh.new()
	ds_mesh.size = Vector2(0.46, 0.46)
	var ds_grad := Gradient.new()
	ds_grad.offsets = PackedFloat32Array([0.0, 0.30, 0.70, 1.0])
	ds_grad.colors = PackedColorArray([Color(1.0, 1.0, 1.0, 0.0), Color(1.0, 1.0, 1.0, 0.44), Color(0.75, 0.75, 0.75, 0.22), Color(0.55, 0.55, 0.55, 0.0)])
	var ds_tex := GradientTexture2D.new()
	ds_tex.width = 64; ds_tex.height = 64
	ds_tex.fill = GradientTexture2D.FILL_RADIAL
	ds_tex.fill_from = Vector2(0.5, 0.5); ds_tex.fill_to = Vector2(0.5, 0.0)
	ds_tex.gradient = ds_grad
	damage_smoke_mat = StandardMaterial3D.new()
	damage_smoke_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	damage_smoke_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	damage_smoke_mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	damage_smoke_mat.albedo_texture = ds_tex
	damage_smoke_mat.albedo_color = Color(0.78, 0.80, 0.84, 0.42)
	ds_mesh.material = damage_smoke_mat
	damage_smoke.draw_pass_1 = ds_mesh
	car_root.add_child(damage_smoke)

	# Compact engine fire/embers when severely damaged (< 32%)
	damage_fire = GPUParticles3D.new()
	damage_fire.name = "UniversalDamageFire"
	damage_fire.position = Vector3(0.0, 0.88, -1.52)
	damage_fire.amount = 22
	damage_fire.lifetime = 0.34
	damage_fire.local_coords = false
	damage_fire.emitting = false
	var df_proc := ParticleProcessMaterial.new()
	df_proc.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	df_proc.emission_box_extents = Vector3(0.22, 0.05, 0.18)
	df_proc.direction = Vector3(0.12, 1.0, 0.05)
	df_proc.spread = 18.0
	df_proc.initial_velocity_min = 0.9
	df_proc.initial_velocity_max = 1.9
	df_proc.gravity = Vector3(0.0, 2.4, 0.0)
	damage_fire.process_material = df_proc
	var df_mesh := QuadMesh.new()
	df_mesh.size = Vector2(0.32, 0.32)
	var df_grad := Gradient.new()
	df_grad.offsets = PackedFloat32Array([0.0, 0.4, 1.0])
	df_grad.colors = PackedColorArray([Color(1.0, 0.92, 0.45, 0.92), Color(1.0, 0.42, 0.08, 0.70), Color(0.5, 0.08, 0.0, 0.0)])
	var df_tex := GradientTexture2D.new()
	df_tex.width = 48; df_tex.height = 48
	df_tex.fill = GradientTexture2D.FILL_RADIAL
	df_tex.fill_from = Vector2(0.5, 0.5); df_tex.fill_to = Vector2(0.5, 0.0)
	df_tex.gradient = df_grad
	damage_fire_mat = StandardMaterial3D.new()
	damage_fire_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	damage_fire_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	damage_fire_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	damage_fire_mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	damage_fire_mat.albedo_texture = df_tex
	df_mesh.material = damage_fire_mat
	damage_fire.draw_pass_1 = df_mesh
	car_root.add_child(damage_fire)

	# Warm earthy dust plumes kicking up behind rear tires when driving on dirt trails / off-road
	offroad_dust = GPUParticles3D.new()
	offroad_dust.name = "OffroadDustPlume"
	offroad_dust.position = Vector3(0.0, 0.22, 1.85)
	offroad_dust.amount = 64
	offroad_dust.lifetime = 0.72
	offroad_dust.local_coords = false
	offroad_dust.emitting = false
	var od_proc := ParticleProcessMaterial.new()
	od_proc.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	od_proc.emission_box_extents = Vector3(1.15, 0.12, 0.35)
	od_proc.direction = Vector3(0.0, 0.42, 0.90)
	od_proc.spread = 28.0
	od_proc.initial_velocity_min = 1.8
	od_proc.initial_velocity_max = 4.2
	od_proc.gravity = Vector3(0.0, -0.6, 0.0)
	od_proc.scale_min = 0.55
	od_proc.scale_max = 1.25
	offroad_dust.process_material = od_proc
	var od_mesh := QuadMesh.new()
	od_mesh.size = Vector2(0.75, 0.75)
	var od_grad := Gradient.new()
	od_grad.offsets = PackedFloat32Array([0.0, 0.3, 1.0])
	od_grad.colors = PackedColorArray([Color(0.56, 0.44, 0.30, 0.0), Color(0.56, 0.44, 0.30, 0.46), Color(0.45, 0.36, 0.25, 0.0)])
	var od_tex := GradientTexture2D.new()
	od_tex.width = 48; od_tex.height = 48
	od_tex.fill = GradientTexture2D.FILL_RADIAL
	od_tex.fill_from = Vector2(0.5, 0.5); od_tex.fill_to = Vector2(0.5, 0.0)
	od_tex.gradient = od_grad
	var od_mat := StandardMaterial3D.new()
	od_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	od_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	od_mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	od_mat.albedo_texture = od_tex
	od_mesh.material = od_mat
	offroad_dust.draw_pass_1 = od_mesh
	car_root.add_child(offroad_dust)

func setup_audio() -> void:
	audio_player=AudioStreamPlayer.new()
	var generator=AudioStreamGenerator.new()
	generator.mix_rate=22050
	generator.buffer_length=0.12
	audio_player.stream=generator
	audio_player.volume_db=-20
	add_child(audio_player)

	# Synthesize punchy metallic crash SFX & heavy explosion boom (zero external assets)
	crash_player = AudioStreamPlayer.new()
	crash_player.stream = _make_crash_wav()
	crash_player.volume_db = -3.0
	add_child(crash_player)

	boom_player = AudioStreamPlayer.new()
	boom_player.stream = _make_boom_wav()
	boom_player.volume_db = 0.0
	add_child(boom_player)

	glass_player = AudioStreamPlayer.new()
	glass_player.stream = _make_glass_wav()
	glass_player.volume_db = -2.0
	add_child(glass_player)

	debris_player = AudioStreamPlayer.new()
	debris_player.stream = _make_debris_wav()
	debris_player.volume_db = -4.0
	add_child(debris_player)

func _make_glass_wav() -> AudioStreamWAV:
	var rate := 22050
	var dur := 0.55
	var samples := int(rate * dur)
	var data := PackedByteArray()
	data.resize(samples * 2)
	var rng := RandomNumberGenerator.new()
	rng.seed = 207
	for i in range(samples):
		var t := float(i) / float(rate)
		var shard1 := sin(TAU * (3600.0 + sin(t * 48.0) * 900.0) * t) * exp(-t * 18.0) * 0.35
		var shard2 := sin(TAU * (6100.0 + cos(t * 73.0) * 1400.0) * t) * exp(-t * 12.0) * 0.25
		var burst := rng.randf_range(-1.0, 1.0) * (exp(-t * 22.0) * 0.55 + exp(-pow((t - 0.14) * 16.0, 2.0)) * 0.32 + exp(-pow((t - 0.26) * 20.0, 2.0)) * 0.18)
		var s := clampf(shard1 + shard2 + burst * 0.65, -0.98, 0.98)
		data.encode_s16(i * 2, int(s * 32767.0))
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = rate
	wav.stereo = false
	wav.data = data
	return wav

func _make_debris_wav() -> AudioStreamWAV:
	var rate := 22050
	var dur := 0.65
	var samples := int(rate * dur)
	var data := PackedByteArray()
	data.resize(samples * 2)
	var rng := RandomNumberGenerator.new()
	rng.seed = 551
	for i in range(samples):
		var t := float(i) / float(rate)
		var clank1 := sin(TAU * 280.0 * t) * exp(-t * 20.0) * 0.55
		var clank2 := sin(TAU * 520.0 * t) * exp(-maxf(0.0, t - 0.16) * 24.0) * (0.45 if t >= 0.16 else 0.0)
		var clank3 := sin(TAU * 360.0 * t) * exp(-maxf(0.0, t - 0.34) * 28.0) * (0.30 if t >= 0.34 else 0.0)
		var scrape := rng.randf_range(-1.0, 1.0) * exp(-t * 8.0) * 0.35
		var s := clampf(clank1 + clank2 + clank3 + scrape, -0.98, 0.98)
		data.encode_s16(i * 2, int(s * 32767.0))
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = rate
	wav.stereo = false
	wav.data = data
	return wav

func play_glass_sfx() -> void:
	if sfx_enabled and glass_player != null:
		glass_player.pitch_scale = randf_range(0.92, 1.12)
		glass_player.play()

func play_debris_sfx() -> void:
	if sfx_enabled and debris_player != null:
		debris_player.pitch_scale = randf_range(0.88, 1.14)
		debris_player.play()

func _make_crash_wav() -> AudioStreamWAV:
	var rate := 22050
	var dur := 0.44
	var samples := int(rate * dur)
	var data := PackedByteArray()
	data.resize(samples * 2)
	var rng := RandomNumberGenerator.new()
	rng.seed = 409
	var lp := 0.0
	for i in range(samples):
		var t := float(i) / float(rate)
		var env := exp(-t * 9.5)
		var sub_env := exp(-t * 14.0)
		var sub := sin(TAU * lerpf(135.0, 42.0, minf(1.0, t * 5.0)) * t) * sub_env * 0.72
		var white := rng.randf_range(-1.0, 1.0)
		lp = lerpf(lp, white, 0.28)
		var crunch := (white - lp * 0.65) * exp(-t * 11.0) * 0.85
		var clang := sin(TAU * 420.0 * t + sin(TAU * 113.0 * t) * 4.0) * exp(-t * 18.0) * 0.28
		var s := clampf((sub + crunch + clang) * (0.45 + 0.55 * env), -0.98, 0.98)
		var v := int(s * 32767.0)
		data.encode_s16(i * 2, v)
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = rate
	wav.stereo = false
	wav.data = data
	return wav

func _make_boom_wav() -> AudioStreamWAV:
	var rate := 22050
	var dur := 1.35
	var samples := int(rate * dur)
	var data := PackedByteArray()
	data.resize(samples * 2)
	var rng := RandomNumberGenerator.new()
	rng.seed = 911
	var lp := 0.0
	for i in range(samples):
		var t := float(i) / float(rate)
		var rumble := sin(TAU * lerpf(92.0, 26.0, minf(1.0, t * 2.5)) * t) * exp(-t * 2.8) * 0.85
		var white := rng.randf_range(-1.0, 1.0)
		lp = lerpf(lp, white, 0.09)
		var roar := lp * exp(-t * 2.1) * 1.15
		var crack := (white - lp) * exp(-t * 7.5) * 0.52
		var s := clampf(rumble + roar + crack, -0.98, 0.98)
		var v := int(s * 32767.0)
		data.encode_s16(i * 2, v)
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = rate
	wav.stereo = false
	wav.data = data
	return wav

func play_crash_sfx(intensity: float) -> void:
	if not sfx_enabled or crash_player == null:
		return
	var norm := clampf(intensity / 18.0, 0.25, 1.0)
	crash_player.volume_db = lerpf(-14.0, 0.0, norm)
	crash_player.pitch_scale = lerpf(1.18, 0.82, norm)
	crash_player.play()

func play_boom_sfx() -> void:
	if not sfx_enabled or boom_player == null:
		return
	boom_player.pitch_scale = 0.95
	boom_player.play()

func update_audio() -> void:
	if not audio_on or audio_playback==null: return
	var count=audio_playback.get_frames_available()
	var frequency=48.0+absf(speed)*3.8
	for i in range(count):
		audio_phase=fposmod(audio_phase+frequency*TAU/22050.0,TAU)
		var value=sin(audio_phase)*0.48+sin(audio_phase*2.0)*0.20+sin(audio_phase*3.0)*0.08
		audio_playback.push_frame(Vector2(value,value))

func _input(event: InputEvent) -> void:
	if event is InputEventMouseButton and (event.button_index == MOUSE_BUTTON_RIGHT or event.button_index == MOUSE_BUTTON_LEFT):
		if event.pressed:
			cam_orbit_dragging = true
			cam_orbit_release_timer = 0.65
		else:
			cam_orbit_dragging = false
			cam_orbit_release_timer = 0.65
	elif event is InputEventMouseMotion and cam_orbit_dragging:
		if on_foot and player_node != null:
			player_node.cam_yaw -= event.relative.x * 0.0055
			player_node.cam_pitch = clampf(player_node.cam_pitch + event.relative.y * 0.004, -0.15, 0.72)
		else:
			cam_orbit_yaw -= event.relative.x * 0.0055
			cam_orbit_pitch = clampf(cam_orbit_pitch + event.relative.y * 0.004, -0.04, 0.72)
			cam_orbit_release_timer = 0.65

func _unhandled_key_input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed or event.echo: return
	match event.keycode:
		KEY_T: rain_target=not rain_target
		KEY_O: cycle=not cycle
		KEY_V:
			cam_mode = (cam_mode + 1) % CAM_NAMES.size()
			cam_orbit_yaw = 0.0
			camera_ready = false
		KEY_N:
			cycle=false
			time_of_day=0.0 if time_of_day>0.25 and time_of_day<0.75 else 0.55
			env_clock=1.0
		KEY_R:
			reset_car_to_road(distance)
			health=100
		KEY_F11:
			var mode=DisplayServer.window_get_mode()
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED if mode==DisplayServer.WINDOW_MODE_FULLSCREEN else DisplayServer.WINDOW_MODE_FULLSCREEN)
		KEY_M:
			audio_on=not audio_on
			if audio_on:
				audio_player.play()
				audio_playback=audio_player.get_stream_playback() as AudioStreamGeneratorPlayback
			else:
				audio_player.stop()
				audio_playback=null
		KEY_P, KEY_ESCAPE:
			toggle_pause()
		KEY_L:
			light_mode = (light_mode + 1) % LIGHT_MODE_NAMES.size()
			update_environment()
		KEY_F, KEY_E:
			toggle_enter_exit_car()
		KEY_G:
			apply_car_preset((current_car_idx + 1) % CAR_PRESETS.size())

func toggle_pause() -> void:
	paused = not paused
	if is_instance_valid(pause_layer):
		pause_layer.visible = paused
	refresh_pause_menu()

func setup_pause_menu() -> void:
	pause_layer = CanvasLayer.new()
	pause_layer.layer = 20
	pause_layer.visible = false
	add_child(pause_layer)

	var backdrop := ColorRect.new()
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	backdrop.color = Color(0.015, 0.025, 0.04, 0.62)
	pause_layer.add_child(backdrop)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	pause_layer.add_child(center)

	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(440, 0)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.045, 0.068, 0.098, 0.94)
	style.border_color = Color(0.32, 0.56, 0.78, 0.55)
	style.set_border_width_all(1)
	style.set_corner_radius_all(14)
	style.content_margin_left = 28
	style.content_margin_right = 28
	style.content_margin_top = 24
	style.content_margin_bottom = 24
	panel.add_theme_stylebox_override("panel", style)
	center.add_child(panel)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 10)
	panel.add_child(vbox)

	var title := Label.new()
	title.text = "PAUSED  —  MOUNTAIN DRIVE"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 22)
	title.modulate = Color(0.75, 0.92, 1.0)
	vbox.add_child(title)

	pause_puddle_label = Label.new()
	pause_puddle_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	pause_puddle_label.add_theme_font_size_override("font_size", 13)
	pause_puddle_label.modulate = Color(0.68, 0.84, 0.96)
	vbox.add_child(pause_puddle_label)

	var resume_btn := _make_pause_button("Resume Driving  (P / Esc)")
	resume_btn.pressed.connect(func(): toggle_pause())
	vbox.add_child(resume_btn)

	pause_car_btn = _make_pause_button("Car: Apex Vision  (G)")
	pause_car_btn.pressed.connect(func():
		apply_car_preset((current_car_idx + 1) % CAR_PRESETS.size())
		refresh_pause_menu()
	)
	vbox.add_child(pause_car_btn)

	var tod_row := HBoxContainer.new()
	tod_row.add_theme_constant_override("separation", 8)
	vbox.add_child(tod_row)
	for pair in [["Day", 0.56], ["Sunset", 0.78], ["Night", 0.04]]:
		var b := _make_pause_button(pair[0])
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var tod_val: float = pair[1]
		b.pressed.connect(func():
			cycle = false
			time_of_day = tod_val
			env_clock = 1.0
			update_environment()
			refresh_pause_menu()
		)
		tod_row.add_child(b)

	pause_rain_btn = _make_pause_button("Rain: ON  (T)")
	pause_rain_btn.pressed.connect(func():
		rain_target = not rain_target
		refresh_pause_menu()
	)
	vbox.add_child(pause_rain_btn)

	pause_cycle_btn = _make_pause_button("Cycle: ON  (C)")
	pause_cycle_btn.pressed.connect(func():
		cycle = not cycle
		refresh_pause_menu()
	)
	vbox.add_child(pause_cycle_btn)

	pause_cam_btn = _make_pause_button("Camera: Chase Far  (V)")
	pause_cam_btn.pressed.connect(func():
		cam_mode = (cam_mode + 1) % CAM_NAMES.size()
		cam_orbit_yaw = 0.0
		camera_ready = false
		refresh_pause_menu()
	)
	vbox.add_child(pause_cam_btn)

	var repair_btn := _make_pause_button("Repair & Respawn  (R)")
	repair_btn.pressed.connect(func():
		reset_car_to_road(distance)
		update_car(0.0)
		update_camera(1.0)
		toggle_pause()
	)
	vbox.add_child(repair_btn)

	pause_audio_btn = _make_pause_button("Audio: OFF  (M)")
	pause_audio_btn.pressed.connect(func():
		audio_on = not audio_on
		if audio_on:
			audio_player.play()
			audio_playback = audio_player.get_stream_playback() as AudioStreamGeneratorPlayback
		else:
			audio_player.stop()
			audio_playback = null
		refresh_pause_menu()
	)
	vbox.add_child(pause_audio_btn)

	var quit_btn := _make_pause_button("Quit Game")
	quit_btn.pressed.connect(func(): get_tree().quit(0))
	vbox.add_child(quit_btn)

func _make_pause_button(label_text: String) -> Button:
	var btn := Button.new()
	btn.text = label_text
	btn.custom_minimum_size = Vector2(0, 36)
	btn.add_theme_font_size_override("font_size", 14)
	var normal := StyleBoxFlat.new()
	normal.bg_color = Color(0.10, 0.16, 0.22, 0.85)
	normal.border_color = Color(0.32, 0.56, 0.78, 0.35)
	normal.set_border_width_all(1)
	normal.set_corner_radius_all(8)
	var hover := normal.duplicate() as StyleBoxFlat
	hover.bg_color = Color(0.18, 0.30, 0.42, 0.95)
	hover.border_color = Color(0.55, 0.82, 1.0, 0.78)
	btn.add_theme_stylebox_override("normal", normal)
	btn.add_theme_stylebox_override("hover", hover)
	btn.add_theme_stylebox_override("pressed", hover)
	return btn

func refresh_pause_menu() -> void:
	if pause_car_btn == null: return
	var preset: Dictionary = CAR_PRESETS[current_car_idx]
	pause_car_btn.text = "Car: %s  (G)" % preset["name"]
	pause_rain_btn.text = "Rain: %s  (T)" % ("ON" if rain_target else "OFF")
	pause_cycle_btn.text = "Day/Night Cycle: %s  (O)" % ("ON" if cycle else "OFF")
	pause_cam_btn.text = "Camera: %s  (V)" % CAM_NAMES[cam_mode]
	pause_audio_btn.text = "Engine Audio: %s  (M)" % ("ON" if audio_on else "OFF")
	var dl := _compute_sun_amount()
	var state_txt := "Filling (Raining)" if rain_target else ("Evaporating Fast (Sun)" if dl > 0.35 else "Evaporating Slowly (Night)")
	pause_puddle_label.text = "Puddles: %d%%  —  %s" % [roundi(puddle_level * 100.0), state_txt]

func apply_car_preset(idx: int) -> void:
	current_car_idx = idx % CAR_PRESETS.size()
	var preset: Dictionary = CAR_PRESETS[current_car_idx]
	var model_path: String = str(preset["model"])

	# Replace ONLY active_car_model so smoke/ember/aero children attached by modules are never deleted!
	if is_instance_valid(car_visual):
		if is_instance_valid(active_car_model):
			active_car_model.queue_free()
			active_car_model = null
		if model_path == "__procedural__":
			var p_root := Node3D.new()
			p_root.name = "BasicProceduralGT"
			var mi := MeshInstance3D.new()
			var pm := StreetLife.create_basic_car_mesh(preset["color"] as Color)
			var pmat := StandardMaterial3D.new()
			pmat.vertex_color_use_as_albedo = true
			pmat.metallic = 0.78
			pmat.roughness = 0.22
			pmat.clearcoat_enabled = true
			pmat.clearcoat = 0.90
			pmat.clearcoat_roughness = 0.08
			pm.surface_set_material(0, pmat)
			mi.mesh = pm
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
			p_root.add_child(mi)
			car_visual.add_child(p_root)
			active_car_model = p_root
			wheel_nodes.clear()
			return
		var packed: PackedScene = car_model_cache.get(model_path, null) as PackedScene
		if packed == null and ResourceLoader.exists(model_path):
			packed = load(model_path) as PackedScene
			car_model_cache[model_path] = packed
		if packed != null:
			var inst := packed.instantiate() as Node3D
			inst.rotation.y = float(preset["rot_y"])
			var sc := float(preset["scale"])
			inst.scale = Vector3.ONE * sc
			# Compute lowest vertex height so tires sit flush on asphalt for every GLB car
			var min_y := 1e9
			var first_m := true
			var stack := [[inst, Transform3D.IDENTITY]]
			while stack.size() > 0:
				var it: Array = stack.pop_back()
				var nd: Node = it[0]
				var xf: Transform3D = it[1]
				var cur: Transform3D = xf * (nd as Node3D).transform if nd is Node3D else xf
				if nd is MeshInstance3D and (nd as MeshInstance3D).mesh != null:
					var b: AABB = cur * (nd as MeshInstance3D).get_aabb()
					min_y = b.position.y if first_m else minf(min_y, b.position.y)
					first_m = false
				for ch in nd.get_children():
					stack.append([ch, cur])
			if not first_m:
				inst.position.y = -min_y - 0.04
			car_visual.add_child(inst)
			active_car_model = inst
			_bind_car_animated_parts(inst, current_car_idx)
			if car_entry != null:
				car_entry.bind_car_model(inst, current_car_idx)
	car_visual_base_y = 0.0
	if is_instance_valid(car_wing_mesh):
		car_wing_mesh.visible = bool(preset["wing"])
	if is_instance_valid(car_splitter_mesh):
		car_splitter_mesh.visible = bool(preset["splitter"])

func reset_car_to_road(target_dist: float) -> void:
	if world == null or world.road.is_empty():
		return
	if car_entry != null and car_entry.is_busy():
		car_entry.cancel()
	on_foot = false
	if player_node != null:
		player_node.deactivate()
	if is_instance_valid(seated_driver):
		seated_driver.visible = true
	distance = target_dist
	lateral = -2.6
	var sample = world.sample_road(distance)
	car_pos = sample.pos + sample.right * lateral + Vector3.UP * 0.10
	var dir: Vector3 = sample.dir
	car_yaw = atan2(-dir.x, -dir.z)
	car_vel = Vector3.ZERO
	car_yaw_rate = 0.0
	speed = 0.0
	lateral_velocity = 0.0
	steering = 0.0
	body_pitch = 0.0
	body_roll = 0.0
	susp_y = 0.0
	susp_vel = 0.0
	car_ground_normal = Vector3.UP
	cam_yaw = car_yaw
	cam_orbit_yaw = 0.0
	cam_orbit_pitch = 0.22
	cam_orbit_dragging = false
	cam_orbit_release_timer = 0.0
	cam_roll = 0.0
	cam_shake = 0.0
	health = 100.0
	part_health = {"front": 100.0, "rear": 100.0, "left": 100.0, "right": 100.0}
	zone_detached = {"front": false, "rear": false, "left": false, "right": false}
	headlight_broken_l = false
	headlight_broken_r = false
	glass_shattered = false
	clear_debris()
	if is_instance_valid(active_car_model):
		var sc: float = float(CAR_PRESETS[current_car_idx]["scale"])
		active_car_model.scale = Vector3.ONE * sc
		active_car_model.rotation.z = 0.0
		active_car_model.rotation.x = 0.0
		for mi in active_car_model.find_children("*", "MeshInstance3D", true, false):
			mi.visible = true
	if is_instance_valid(damage_smoke): damage_smoke.emitting = false
	if is_instance_valid(damage_fire): damage_fire.emitting = false
	destroyed = false
	respawn_timer = 0.0
	blast_time = 0.0
	if is_instance_valid(destroy_banner): destroy_banner.visible = false
	if is_instance_valid(blast_fireball): blast_fireball.visible = false
	if is_instance_valid(blast_ring): blast_ring.visible = false
	if is_instance_valid(blast_light): blast_light.light_energy = 0.0
	if is_instance_valid(car_visual): car_visual.visible = true
	camera_ready = false

func clear_debris() -> void:
	for b in debris_bodies:
		if is_instance_valid(b):
			b.queue_free()
	debris_bodies.clear()

func spawn_debris_piece(world_pos: Vector3, size: Vector3, color: Color, impulse: Vector3) -> void:
	var rb := RigidBody3D.new()
	rb.collision_layer = 4
	rb.collision_mask = 1
	rb.mass = 18.0
	var cs := CollisionShape3D.new()
	var bx := BoxShape3D.new()
	bx.size = size
	cs.shape = bx
	rb.add_child(cs)
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.metallic = 0.55
	mat.roughness = 0.36
	bm.material = mat
	mi.mesh = bm
	rb.add_child(mi)
	add_child(rb)
	rb.global_position = world_pos
	rb.rotation = Vector3(randf_range(0, TAU), randf_range(0, TAU), randf_range(0, TAU))
	rb.linear_velocity = impulse
	rb.angular_velocity = Vector3(randf_range(-9, 9), randf_range(-9, 9), randf_range(-9, 9))
	debris_bodies.append(rb)
	while debris_bodies.size() > 24:
		var old := debris_bodies.pop_front() as RigidBody3D
		if is_instance_valid(old):
			old.queue_free()

func spawn_detached_real_mesh(src_mi: MeshInstance3D, impulse: Vector3) -> void:
	if src_mi == null or not is_instance_valid(src_mi) or src_mi.mesh == null:
		return
	var rb := RigidBody3D.new()
	rb.collision_layer = 4
	rb.collision_mask = 1
	rb.mass = 20.0
	var aabb: AABB = src_mi.get_aabb()
	var sc: Vector3 = src_mi.global_transform.basis.get_scale()
	var box_sz := Vector3(maxf(0.18, aabb.size.x * absf(sc.x)), maxf(0.08, aabb.size.y * absf(sc.y)), maxf(0.18, aabb.size.z * absf(sc.z)))
	var cs := CollisionShape3D.new()
	var bx := BoxShape3D.new()
	bx.size = box_sz
	cs.shape = bx
	cs.position = aabb.get_center() * sc
	rb.add_child(cs)
	var clone := MeshInstance3D.new()
	clone.mesh = src_mi.mesh
	clone.scale = sc
	for s in range(src_mi.mesh.get_surface_count()):
		var ov := src_mi.get_surface_override_material(s)
		if ov != null:
			clone.set_surface_override_material(s, ov)
	rb.add_child(clone)
	add_child(rb)
	rb.global_position = src_mi.global_position
	rb.global_basis = src_mi.global_basis.orthonormalized()
	rb.linear_velocity = impulse
	rb.angular_velocity = Vector3(randf_range(-7.5, 7.5), randf_range(-7.5, 7.5), randf_range(-7.5, 7.5))
	debris_bodies.append(rb)
	while debris_bodies.size() > 28:
		var old := debris_bodies.pop_front() as RigidBody3D
		if is_instance_valid(old):
			old.queue_free()

func _mesh_matches_zone(mesh_name: String, zone: String) -> bool:
	var nm := mesh_name.to_lower()
	match zone:
		"front":
			return nm.contains("hood") or nm.contains("bonnet") or nm.contains("splitter") or nm.contains("canard") or nm.contains("front_grille") or nm.contains("headlight")
		"rear":
			return nm.contains("wing") or nm.contains("spoiler") or nm.contains("boot") or nm.contains("deck_cover") or nm.contains("diffuser") or nm.contains("exhaust") or nm.contains("rearpanel") or nm.contains("rear_hatch") or nm.contains("license")
		"left":
			return nm.contains("doorl") or nm.contains("door_l") or nm.contains("l_door") or nm.contains("mirror_l") or nm.contains("l_mirror") or nm.contains("lmirror") or nm.contains("glass_door_l")
		"right":
			return nm.contains("doorr") or nm.contains("door_r") or nm.contains("r_door") or nm.contains("mirror_r") or nm.contains("r_mirror") or nm.contains("rmirror") or nm.contains("glass_door_r")
	return false

func _detach_zone_meshes(zone: String, eject_vel: Vector3) -> int:
	if not is_instance_valid(active_car_model):
		return 0
	var detached_count := 0
	var spawned := 0
	for n_var in active_car_model.find_children("*", "MeshInstance3D", true, false):
		var mi := n_var as MeshInstance3D
		if mi == null or not mi.visible or not _mesh_matches_zone(mi.name, zone):
			continue
		# Hide the REAL mesh on the car body so it is visibly GONE (no duplicate attached part!)
		if spawned < 4:
			spawn_detached_real_mesh(mi, eject_vel + Vector3(randf_range(-2.2, 2.2), randf_range(1.0, 3.2), randf_range(-2.2, 2.2)))
			spawned += 1
		mi.visible = false
		detached_count += 1
	return detached_count

func _shatter_car_glass() -> void:
	if glass_shattered:
		return
	glass_shattered = true
	if is_instance_valid(glass_burst):
		glass_burst.restart()
		glass_burst.emitting = true
	play_glass_sfx()
	if is_instance_valid(active_car_model):
		for mi in active_car_model.find_children("*", "MeshInstance3D", true, false):
			var nm := mi.name.to_lower()
			if nm.contains("glass") or nm.contains("windshield") or nm.contains("window"):
				mi.visible = false

func trigger_explosion() -> void:
	if destroyed:
		return
	destroyed = true
	respawn_timer = 2.8
	blast_time = 0.0
	health = 0.0
	cam_shake = 1.0
	var blast_vel := car_vel
	car_vel = Vector3.ZERO
	speed = 0.0
	if is_instance_valid(destroy_banner): destroy_banner.visible = true
	if is_instance_valid(car_visual): car_visual.visible = false
	if is_instance_valid(damage_smoke): damage_smoke.emitting = true
	if is_instance_valid(damage_fire): damage_fire.emitting = true
	if is_instance_valid(glass_burst):
		glass_burst.restart()
		glass_burst.emitting = true
	if is_instance_valid(blast_fireball):
		blast_fireball.visible = true
		blast_fireball.scale = Vector3.ONE * 0.5
	if is_instance_valid(blast_ring):
		blast_ring.visible = true
		blast_ring.scale = Vector3.ONE * 0.5
	if is_instance_valid(blast_smoke):
		blast_smoke.restart()
		blast_smoke.emitting = true
	if is_instance_valid(impact_sparks):
		impact_sparks.global_position = car_pos + Vector3.UP * 0.65
		impact_sparks.restart()
		impact_sparks.emitting = true
	# Break active car into 16 tumbling Jolt physics wreckage pieces!
	var paint: Color = CAR_PRESETS[current_car_idx]["color"]
	var pieces := [
		[Vector3(1.5, 0.08, 1.3), paint],        # Hood
		[Vector3(1.5, 0.08, 1.4), paint],        # Roof
		[Vector3(0.12, 0.65, 1.3), paint],       # Left Door
		[Vector3(0.12, 0.65, 1.3), paint],       # Right Door
		[Vector3(1.85, 0.07, 0.35), Color(0.08, 0.08, 0.09)], # Wing
		[Vector3(1.85, 0.25, 0.45), paint],      # Front Bumper
		[Vector3(1.85, 0.28, 0.45), Color(0.12, 0.12, 0.14)], # Rear Diffuser
		[Vector3(0.45, 0.72, 0.72), Color(0.1, 0.1, 0.11)],   # Wheel 1
		[Vector3(0.45, 0.72, 0.72), Color(0.1, 0.1, 0.11)],   # Wheel 2
		[Vector3(0.45, 0.72, 0.72), Color(0.1, 0.1, 0.11)],   # Wheel 3
		[Vector3(0.45, 0.72, 0.72), Color(0.1, 0.1, 0.11)],   # Wheel 4
		[Vector3(0.6, 0.12, 0.5), Color(0.18, 0.16, 0.14)],   # Engine shard
		[Vector3(0.5, 0.08, 0.9), paint],        # Fender L
		[Vector3(0.5, 0.08, 0.9), paint],        # Fender R
		[Vector3(0.35, 0.18, 0.35), Color(0.22, 0.20, 0.18)], # Scrap 1
		[Vector3(0.42, 0.10, 0.62), Color(0.15, 0.15, 0.16)], # Scrap 2
	]
	for p_info in pieces:
		var offset := Vector3(randf_range(-0.9, 0.9), randf_range(0.35, 1.25), randf_range(-1.8, 1.8))
		var imp := blast_vel * 0.45 + Vector3(randf_range(-11.0, 11.0), randf_range(6.5, 15.0), randf_range(-11.0, 11.0))
		spawn_debris_piece(car_pos + offset, p_info[0], p_info[1], imp)
	play_boom_sfx()
	play_glass_sfx()

func apply_directional_damage(hit_world_pos: Vector3, amount: float) -> void:
	if destroyed or amount <= 0.0:
		return
	health = maxf(0.0, health - amount)
	var local_hit := car_root.global_transform.affine_inverse() * hit_world_pos
	var zone := "front"
	if absf(local_hit.z) >= absf(local_hit.x) * 1.15:
		zone = "front" if local_hit.z < 0.0 else "rear"
	else:
		zone = "left" if local_hit.x < 0.0 else "right"
	part_health[zone] = maxf(0.0, float(part_health[zone]) - amount * 1.85)
	var zhp: float = float(part_health[zone])
	cam_shake = clampf(cam_shake + amount * 0.045, 0.0, 0.85)
	if is_instance_valid(impact_sparks):
		impact_sparks.global_position = hit_world_pos
		impact_sparks.restart()
		impact_sparks.emitting = true
	play_crash_sfx(amount)

	# Localized visual crumple deformation on the active car model
	if is_instance_valid(active_car_model):
		var sc: float = float(CAR_PRESETS[current_car_idx]["scale"])
		var front_crumple := (100.0 - float(part_health["front"])) / 100.0
		var side_crumple := (100.0 - minf(float(part_health["left"]), float(part_health["right"]))) / 100.0
		active_car_model.scale = Vector3(sc * (1.0 - side_crumple * 0.08), sc, sc * (1.0 - front_crumple * 0.09))

	# Front impact can knock out left/right headlights permanently until repaired!
	if zone == "front" and zhp < 50.0 and (not headlight_broken_l or not headlight_broken_r):
		var roll := randf()
		if not headlight_broken_l and (roll < 0.55 or zhp < 22.0):
			headlight_broken_l = true
			play_glass_sfx()
		elif not headlight_broken_r and (roll >= 0.35 or zhp < 22.0):
			headlight_broken_r = true
			play_glass_sfx()

	# Critical hit DETACHES the actual GLB meshes (hood / wing / door / mirror) from the car body!
	if zhp < 45.0 and not bool(zone_detached[zone]):
		zone_detached[zone] = true
		var eject := car_vel * 0.55 + Vector3(randf_range(-4.5, 4.5), randf_range(3.8, 7.5), randf_range(-4.5, 4.5))
		var removed_real := _detach_zone_meshes(zone, eject)
		if removed_real == 0:
			var paint: Color = CAR_PRESETS[current_car_idx]["color"]
			var part_sz := Vector3(1.4, 0.08, 1.1) if zone == "front" else (Vector3(1.8, 0.08, 0.35) if zone == "rear" else Vector3(0.12, 0.62, 1.25))
			spawn_debris_piece(hit_world_pos + Vector3.UP * 0.35, part_sz, paint, eject)
		play_debris_sfx()

	if health < 55.0:
		_shatter_car_glass()

	if health <= 0.0:
		trigger_explosion()

func sample_road_surface_jolt(pos: Vector3, fallback_pos: Vector3) -> Dictionary:
	if is_inside_tree() and get_world_3d() != null:
		var space := get_world_3d().direct_space_state
		if space != null:
			var from_p := Vector3(pos.x, fallback_pos.y + 4.5, pos.z)
			var to_p := Vector3(pos.x, fallback_pos.y - 4.5, pos.z)
			var query := PhysicsRayQueryParameters3D.create(from_p, to_p)
			query.collide_with_areas = false
			query.collide_with_bodies = true
			var hit := space.intersect_ray(query)
			if not hit.is_empty():
				return {"hit": true, "y": float(hit.position.y), "normal": (hit.normal as Vector3).normalized()}
	return {"hit": false, "y": fallback_pos.y + 0.04, "normal": Vector3.UP}

func _compute_sun_amount() -> float:
	var elevation=sin((time_of_day-0.25)*TAU)
	return clampf((elevation+0.12)/1.12,0.0,1.0)

func _sync_ctx() -> void:
	var daylight := _compute_sun_amount()
	ctx["main"] = self
	ctx["world"] = world
	ctx["world_env"] = world_env
	ctx["environment"] = environment
	ctx["sun"] = sun
	ctx["sky_material"] = sky_material
	ctx["camera"] = camera
	ctx["car_root"] = car_root
	ctx["car_visual"] = car_visual
	ctx["hud_layer"] = hud_layer
	ctx["rain"] = rain
	ctx["speed"] = speed
	ctx["distance"] = distance
	ctx["lateral"] = lateral
	ctx["steering"] = steering
	ctx["throttle"] = throttle
	ctx["brake"] = brake_input
	ctx["drift"] = drift_active
	ctx["health"] = minf(health, float(part_health["front"])) if not destroyed else 0.0
	ctx["weather"] = weather
	ctx["puddle_level"] = puddle_level
	ctx["rain_target"] = rain_target
	ctx["time_of_day"] = time_of_day
	ctx["sun_amount"] = daylight
	ctx["daylight"] = daylight
	ctx["elapsed"] = elapsed
	ctx["paused"] = paused

func _setup_post_process_order() -> void:
	# Place each hint_screen_texture CanvasLayer on its own ordered layer with BackBufferCopy
	# so God Rays -> Heat Haze -> Motion Blur chain cleanly without overwriting one another.
	var layer_order := {
		"VolumetricGodRaysLayer": 1,
		"HeatHazeLayer": 2,
		"MotionBlurLayer": 3,
	}
	for layer_name in layer_order.keys():
		var cl := get_node_or_null(layer_name) as CanvasLayer
		if cl == null:
			continue
		cl.layer = int(layer_order[layer_name])
		if layer_name != "VolumetricGodRaysLayer" and cl.get_node_or_null("ChainBackBufferCopy") == null:
			var bbc := BackBufferCopy.new()
			bbc.name = "ChainBackBufferCopy"
			bbc.copy_mode = BackBufferCopy.COPY_MODE_VIEWPORT
			cl.add_child(bbc)
			cl.move_child(bbc, 0)

func setup_features() -> void:
	modules.clear()
	ctx = {
		"in_puddle": false,
	}
	_sync_ctx()
	var active_names: Array[String] = []
	for script_res in FEATURE_SCRIPTS:
		if script_res == null:
			continue
		var mod = script_res.new()
		if mod == null or not mod.has_method("init"):
			continue
		mod.init(ctx)
		modules.append(mod)
		var mod_name := str(mod.get("MODULE_NAME"))
		if not mod_name.is_empty():
			active_names.append(mod_name)
	_setup_post_process_order()
	print("[MountainDrive] Active modules (%d): [%s]" % [active_names.size(), ", ".join(active_names)])

func update_features(dt: float) -> void:
	_sync_ctx()
	for mod in modules:
		if mod != null and mod.has_method("update"):
			mod.update(ctx, dt)
	# Hide inactive BackBufferCopy CanvasLayers completely so unused full-screen copies are skipped!
	for pair in [["VolumetricGodRaysLayer", "GodRaysOverlay"], ["HeatHazeLayer", "HeatHazeRect"], ["MotionBlurLayer", "MotionBlurOverlay"]]:
		var cl := get_node_or_null(pair[0]) as CanvasLayer
		if cl != null:
			var rect := cl.get_node_or_null(pair[1]) as Control
			cl.visible = (rect != null and rect.visible)

func _exit_tree() -> void:
	for mod in modules:
		if mod != null and mod.has_method("dispose"):
			mod.dispose()
	modules.clear()

func setup_lens_rain_refraction() -> void:
	# Removed upward-scrolling camera-lens rain droplets per user feedback.
	if lens_rain_layer != null and is_instance_valid(lens_rain_layer):
		lens_rain_layer.queue_free()
		lens_rain_layer = null
	lens_rain_mat = null

func _physics_process(dt:float) -> void:
	if world==null or world.road.is_empty(): return
	if not paused:
		elapsed+=dt
		if world != null:
			world.tick_ripples(dt)
		if splash_fx != null:
			splash_fx.tick(dt, _compute_sun_amount())
		if boids_flock != null:
			boids_flock.tick(dt, car_pos)
		if street_life != null:
			var dl_sl := _compute_sun_amount()
			var nf_sl := 0.0 if light_mode == 2 else (1.0 if light_mode == 1 else smoothstep(0.32, 0.06, dl_sl))
			street_life.tick(dt, nf_sl)
		if lens_rain_mat != null:
			lens_rain_mat.set_shader_parameter("rain_amount", clampf(weather * 0.85, 0.0, 0.85))
			lens_rain_mat.set_shader_parameter("speed_norm", clampf(absf(speed) / 38.0, 0.0, 1.0))
			if lens_rain_layer != null:
				lens_rain_layer.visible = weather > 0.06
		if car_entry != null and car_entry.is_busy():
			_entry_cam_state = car_entry.tick(dt)
			if bool(_entry_cam_state.get("active", false)):
				var blend := float(_entry_cam_state.get("cam_blend", 0.0))
				var side_p: Vector3 = _entry_cam_state.get("cam_pos", camera.global_position)
				var side_l: Vector3 = _entry_cam_state.get("cam_look", car_pos + Vector3.UP)
				camera.global_position = camera.global_position.lerp(side_p, minf(1.0, dt * 8.0 * maxf(0.25, blend)))
				camera.look_at(side_l, Vector3.UP)
				camera.fov = lerpf(camera.fov, 60.0, minf(1.0, dt * 6.0))
			update_features(dt)
			return
		if on_foot and player_node != null:
			if cycle:
				time_of_day=fposmod(time_of_day+dt/240.0,1.0)
				weather_clock+=dt
				if weather_clock>22:
					weather_clock=0
					rain_target=not rain_target
			weather=move_toward(weather,1.0 if rain_target else 0.0,dt*0.22)
			var cur_dl_f := _compute_sun_amount()
			if weather > 0.12 or rain_target:
				puddle_level = minf(1.0, puddle_level + dt * (0.08 + weather * 0.10))
			else:
				puddle_level = maxf(0.0, puddle_level - dt * lerpf(0.0085, 0.085, cur_dl_f))
			player_node.step_on_foot(dt, world, car_pos, weather, puddle_level, cur_dl_f)
			# GTA over-the-shoulder 3rd-person camera (locked canonical FOV tiers + breath bob + turn lean!)
			var p_yaw: float = player_node.cam_yaw
			var p_pitch: float = player_node.cam_pitch
			var p_fwd := Vector3(-sin(p_yaw), 0.0, -cos(p_yaw))
			var p_right := Vector3(cos(p_yaw), 0.0, -sin(p_yaw))
			var p_spd := Vector2(player_node.velocity.x, player_node.velocity.z).length()
			var breath_amp := lerpf(0.008, 0.045, clampf(1.0 - float(player_node.stamina) / 100.0, 0.0, 1.0))
			var breath_bob := sin(float(player_node.breath_phase)) * breath_amp
			var cam_dist := lerpf(3.4, 4.1, clampf(p_spd / 8.2, 0.0, 1.0))
			var cam_t := player_node.global_position + Vector3.UP * (1.58 + p_pitch * 2.1 + breath_bob) - p_fwd * cam_dist + p_right * 0.56
			camera.global_position = camera.global_position.lerp(cam_t, minf(1.0, dt * 8.5))
			camera.look_at(player_node.global_position + Vector3.UP * (1.28 - float(player_node.crouch_blend) * 0.35) + p_fwd * 1.5, Vector3.UP)
			camera.rotate_object_local(Vector3.BACK, float(player_node.turn_lean) * 0.16)
			var target_p_fov := 61.5 if float(player_node.crouch_blend) > 0.3 else (72.5 if p_spd > 5.5 else 64.0)
			camera.fov = lerpf(camera.fov, target_p_fov, minf(1.0, dt * 6.5))
			if rain != null: rain.global_position = camera.global_position + p_fwd * 5.0
			env_clock += dt
			if env_clock > 0.25:
				env_clock = 0
				update_environment()
			update_features(dt)
			return
		if destroyed:
			blast_time += dt
			respawn_timer -= dt
			cam_shake = maxf(0.0, cam_shake - dt * 0.55)
			if is_instance_valid(blast_fireball) and blast_fireball_mat != null:
				var fb_t := clampf(blast_time / 1.15, 0.0, 1.0)
				blast_fireball.scale = Vector3.ONE * lerpf(0.9, 2.8, sqrt(fb_t))
				blast_fireball_mat.albedo_color = Color(1.0, lerpf(0.95, 0.42, fb_t), lerpf(0.75, 0.15, fb_t), (1.0 - fb_t) * 0.92)
			if is_instance_valid(blast_ring) and blast_ring_mat != null:
				var rg_t := clampf(blast_time / 0.95, 0.0, 1.0)
				blast_ring.scale = Vector3(lerpf(1.2, 9.5, rg_t), 1.0, lerpf(1.2, 9.5, rg_t))
				blast_ring_mat.albedo_color = Color(1.0, 0.82, 0.48, (1.0 - rg_t) * 0.72)
			if is_instance_valid(blast_light):
				blast_light.light_energy = maxf(0.0, 18.0 * (1.0 - blast_time / 1.1))
			update_camera(dt)
			if respawn_timer <= 0.0 and not playtest_active:
				reset_car_to_road(distance)
				update_car(dt)
				update_camera(1.0)
			update_environment()
			update_features(dt)
			return
		var gas=1.0 if Input.is_physical_key_pressed(KEY_W) or Input.is_key_pressed(KEY_UP) else 0.0
		var brake=1.0 if Input.is_physical_key_pressed(KEY_S) or Input.is_key_pressed(KEY_DOWN) else 0.0
		var steer_in=(1.0 if Input.is_physical_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT) else 0.0)-(1.0 if Input.is_physical_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT) else 0.0)
		var drift=playtest_drift_override or Input.is_key_pressed(KEY_SPACE)
		cam_look_back = Input.is_physical_key_pressed(KEY_B)
		throttle=1.0 if playtest_speed_override>=0.0 else gas
		brake_input=brake
		drift_active=drift

		# Side-damage steering pull bias (damaged left pulls left, damaged right pulls right)
		var dmg_pull: float = ((100.0 - float(part_health["right"])) - (100.0 - float(part_health["left"]))) * 0.0028

		# Forza Horizon-style progressive speed-sensitive steering (left=+1 in Godot yaw, right=-1)
		var raw_steer: float = (playtest_steer_override if playtest_speed_override >= 0.0 else steer_in) + dmg_pull
		raw_steer = clampf(raw_steer, -1.0, 1.0)
		var steer_rate := 10.5 if absf(raw_steer) < 0.01 else 6.8
		steering = lerpf(steering, raw_steer, minf(1.0, dt * steer_rate))

		var fwd_dir := Vector3(-sin(car_yaw), 0.0, -cos(car_yaw))
		var right_dir := Vector3(cos(car_yaw), 0.0, -sin(car_yaw))
		var fwd_speed := car_vel.dot(fwd_dir)
		var lat_speed := car_vel.dot(right_dir)

		var prev_fwd := fwd_speed
		var prev_lat := lat_speed

		var preset: Dictionary = CAR_PRESETS[current_car_idx]
		var health_factor := lerpf(0.45, 1.0, clampf(health / 100.0, 0.0, 1.0))
		var wet_grip := lerpf(1.0, 0.78, puddle_level) * surface_grip_mult

		if playtest_speed_override >= 0.0:
			fwd_speed = playtest_speed_override
			if drift:
				lat_speed = lerpf(lat_speed, raw_steer * 4.2, minf(1.0, dt * 4.5))
		else:
			if gas > 0.0:
				var top_spd: float = float(preset["top_spd"]) * health_factor
				var accel_curve: float = lerpf(float(preset["accel"]), 4.8, clampf(maxf(0.0, fwd_speed) / top_spd, 0.0, 1.0)) * health_factor
				fwd_speed += accel_curve * dt
			if brake > 0.0:
				if fwd_speed > 1.2:
					fwd_speed = maxf(0.0, fwd_speed - 31.0 * wet_grip * dt)
				else:
					fwd_speed = maxf(-16.0, fwd_speed - 11.5 * dt)
			if gas == 0.0 and brake == 0.0:
				fwd_speed *= exp(-0.55 * dt)
			# REAL gravitational slope force: climbing uphill resists you, descending pulls you faster!
			var slope_sin: float = clampf(-car_ground_normal.dot(fwd_dir), -0.65, 0.65)
			fwd_speed += -9.81 * slope_sin * 1.45 * dt
			# Aerodynamic drag
			fwd_speed -= fwd_speed * absf(fwd_speed) * 0.0014 * dt
			if drift:
				fwd_speed *= exp(-0.36 * dt)

		# Speed-sensitive steering curvature + Forza counter-steer stability assist
		var abs_fwd := absf(fwd_speed)
		var steer_dir := 1.0 if fwd_speed >= -0.2 else -1.0
		var speed_sens := lerpf(1.0, 0.42, clampf(abs_fwd / 58.0, 0.0, 1.0))
		var max_yaw_rate := (2.65 if drift else 1.85) * speed_sens * (0.85 if abs_fwd > 2.0 else 1.0)
		var low_speed_ramp := clampf(abs_fwd / 5.2, 0.0, 1.0)
		var target_yaw_rate: float = -steering * max_yaw_rate * low_speed_ramp * steer_dir
		if drift and abs_fwd > 6.0:
			# Kick tail out smoothly when handbraking into a corner
			target_yaw_rate *= 1.28
			lat_speed += steering * abs_fwd * 0.045 * dt * 10.0
		# Subtle Forza counter-steer damping so drifts remain fun & catchable
		var slip_angle := atan2(lat_speed, maxf(abs_fwd, 1.0))
		var assist_damp := 7.2 if not drift else 3.2
		car_yaw_rate = lerpf(car_yaw_rate, target_yaw_rate, minf(1.0, dt * (assist_damp + absf(slip_angle) * 2.0)))
		car_yaw = wrapf(car_yaw + car_yaw_rate * dt, -PI, PI)

		# Recompute frame after yaw step and apply lateral tire grip
		fwd_dir = Vector3(-sin(car_yaw), 0.0, -cos(car_yaw))
		right_dir = Vector3(cos(car_yaw), 0.0, -sin(car_yaw))
		var lateral_grip: float = (2.15 if drift else float(preset["grip"])) * wet_grip
		lat_speed *= exp(-lateral_grip * dt)
		lat_speed = clampf(lat_speed, -18.0, 18.0)

		car_vel = fwd_dir * fwd_speed + right_dir * lat_speed
		car_pos += car_vel * dt

		# Ground strictly on the EXACT rendered road mesh using Jolt vertical raycast (fixes sinking/popping!)
		wall_damage_cooldown = maxf(0.0, wall_damage_cooldown - dt)
		var near = world.find_closest_road(car_pos)
		distance = near.dist
		lateral = near.lateral
		var rg_sample: Dictionary = world.road_graph.sample_road_height(car_pos) if world.road_graph != null else {"hit": false}
		var on_town_road: bool = bool(rg_sample.get("hit", false))
		var road_right: Vector3 = near.right
		var road_dir: Vector3 = near.dir
		var on_offroad_zone: bool = on_town_road or world._is_near_offroad(car_pos.x, car_pos.z, 7.5) or absf(lateral) > 7.8 or world._is_near_trailhead(car_pos, 10.5)
		var wall_limit := 5.15
		if absf(lateral) > wall_limit and not on_offroad_zone:
			var side_sign := signf(lateral)
			var excess := absf(lateral) - wall_limit
			var hit_world_pos: Vector3 = near.pos + road_right * (side_sign * 5.95) + Vector3.UP * 0.55
			# Subtract ONLY the exact perpendicular penetration so car NEVER teleports forward/backward
			car_pos.x -= road_right.x * (side_sign * (excess + 0.02))
			car_pos.z -= road_right.z * (side_sign * (excess + 0.02))
			lateral = side_sign * (wall_limit - 0.02)
			# Choose slide tangent matching the car's current travel direction (works forwards & backwards!)
			var slide_dir := road_dir if fwd_dir.dot(road_dir) >= 0.0 else -road_dir
			var into_wall := car_vel.dot(road_right) * side_sign
			var along_speed := car_vel.dot(slide_dir)
			# Kill outward velocity into the fence while preserving smooth glide along the road
			if into_wall > 0.0:
				car_vel = slide_dir * along_speed - road_right * (side_sign * minf(into_wall * 0.25, 1.5))
				if into_wall > 1.5:
					car_vel *= 0.96
					if wall_damage_cooldown <= 0.0:
						apply_directional_damage(hit_world_pos, clampf(into_wall * 1.15, 2.0, 26.0))
						wall_damage_cooldown = 0.35
			# Gently steer nose back parallel to the guardrail (no snapping back & forth)
			var wall_yaw := atan2(-slide_dir.x, -slide_dir.z)
			car_yaw = lerp_angle(car_yaw, wall_yaw, minf(1.0, dt * 6.0))
			car_yaw_rate = lerpf(car_yaw_rate, 0.0, minf(1.0, dt * 8.0))
		# Surface & World Zone detection (Mountain Highway / Off-Road Trail / Water Ford / Town / Downtown)
		var sinfo: Dictionary = world.get_surface_info(car_pos, lateral)
		surface_name = str(sinfo["name"])
		surface_id = str(sinfo.get("id", "asphalt"))
		surface_grip_mult = float(sinfo["grip"])
		surface_bump_mult = float(sinfo["bump"])
		current_zone_name = str(world.get_current_zone(car_pos, lateral))

		# Shared ring-buffer ripples + MultiMesh droplet arc splash + tire track Decals
		var water_d: float = float(world.get_water_depth_at(car_pos))
		var in_puddle_now: bool = (water_d > 0.02) or ((surface_id == "asphalt") and puddle_level > 0.18 and bool(world.is_point_in_puddle(car_pos.x, car_pos.z)))
		_car_ripple_timer -= dt
		if in_puddle_now and absf(fwd_speed) > 1.2 and _car_ripple_timer <= 0.0:
			_car_ripple_timer = 0.11 if water_d > 0.15 else 0.18
			var wf := Vector3(-sin(car_yaw), 0.0, -cos(car_yaw))
			var wr := Vector3(cos(car_yaw), 0.0, -sin(car_yaw))
			var wake_mode := water_d > 0.34
			var intensity := clampf(absf(fwd_speed) / 18.0, 0.25, 1.35) * maxf(puddle_level, 0.85 if water_d > 0.02 else 0.0)
			for side_s in [-0.95, 0.95]:
				var w_pos: Vector3 = car_pos + wr * float(side_s) - wf * 1.15
				world.add_ripple(w_pos, intensity * (1.1 if wake_mode else 0.85))
				if splash_fx != null:
					splash_fx.emit_splash(w_pos, wf, intensity, wake_mode, 6 if wake_mode else 3)
		_tire_track_timer -= dt
		if bool(sinfo.get("tire_tracks", false)) and absf(fwd_speed) > 1.8 and _tire_track_timer <= 0.0 and decal_pool != null:
			_tire_track_timer = 0.16
			var wr_t := Vector3(cos(car_yaw), 0.0, -sin(car_yaw))
			decal_pool.stamp_tire_track(car_pos - wr_t * 0.92, car_yaw, surface_id)
			decal_pool.stamp_tire_track(car_pos + wr_t * 0.92, car_yaw, surface_id)

		# Solid building collisions in Town/Midtown/Downtown (car bounces & slides with damage, NEVER passes through!)
		var b_hit: Dictionary = world.check_building_collision(car_pos.x, car_pos.z, 1.35)
		if bool(b_hit["hit"]):
			var bn: Vector3 = b_hit["normal"]
			var b_pen: float = float(b_hit["penetration"])
			car_pos.x += bn.x * b_pen
			car_pos.z += bn.z * b_pen
			var b_impact := -car_vel.dot(bn)
			if b_impact > 0.3:
				car_vel += bn * (b_impact * 1.42)
				car_vel *= 0.72
				if wall_damage_cooldown <= 0.0:
					apply_directional_damage(car_pos - bn * 1.0 + Vector3.UP * 0.6, clampf(b_impact * 2.0, 3.0, 36.0))
					wall_damage_cooldown = 0.32

		# Solid outer world boundary (prevents driving off the terrain edge into the void!)
		var clamped_p: Vector3 = world.clamp_to_world_bounds(car_pos, 32.0)
		if clamped_p.x != car_pos.x:
			car_pos.x = clamped_p.x
			car_vel.x = -car_vel.x * 0.35
		if clamped_p.z != car_pos.z:
			car_pos.z = clamped_p.z
			car_vel.z = -car_vel.z * 0.35

		# Real solid tree-trunk collision (car can NO LONGER pass through trees!)
		var tree_hit: Dictionary = world.check_tree_collision(car_pos.x, car_pos.z, 1.18)
		if bool(tree_hit["hit"]):
			var tn: Vector3 = tree_hit["normal"]
			var pen: float = float(tree_hit["penetration"])
			car_pos.x += tn.x * (pen + 0.08)
			car_pos.z += tn.z * (pen + 0.08)
			var impact_n := -car_vel.dot(tn)
			if impact_n > 0.4:
				car_vel += tn * (impact_n * 1.48)
				car_vel *= 0.68
				if wall_damage_cooldown <= 0.0:
					var hit_p := Vector3(float(tree_hit["pos"].x), car_pos.y + 0.55, float(tree_hit["pos"].z))
					apply_directional_damage(hit_p, clampf(impact_n * 2.1, 4.0, 38.0))
					wall_damage_cooldown = 0.35
		if is_instance_valid(offroad_dust):
			offroad_dust.emitting = (surface_id != "asphalt" and surface_id != "concrete" and surface_id != "water") and absf(speed) > 3.5 and (not destroyed)
		var target_ground_y: float = 0.0
		var target_normal := Vector3.UP
		if on_town_road:
			target_ground_y = float(rg_sample.get("y", car_pos.y)) + 0.08
			target_normal = Vector3.UP
		elif surface_id == "asphalt":
			var surf := sample_road_surface_jolt(car_pos, near.pos)
			target_ground_y = float(surf["y"]) + 0.06
			target_normal = surf["normal"] as Vector3
		else:
			target_ground_y = float(world.ground_height(car_pos.x, car_pos.z)) + (0.11 if surface_name == "Dirt Trail" else 0.08)
			target_normal = world.ground_normal_at(car_pos.x, car_pos.z)
		car_pos.y = lerpf(car_pos.y, target_ground_y, minf(1.0, dt * 24.0)) if absf(car_pos.y - target_ground_y) < 1.8 else target_ground_y
		car_ground_normal = car_ground_normal.lerp(target_normal, minf(1.0, dt * 12.0)).normalized()
		cam_shake = maxf(0.0, cam_shake - dt * 2.4)

		speed = car_vel.length() * (1.0 if fwd_speed >= -0.2 else -1.0)
		lateral_velocity = lat_speed

		# 7-speed automatic transmission & RPM simulation
		var kmh := absf(fwd_speed) * 3.6
		if fwd_speed < -0.5:
			current_gear = 0 # R
			current_rpm = lerpf(1100.0, 6200.0, clampf(kmh / 55.0, 0.0, 1.0))
		else:
			var gear_tops := [0.0, 48.0, 82.0, 118.0, 155.0, 192.0, 224.0, 260.0]
			var g := 1
			for gi in range(1, gear_tops.size()):
				if kmh <= gear_tops[gi]:
					g = gi
					break
				g = gi
			current_gear = g
			var g_low: float = gear_tops[g - 1]
			var g_high: float = gear_tops[g]
			var ratio := clampf((kmh - g_low * 0.72) / maxf(g_high - g_low * 0.72, 1.0), 0.0, 1.0)
			current_rpm = lerpf(current_rpm, lerpf(1200.0 if kmh < 2.0 else 2800.0, 7400.0, ratio), minf(1.0, dt * 10.0))

		# Independent 4-corner spring-damper suspension (FL, FR, RL, RR) working on ALL vehicles!
		var corner_offsets := [Vector3(-0.95, 0.0, -1.35), Vector3(0.95, 0.0, -1.35), Vector3(-0.95, 0.0, 1.35), Vector3(0.95, 0.0, 1.35)]
		var spd_bump_scale := surface_bump_mult * clampf(abs_fwd / 14.0, 0.0, 1.35)
		for ci in range(4):
			var c_world: Vector3 = car_pos + car_root.global_transform.basis * corner_offsets[ci]
			var target_c: float = world.sample_road_bump(c_world.x, c_world.z) * spd_bump_scale * 2.1
			var spring_f := (target_c - susp_corners[ci]) * 110.0
			susp_corner_vels[ci] += spring_f * dt
			susp_corner_vels[ci] *= exp(-11.5 * dt)
			susp_corners[ci] = clampf(susp_corners[ci] + susp_corner_vels[ci] * dt, -0.055, 0.075)
		var front_avg := (susp_corners[0] + susp_corners[1]) * 0.5
		var rear_avg := (susp_corners[2] + susp_corners[3]) * 0.5
		var left_avg := (susp_corners[0] + susp_corners[2]) * 0.5
		var right_avg := (susp_corners[1] + susp_corners[3]) * 0.5
		susp_y = (front_avg + rear_avg) * 0.5
		var susp_pitch := clampf((front_avg - rear_avg) * 0.52, -0.05, 0.05)
		var susp_roll := clampf((left_avg - right_avg) * 0.62, -0.06, 0.06)

		# Real weight transfer (squat / dive / body roll) layered with 4-corner suspension
		var long_acc := clampf((fwd_speed - prev_fwd) / maxf(dt, 0.001), -28.0, 28.0)
		var lat_acc := clampf(car_yaw_rate * fwd_speed + (lat_speed - prev_lat) / maxf(dt, 0.001) * 0.25, -24.0, 24.0)
		var target_pitch := clampf(long_acc * 0.0022, -0.048, 0.042) + susp_pitch
		var target_roll := clampf(lat_acc * 0.0038, -0.068, 0.068) + susp_roll
		body_pitch = lerpf(body_pitch, target_pitch, minf(1.0, dt * 8.5))
		body_roll = lerpf(body_roll, target_roll, minf(1.0, dt * 9.5))

		wheel_spin_angle = wrapf(wheel_spin_angle - (fwd_speed / 0.36) * dt, -TAU, TAU)

		if cycle:
			time_of_day=fposmod(time_of_day+dt/240.0,1.0)
			weather_clock+=dt
			if weather_clock>22:
				weather_clock=0
				rain_target=not rain_target
		weather=move_toward(weather,1.0 if rain_target else 0.0,dt*0.22)
		# Physical puddle evaporation: fills when raining, dries fast under sun, very slowly at night!
		var cur_dl := _compute_sun_amount()
		if weather > 0.12 or rain_target:
			puddle_level = minf(1.0, puddle_level + dt * (0.08 + weather * 0.10))
		else:
			var evap_rate := lerpf(0.0085, 0.085, cur_dl) # ~10x faster under midday sun than at night
			puddle_level = maxf(0.0, puddle_level - dt * evap_rate)
		update_car(dt)
		update_camera(dt)
	env_clock+=dt
	if env_clock>0.25:
		env_clock=0
		update_environment()
	update_features(dt)

func _bind_car_animated_parts(inst: Node3D, preset_idx: int) -> void:
	wheel_nodes.clear()
	steer_knuckle_nodes.clear()
	steering_wheel_node = null
	_wheel_spin_axis = Vector3.RIGHT
	if inst == null or not is_instance_valid(inst):
		return
	match preset_idx:
		0: # CarConcept.glb (Apex Vision)
			for wn in ["WheelFrontL", "WheelFrontR", "WheelRearL", "WheelRearR"]:
				var w := inst.find_child(wn, true, false) as Node3D
				if w != null: wheel_nodes.append(w)
			steering_wheel_node = inst.find_child("InteriorSteeringCylinder", true, false) as Node3D
		1: # spectral_gt_rs_game_ready.glb (front +X, wheels around Z)
			_wheel_spin_axis = Vector3.BACK
			steering_wheel_node = inst.find_child("STEERING_INPUT_CTRL", true, false) as Node3D
		2: # supercar_mid_engine.glb (steer knuckles + wheel hubs + steering wheel!)
			for sn in ["steer_FL", "steer_FR"]:
				var s_node := inst.find_child(sn, true, false) as Node3D
				if s_node != null: steer_knuckle_nodes.append(s_node)
			for wn in ["wheel_FL", "wheel_FR", "wheel_RL", "wheel_RR"]:
				var w := inst.find_child(wn, true, false) as Node3D
				if w != null: wheel_nodes.append(w)
			steering_wheel_node = inst.find_child("steering_wheel", true, false) as Node3D
	if steering_wheel_node != null:
		steering_wheel_rest_rot = steering_wheel_node.rotation
	print("[CarAnim] Preset %d -> wheels=%d knuckles=%d steering_wheel=%s" % [preset_idx, wheel_nodes.size(), steer_knuckle_nodes.size(), str(steering_wheel_node != null)])

func update_car(_dt:float) -> void:
	if world == null or world.road.is_empty():
		return
	var fwd := Vector3(-sin(car_yaw), 0.0, -cos(car_yaw))
	var up_n := car_ground_normal if car_ground_normal.length_squared() > 0.5 else Vector3.UP
	var right_n := fwd.cross(up_n).normalized()
	if right_n.length_squared() < 0.01:
		right_n = Vector3.RIGHT
	var forward_n := up_n.cross(right_n).normalized()
	car_root.global_position = car_pos
	car_root.basis = Basis(right_n, up_n, -forward_n)
	var tilt_bias: float = ((100.0 - float(part_health["left"])) - (100.0 - float(part_health["right"]))) * 0.00055
	car_visual.position.y = car_visual_base_y + susp_y
	car_visual.rotation = Vector3(body_pitch, 0.0, body_roll + tilt_bias)
	# Dedicated front steer knuckles (supercar_mid_engine.glb)
	for sk in steer_knuckle_nodes:
		if is_instance_valid(sk):
			sk.rotation.y = -steering * 0.42
	for i in range(wheel_nodes.size()):
		var w := wheel_nodes[i]
		if not is_instance_valid(w):
			continue
		if steer_knuckle_nodes.is_empty():
			var is_front := i < 2
			var steer_y: float = -steering * 0.42 if is_front else 0.0
			w.rotation = Vector3(wheel_spin_angle if _wheel_spin_axis == Vector3.RIGHT else 0.0, steer_y, wheel_spin_angle if _wheel_spin_axis == Vector3.BACK else 0.0)
		else:
			w.rotation.x = wheel_spin_angle
	# Real steering wheel rotation synced to player steering input!
	if steering_wheel_node != null and is_instance_valid(steering_wheel_node):
		steering_wheel_node.rotation = steering_wheel_rest_rot + Vector3(0.0, 0.0, steering * 1.45)

func update_camera(dt:float) -> void:
	if world == null or world.road.is_empty():
		return
	var abs_spd := absf(speed)
	var fwd := Vector3(-sin(car_yaw), 0.0, -cos(car_yaw))
	var vel_dir := car_vel.normalized() if car_vel.length_squared() > 9.0 else fwd
	var look_yaw := car_yaw
	if speed > 3.0 and (cam_mode == 0 or cam_mode == 1):
		var vel_yaw := atan2(-vel_dir.x, -vel_dir.z)
		look_yaw = lerp_angle(car_yaw, vel_yaw, 0.42 if drift_active else 0.28)
	cam_yaw = lerp_angle(cam_yaw, look_yaw, minf(1.0, dt * (6.2 if cam_mode == 0 else 8.5)))

	# Forza Horizon auto-return: mouse drag orbits freely; releasing smoothly springs back behind the car
	if not cam_orbit_dragging:
		if cam_orbit_release_timer > 0.0:
			cam_orbit_release_timer = maxf(0.0, cam_orbit_release_timer - dt)
		elif cam_mode != 4:
			cam_orbit_yaw = lerp_angle(cam_orbit_yaw, 0.0, minf(1.0, dt * 5.2))
			cam_orbit_pitch = lerpf(cam_orbit_pitch, 0.22, minf(1.0, dt * 5.2))

	var effective_yaw := cam_yaw + cam_orbit_yaw
	var cam_fwd := Vector3(-sin(effective_yaw), 0.0, -cos(effective_yaw))
	var back_flip := -1.0 if cam_look_back else 1.0
	var target_pos := car_pos
	var look_at_pos := car_pos + fwd * 8.0 + Vector3.UP * 1.15
	var target_fov := 68.0
	var target_roll := 0.0
	var orbit_lift := (cam_orbit_pitch - 0.22) * 4.2

	match cam_mode:
		0: # Chase Far (Forza Horizon signature dynamic chase + mouse orbit auto-return)
			var dist_back := 6.75 + clampf(abs_spd * 0.024, 0.0, 1.6)
			target_pos = car_pos - cam_fwd * (dist_back * back_flip) + Vector3.UP * maxf(0.85, 2.38 + orbit_lift)
			look_at_pos = car_pos + cam_fwd * (6.2 * back_flip * (1.0 - minf(1.0, absf(cam_orbit_yaw)))) + Vector3.UP * 1.15
			target_fov = 65.0 + clampf(abs_spd * 0.22, 0.0, 14.0)
			target_roll = -body_roll * 0.28
		1: # Chase Near (tight aggressive chase)
			var dist_back := 5.7 + clampf(abs_spd * 0.018, 0.0, 1.1)
			target_pos = car_pos - cam_fwd * (dist_back * back_flip) + Vector3.UP * maxf(0.75, 2.02 + orbit_lift * 0.8)
			look_at_pos = car_pos + cam_fwd * (7.5 * back_flip * (1.0 - minf(1.0, absf(cam_orbit_yaw)))) + Vector3.UP * 1.05
			target_fov = 70.0 + clampf(abs_spd * 0.24, 0.0, 14.0)
			target_roll = -body_roll * 0.36
		2: # Hood / Bonnet camera
			target_pos = car_root.global_position + fwd * 0.85 + Vector3.UP * 1.16
			look_at_pos = target_pos + fwd * (18.0 * back_flip) + Vector3.UP * -0.05
			target_fov = 74.0 + clampf(abs_spd * 0.16, 0.0, 10.0)
			target_roll = body_roll * 0.45
		3: # Bumper camera (ultra low speed feel)
			target_pos = car_root.global_position + fwd * 2.05 + Vector3.UP * 0.56
			look_at_pos = target_pos + fwd * (18.0 * back_flip)
			target_fov = 78.0 + clampf(abs_spd * 0.18, 0.0, 12.0)
			target_roll = body_roll * 0.25
		4: # Orbit / Cinematic hero camera
			if not cam_orbit_dragging:
				cam_orbit_yaw = wrapf(cam_orbit_yaw + dt * 0.32, -PI, PI)
			var total_yaw := car_yaw + cam_orbit_yaw
			var orbit_r := 7.8
			var cp := cos(cam_orbit_pitch)
			target_pos = car_pos + Vector3(sin(total_yaw) * cp, sin(cam_orbit_pitch) + 0.18, cos(total_yaw) * cp) * orbit_r
			look_at_pos = car_pos + Vector3.UP * 0.85
			target_fov = 62.0

	# Chase camera collision avoidance against Layer 16 skyscrapers & town buildings
	if is_inside_tree() and get_world_3d() != null and (cam_mode == 0 or cam_mode == 1 or cam_mode == 4):
		var sp := get_world_3d().direct_space_state
		if sp != null:
			var rq := PhysicsRayQueryParameters3D.create(car_pos + Vector3.UP * 1.35, target_pos, 16)
			var r_hit := sp.intersect_ray(rq)
			if not r_hit.is_empty():
				var hp: Vector3 = r_hit.position
				var pull_dir := ((car_pos + Vector3.UP * 1.35) - hp).normalized()
				target_pos = hp + pull_dir * 0.65

	if not camera_ready or cam_mode == 2 or cam_mode == 3 or cam_orbit_dragging:
		camera.global_position = target_pos
		camera_ready = true
	else:
		camera.global_position = camera.global_position.lerp(target_pos, minf(1.0, dt * (9.5 if cam_mode == 1 else 7.2)))
	if cam_shake > 0.005:
		camera.global_position += Vector3(sin(elapsed * 53.0), cos(elapsed * 61.0), sin(elapsed * 47.0)) * cam_shake * 0.28
	camera.look_at(look_at_pos, Vector3.UP)
	cam_roll = lerpf(cam_roll, target_roll, minf(1.0, dt * 6.5))
	camera.rotate_object_local(Vector3.BACK, cam_roll)
	camera.fov = lerpf(camera.fov, target_fov, minf(1.0, dt * 6.0))
	if rain!=null: rain.global_position=camera.global_position+fwd*5.0

func update_environment() -> void:
	# Full 24h orbital movement for Sun and opposite Moon across the sky dome
	var angle: float = (time_of_day - 0.25) * TAU
	var sun_elev: float = sin(angle)
	var sun_az: float = cos(angle)
	current_sun_dir = Vector3(sun_az * 0.62, sun_elev, -0.78).normalized()
	current_moon_dir = -current_sun_dir
	var daylight: float = clampf((sun_elev + 0.12) / 1.12, 0.0, 1.0)
	var is_day: bool = daylight > 0.14
	var active_dir: Vector3 = current_sun_dir if is_day else current_moon_dir

	# DirectionalLight3D tracks the Sun by day AND flips to track the Moon by night!
	if is_instance_valid(sun):
		sun.look_at_from_position(active_dir * 80.0, Vector3.ZERO, Vector3.UP)
	var rain_sun_atten: float = lerpf(1.0, 0.34, weather)
	var rain_moon_atten: float = lerpf(1.0, 0.38, weather)
	var sun_energy: float = 2.75 * rain_sun_atten
	var moon_energy: float = 0.62 * rain_moon_atten
	sun.light_energy = lerpf(moon_energy, sun_energy, daylight)
	var moon_col := Color(0.55, 0.72, 1.0)
	var golden_col := Color(1.0, 0.68, 0.38)
	var noon_col := Color(1.0, 0.96, 0.90)
	var day_col := golden_col.lerp(noon_col, clampf(daylight * 1.45, 0.0, 1.0))
	sun.light_color = moon_col.lerp(day_col, clampf(daylight * 2.1, 0.0, 1.0))

	environment.ambient_light_energy = lerpf(0.38 * lerpf(1.0, 0.62, weather), 0.88 * lerpf(1.0, 0.52, weather), daylight)
	environment.fog_light_color = Color(0.055, 0.088, 0.155).lerp(Color(0.58, 0.68, 0.78).lerp(Color(0.34, 0.38, 0.44), weather * 0.75), daylight)
	environment.fog_density = 0.00105 + weather * 0.00075

	sky_material.set_shader_parameter("daylight", daylight)
	sky_material.set_shader_parameter("rain", weather)
	sky_material.set_shader_parameter("time_sec", elapsed)
	sky_material.set_shader_parameter("sun_dir", current_sun_dir)
	sky_material.set_shader_parameter("moon_dir", current_moon_dir)

	if world!=null and world.road_mat!=null:
		world.road_mat.set_shader_parameter("wetness", maxf(weather, puddle_level * 0.85))
		world.terrain_mat.set_shader_parameter("wetness", maxf(weather, puddle_level * 0.5))
		world.water_mat.set_shader_parameter("wetness", puddle_level)
	if rain!=null:
		rain.emitting=weather>0.04
		rain.amount_ratio=maxf(0.01,weather)
	if rain_mat!=null:
		rain_mat.albedo_color=Color(0.76,0.85,0.95,lerpf(0.18,0.28,daylight))

	# Universal damage smoke & engine fire (kept translucent & compact so road stays visible at speed!)
	if is_instance_valid(damage_smoke):
		var worst_hp := minf(health, float(part_health["front"]))
		damage_smoke.emitting = worst_hp < 78.0 or destroyed
		if damage_smoke.emitting and damage_smoke_mat != null:
			var sev := clampf((78.0 - worst_hp) / 78.0, 0.0, 1.0)
			var speed_fade := lerpf(1.0, 0.55, clampf(absf(speed) / 30.0, 0.0, 1.0))
			damage_smoke_mat.albedo_color = Color(0.84, 0.88, 0.92, 0.34 * speed_fade).lerp(Color(0.14, 0.14, 0.16, 0.46 * speed_fade), sev)
	if is_instance_valid(damage_fire):
		damage_fire.emitting = (minf(health, float(part_health["front"])) < 32.0) or destroyed

	# Headlight mode L key (AUTO / ON / OFF) + improved throw + front-damage failure!
	var auto_lights: float = smoothstep(0.32, 0.06, daylight)
	var night_lights: float = 0.0 if light_mode == 2 else (1.0 if light_mode == 1 else auto_lights)
	if world != null and world.town_generator != null:
		world.town_generator.update_lighting(daylight, maxf(weather, puddle_level * 0.65), night_lights)
	var front_hp: float = float(part_health["front"]) / 100.0
	var rear_hp: float = float(part_health["rear"]) / 100.0
	var front_flicker: float = 1.0 if front_hp > 0.65 else (1.0 if fposmod(elapsed * 9.0, 1.0) >= 0.35 else 0.30) * maxf(0.22, front_hp)
	var rear_flicker: float = 1.0 if rear_hp > 0.65 else (1.0 if fposmod(elapsed * 11.0, 1.0) >= 0.30 else 0.25) * maxf(0.22, rear_hp)
	var lights_on := 0.0 if destroyed else 1.0
	var l_ok := 0.0 if headlight_broken_l else 1.0
	var r_ok := 0.0 if headlight_broken_r else 1.0
	if headlight_l!=null: headlight_l.light_energy=night_lights*72.0*front_flicker*lights_on*l_ok
	if headlight_r!=null: headlight_r.light_energy=night_lights*72.0*front_flicker*lights_on*r_ok
	if headlight_fill!=null: headlight_fill.light_energy=night_lights*26.0*front_flicker*lights_on*maxf(l_ok, r_ok)
	if taillight_glow!=null: taillight_glow.light_energy=night_lights*1.15*rear_flicker*lights_on
	if headlight_fx.size() >= 2:
		if is_instance_valid(headlight_fx[0]):
			headlight_fx[0].visible = (night_lights > 0.25) and (not destroyed) and (not headlight_broken_l) and (front_flicker > 0.25)
		if is_instance_valid(headlight_fx[1]):
			headlight_fx[1].visible = (night_lights > 0.25) and (not destroyed) and (not headlight_broken_r) and (front_flicker > 0.25)

func _process(_dt:float) -> void:
	if hud==null: return
	var gear_str := "R" if current_gear == 0 else ("N" if absf(speed) < 0.25 else str(current_gear))
	if on_foot and player_node != null:
		hud.text="ON FOOT   |   Stamina %d%%   |   HP %d%%   |   Wet %d%%   |   Dirt %d%%   |   %d FPS" % [roundi(player_node.stamina), roundi(player_node.player_health), roundi(player_node.wet_level * 100.0), roundi(player_node.dirt_level * 100.0), Engine.get_frames_per_second()]
	else:
		hud.text="%3d KM/H   |   G%s  %d RPM   |   Condition %d%%   |   %d FPS" % [roundi(absf(speed)*3.6),gear_str,roundi(current_rpm),roundi(health),Engine.get_frames_per_second()]
	var hours=int(time_of_day*24.0)
	var minutes=int(fmod(time_of_day*1440.0,60.0))
	var car_name: String = str(CAR_PRESETS[current_car_idx]["name"])
	var phase_suffix := ("  [%s]" % car_entry.get_phase_label()) if (car_entry != null and car_entry.is_busy()) else ""
	status.text="%02d:%02d   •   %s   •   %s   •   %s%s   •   Lights: %s   •   Rain %s (%d%%)   •   %s" % [hours,minutes,current_zone_name,car_name,surface_name,phase_suffix,LIGHT_MODE_NAMES[light_mode],"ON" if rain_target else "OFF",roundi(puddle_level * 100.0),CAM_NAMES[cam_mode]]
	if prompt_label != null:
		if on_foot and player_node != null and player_node.global_position.distance_to(car_pos) <= 4.2:
			prompt_label.text = "Press F to Enter %s" % str(CAR_PRESETS[current_car_idx]["name"])
			prompt_label.visible = true
		else:
			prompt_label.visible = false
	if paused:
		refresh_pause_menu()
	if part_label != null:
		part_label.text="Zones  F:%d%%  B:%d%%  L:%d%%  R:%d%%" % [roundi(float(part_health["front"])), roundi(float(part_health["rear"])), roundi(float(part_health["left"])), roundi(float(part_health["right"]))]
		var min_zone := minf(minf(float(part_health["front"]), float(part_health["rear"])), minf(float(part_health["left"]), float(part_health["right"])))
		part_label.modulate = Color(0.72,0.95,0.72) if min_zone > 65.0 else (Color(1.0,0.85,0.35) if min_zone > 30.0 else Color(1.0,0.36,0.28))
	update_audio()

func _wait_frames(count: int) -> void:
	for _i in range(count):
		await get_tree().process_frame

func _capture_viewport(res_path: String) -> void:
	if DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
	var tex := get_viewport().get_texture()
	if tex == null:
		push_warning("[Playtest] Null viewport texture for %s" % res_path)
		return
	var img := tex.get_image()
	if img == null or img.is_empty():
		push_warning("[Playtest] Empty viewport image for %s" % res_path)
		return
	var abs_path := ProjectSettings.globalize_path(res_path)
	var err := img.save_png(abs_path)
	if err == OK:
		print("[Playtest] Saved %s (%dx%d)" % [abs_path, img.get_width(), img.get_height()])
	else:
		push_warning("[Playtest] Failed to save %s (err=%d)" % [abs_path, err])

func _run_playtest() -> void:
	playtest_active = true
	cycle = false
	paused = false
	lateral = -2.6
	time_of_day = 0.64
	weather = 0.25
	rain_target = false
	env_clock = 1.0
	update_environment()
	print("[Playtest] Starting automated capture sequence...")
	await _wait_frames(75)
	await _capture_viewport("res://../godot-final-day.png")
	# High-speed damp drift shot showcasing tire smoke, exhaust heat haze, wet puddles, and subtle motion blur
	# Reset cleanly so driving shot showcases drift + puddle spray without hitting guardrail
	reset_car_to_road(distance)
	playtest_speed_override = 26.0
	playtest_steer_override = 0.0
	playtest_drift_override = true
	speed = 26.0
	car_vel = Vector3(-sin(car_yaw), 0.0, -cos(car_yaw)) * 26.0
	throttle = 1.0
	weather = 0.35
	rain_target = true
	env_clock = 1.0
	update_environment()
	await _wait_frames(32)
	await _capture_viewport("res://../godot-final-driving.png")
	# Moonlit rainy night shot showcasing twin headlights, volumetric cones, glowing taillights, and fine rain streaks
	playtest_drift_override = false
	playtest_steer_override = 0.0
	playtest_speed_override = 20.0
	reset_car_to_road(distance)
	speed = 20.0
	car_vel = Vector3(-sin(car_yaw), 0.0, -cos(car_yaw)) * 20.0
	weather = 0.55
	rain_target = true
	time_of_day = 0.04
	env_clock = 1.0
	update_environment()
	update_features(0.016)
	await _wait_frames(24)
	await _capture_viewport("res://../godot-final-night.png")
	# Capture explosion blast state + destroyed banner
	trigger_explosion()
	await _wait_frames(10)
	await _capture_viewport("res://../godot-final-blast.png")
	# Capture Spectral GT RS & Mid-Engine Supercar (verify orientation & ground contact!)
	reset_car_to_road(distance)
	apply_car_preset(1)
	puddle_level = 0.85
	rain_target = false
	weather = 0.0
	time_of_day = 0.58
	env_clock = 1.0
	update_environment()
	update_features(0.016)
	await _wait_frames(12)
	await _capture_viewport("res://../godot-car-spectral.png")
	apply_car_preset(2)
	await _wait_frames(12)
	await _capture_viewport("res://../godot-car-supercar.png")
	toggle_pause()
	await _wait_frames(8)
	await _capture_viewport("res://../godot-final-pause.png")
	toggle_pause()
	# Capture GTA-style on-foot playable character standing beside the Mid-Engine Supercar!
	toggle_enter_exit_car()
	await _wait_frames(18)
	await _capture_viewport("res://../godot-final-onfoot.png")
	toggle_enter_exit_car()
	# === Agent 1 & Agent 2 Integration Tests (On-Foot + In-Vehicle) ===
	if car_entry != null and car_entry.is_busy():
		car_entry.cancel()
	on_foot = false
	if player_node != null:
		player_node.deactivate()
	if is_instance_valid(seated_driver):
		seated_driver.visible = true
	var rg_segs: int = world.road_graph.segments.size() if world.road_graph != null else 0
	var bldg_cnt: int = world.town_generator.building_boxes.size() if world.town_generator != null else 0
	var st_mud = SurfaceType.get_preset("mud")
	var st_rock = SurfaceType.get_preset("rock")
	print("[IntegrationTest] RoadGraph segments=%d | TownGenerator buildings=%d | Mud grip=%.2f | Rock grip=%.2f | FordDepth=%.2fm" % [
		rg_segs, bldg_cnt, st_mud.grip_coeff, st_rock.grip_coeff, world.ford_depth_m
	])

	# 1) Test Water Ford Crossing: ring-buffer ripples + MultiMesh droplet arc splash + wake mode
	car_pos = world.ford_pos
	car_pos.y = float(world.ground_height(car_pos.x, car_pos.z)) + 0.16
	car_vel = Vector3.ZERO
	car_yaw = -PI * 0.5
	speed = 4.2
	playtest_speed_override = 0.0
	puddle_level = 0.90
	time_of_day = 0.56
	weather = 0.20
	rain_target = false
	env_clock = 1.0
	update_environment()
	update_car(0.016)
	camera_ready = false
	update_camera(1.0)
	for _f in range(12):
		car_pos = world.ford_pos
		car_pos.y = float(world.ground_height(car_pos.x, car_pos.z)) + 0.16
		world.add_ripple(car_pos + Vector3(randf_range(-1.4, 1.4), 0.0, randf_range(-1.4, 1.4)), 1.3)
		if splash_fx != null:
			splash_fx.emit_splash(car_pos, Vector3(1, 0, 0), 1.15, true, 8)
		await get_tree().process_frame
	print("[IntegrationTest] Ford zone=%s | surface=%s | water_depth=%.2fm" % [current_zone_name, surface_name, world.get_water_depth_at(car_pos)])
	await _capture_viewport("res://../godot-ford-splash.png")

	# 2) Test Exit Ramp Approach & Outskirts Transition + Downtown Skyscrapers (Day)
	playtest_speed_override = 0.0
	speed = 0.0
	car_vel = Vector3.ZERO
	if world.road_graph != null and world.road_graph.ramp_points.size() >= 3:
		# Capture driving down the Exit Ramp into Town Outskirts (thinned forest -> small pitched-roof houses!)
		var rp: Vector3 = world.road_graph.ramp_points[1]
		var rp_next: Vector3 = world.road_graph.ramp_points[3]
		var rdir := (rp_next - rp).normalized()
		car_pos = rp + Vector3.UP * 0.16
		car_yaw = atan2(-rdir.x, -rdir.z)
		current_zone_name = str(world.get_current_zone(car_pos, 99.0))
		time_of_day = 0.58
		weather = 0.0
		rain_target = false
		env_clock = 1.0
		update_environment()
		update_car(0.016)
		camera_ready = false
		update_camera(1.0)
		await _wait_frames(14)
		await _capture_viewport("res://../godot-ramp-approach.png")
	if world.road_graph != null and world.road_graph.intersections.size() > 6:
		var dt_pt: Vector3 = world.road_graph.town_center
		car_pos = dt_pt + Vector3(0.0, 0.18, 0.0)
		car_yaw = -PI * 0.5
		current_zone_name = str(world.get_current_zone(car_pos, 99.0))
		var b_chk: Dictionary = world.check_building_collision(world.town_generator.building_boxes[0].get_center().x, world.town_generator.building_boxes[0].get_center().z, 1.0) if world.town_generator != null and not world.town_generator.building_boxes.is_empty() else {"hit": false}
		var bnd_chk: Vector3 = world.clamp_to_world_bounds(Vector3(9999.0, 0.0, -9999.0), 32.0)
		print("[BoundaryTest] BuildingCollision=%s | WorldBoundsClamped=(%.0f, %.0f)" % [str(bool(b_chk["hit"])), bnd_chk.x, bnd_chk.z])
	time_of_day = 0.58
	weather = 0.0
	rain_target = false
	env_clock = 1.0
	update_environment()
	update_car(0.016)
	camera_ready = false
	update_camera(1.0)
	await _wait_frames(18)
	print("[IntegrationTest] TownDay zone=%s | car_pos=%s" % [current_zone_name, str(car_pos)])
	await _capture_viewport("res://../godot-town-day.png")

	# 3) Test Downtown Skyscrapers (Night) — Emissive Window Grid + Streetlights AUTO
	time_of_day = 0.04
	weather = 0.35
	rain_target = true
	env_clock = 1.0
	update_environment()
	await _wait_frames(18)
	await _capture_viewport("res://../godot-town-night.png")

	# 4) Test Explicit Door Entry/Exit Phase State Machine & Side-Door Camera Framing
	time_of_day = 0.58
	weather = 0.0
	rain_target = false
	env_clock = 1.0
	update_environment()
	reset_car_to_road(0.0)
	update_car(0.016)
	camera_ready = false
	update_camera(1.0)
	await _wait_frames(6)
	if car_entry != null:
		if is_instance_valid(seated_driver):
			seated_driver.visible = false
		car_entry.start_exit(car_pos, car_yaw)
		await _wait_frames(6)
		print("[IntegrationTest] DoorExit phase=%s | busy=%s | cam_blend=%.2f" % [car_entry.get_phase_label(), str(car_entry.is_busy()), car_entry.camera_blend_weight])
		await _capture_viewport("res://../godot-door-entry.png")
		for _w in range(90):
			if not car_entry.is_busy():
				break
			await get_tree().process_frame
		# Test on-foot movement, surface drag, Decal footprints & water ford ripple
		if player_node != null and on_foot:
			player_node.global_position = world.ford_pos + Vector3(0.0, 0.25, 0.0)
			world.add_ripple(player_node.global_position, 0.85)
			if decal_pool != null:
				decal_pool.stamp_footprint(world.ford_pos + Vector3(12.0, 0.0, 0.0), 0.0, true, "mud")
			print("[IntegrationTest] OnFoot OK | stamina=%.0f | on_foot=%s" % [player_node.stamina, str(on_foot)])
			on_foot = false
			player_node.deactivate()

	reset_car_to_road(0.0)
	playtest_speed_override = -1.0
	playtest_steer_override = 0.0
	playtest_drift_override = false
	playtest_active = false
	print("[Playtest] Done.")
	get_tree().quit(0)
