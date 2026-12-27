extends RefCounted

const MODULE_NAME := "parallax_occlusion"
const TITLE := "Parallax Occlusion Mapping (Road Depth)"

const SHADER_PATH := "res://shaders/road_pom.gdshader"
const COLOR_TEX_PATH := "res://assets/road4k/color.jpg"
const NORMAL_TEX_PATH := "res://assets/road4k/normal.jpg"
const HEIGHT_TEX_PATH := "res://assets/road4k/height.jpg"
const ROUGH_TEX_PATH := "res://assets/asphalt_rough.jpg"

var _world: Node3D = null
var _road_mat: ShaderMaterial = null
var _prev_road_mat: Material = null
var _road_meshes: Array[MeshInstance3D] = []
var _wetness: float = 0.6
var _sun_amount: float = 0.8

func init(ctx: Dictionary) -> void:
	if ctx == null:
		return
	var world_val = ctx.get("world", null)
	if not (world_val is Node3D):
		return
	_world = world_val as Node3D

	if not ResourceLoader.exists(SHADER_PATH):
		return
	var pom_shader := ResourceLoader.load(SHADER_PATH) as Shader
	if pom_shader == null:
		return

	var prev_mat_val = _world.get("road_mat")
	if prev_mat_val is Material:
		_prev_road_mat = prev_mat_val as Material

	_road_mat = ShaderMaterial.new()
	_road_mat.shader = pom_shader

	_set_texture_param("color_tex", COLOR_TEX_PATH)
	_set_texture_param("normal_tex", NORMAL_TEX_PATH)
	_set_texture_param("height_tex", HEIGHT_TEX_PATH)
	_set_texture_param("rough_tex", ROUGH_TEX_PATH)

	_wetness = clampf(float(ctx.get("weather", 0.6)), 0.0, 1.0)
	_sun_amount = clampf(float(ctx.get("sun_amount", 0.8)), 0.0, 1.0)
	_road_mat.set_shader_parameter("wetness", _wetness)
	_road_mat.set_shader_parameter("sun_amount", _sun_amount)
	_road_mat.set_shader_parameter("parallax_depth", 0.012)
	_road_mat.set_shader_parameter("normal_strength", 0.52)

	_road_meshes.clear()
	_collect_and_apply_road_meshes(_world)
	_world.set("road_mat", _road_mat)

func update(ctx: Dictionary, dt: float) -> void:
	if ctx == null or _road_mat == null:
		return
	if bool(ctx.get("paused", false)):
		return

	var target_wetness := clampf(float(ctx.get("weather", _wetness)), 0.0, 1.0)
	var target_sun := clampf(float(ctx.get("sun_amount", _sun_amount)), 0.0, 1.0)
	var blend := clampf(dt * 4.5, 0.0, 1.0)

	_wetness = lerpf(_wetness, target_wetness, blend)
	_sun_amount = lerpf(_sun_amount, target_sun, blend)

	_road_mat.set_shader_parameter("wetness", _wetness)
	_road_mat.set_shader_parameter("sun_amount", _sun_amount)

func dispose() -> void:
	if _prev_road_mat != null:
		for inst in _road_meshes:
			if is_instance_valid(inst):
				inst.material_override = _prev_road_mat
		if is_instance_valid(_world):
			_world.set("road_mat", _prev_road_mat)
	_road_meshes.clear()
	_road_mat = null
	_prev_road_mat = null
	_world = null

func _set_texture_param(param_name: String, path: String) -> void:
	if _road_mat == null or not ResourceLoader.exists(path):
		return
	var tex := ResourceLoader.load(path) as Texture2D
	if tex != null:
		_road_mat.set_shader_parameter(param_name, tex)

func _collect_and_apply_road_meshes(root: Node) -> void:
	if root == null or _road_mat == null:
		return
	for child in root.get_children():
		if child is MeshInstance3D:
			var mi := child as MeshInstance3D
			var matches_prev := _prev_road_mat != null and mi.material_override == _prev_road_mat
			if matches_prev:
				mi.material_override = _road_mat
				_road_meshes.append(mi)
		if child.get_child_count() > 0:
			_collect_and_apply_road_meshes(child)
