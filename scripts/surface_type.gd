class_name SurfaceType
extends Resource
## Defines physical, visual, and audio properties for terrain/road surfaces.
## Used by both ShapeCastWheel (vehicle) and PlayerCharacter (on-foot).

@export var id: String = "asphalt"
@export var display_name: String = "Asphalt"
@export var grip_coeff: float = 1.0
@export var rolling_resistance: float = 0.015
@export var bump_mult: float = 1.0
@export var foot_drag: float = 1.0
@export var dust_color: Color = Color(0.55, 0.45, 0.32, 0.38)
@export var leaves_footprints: bool = false
@export var leaves_tire_tracks: bool = false
@export var is_water: bool = false

static var _cache: Dictionary = {}

static func get_preset(surface_id: String) -> Resource:
	var key := surface_id.to_lower()
	if _cache.has(key):
		return _cache[key] as Resource
	var self_script := load("res://scripts/surface_type.gd") as GDScript
	var st = self_script.new()
	match key:
		"mud":
			st.id = "mud"
			st.display_name = "Mud"
			st.grip_coeff = 0.45
			st.rolling_resistance = 0.085
			st.bump_mult = 2.8
			st.foot_drag = 0.72
			st.dust_color = Color(0.28, 0.20, 0.12, 0.48)
			st.leaves_footprints = true
			st.leaves_tire_tracks = true
		"rock":
			st.id = "rock"
			st.display_name = "Rock"
			st.grip_coeff = 1.40
			st.rolling_resistance = 0.025
			st.bump_mult = 3.2
			st.foot_drag = 0.95
			st.dust_color = Color(0.58, 0.56, 0.54, 0.30)
			st.leaves_footprints = false
			st.leaves_tire_tracks = false
		"sand":
			st.id = "sand"
			st.display_name = "Sand"
			st.grip_coeff = 0.52
			st.rolling_resistance = 0.095
			st.bump_mult = 2.2
			st.foot_drag = 0.78
			st.dust_color = Color(0.76, 0.66, 0.46, 0.40)
			st.leaves_footprints = true
			st.leaves_tire_tracks = true
		"dirt", "dirt trail", "off-road":
			st.id = "dirt"
			st.display_name = "Dirt Trail"
			st.grip_coeff = 0.78
			st.rolling_resistance = 0.042
			st.bump_mult = 2.4
			st.foot_drag = 0.88
			st.dust_color = Color(0.56, 0.44, 0.30, 0.38)
			st.leaves_footprints = true
			st.leaves_tire_tracks = true
		"water", "ford":
			st.id = "water"
			st.display_name = "Water Ford"
			st.grip_coeff = 0.62
			st.rolling_resistance = 0.072
			st.bump_mult = 1.6
			st.foot_drag = 0.68
			st.dust_color = Color(0.72, 0.84, 0.95, 0.42)
			st.leaves_footprints = false
			st.leaves_tire_tracks = false
			st.is_water = true
		"concrete", "sidewalk":
			st.id = "concrete"
			st.display_name = "Concrete"
			st.grip_coeff = 0.96
			st.rolling_resistance = 0.018
			st.bump_mult = 0.8
			st.foot_drag = 1.00
			st.dust_color = Color(0.68, 0.68, 0.68, 0.20)
			st.leaves_footprints = false
			st.leaves_tire_tracks = false
		_:
			st.id = "asphalt"
			st.display_name = "Asphalt"
			st.grip_coeff = 1.00
			st.rolling_resistance = 0.015
			st.bump_mult = 1.0
			st.foot_drag = 1.00
			st.dust_color = Color(0.42, 0.42, 0.44, 0.22)
			st.leaves_footprints = false
			st.leaves_tire_tracks = false
	_cache[key] = st
	return st
