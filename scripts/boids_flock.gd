class_name BoidsFlock
extends Node3D
## Prompt #6: Boids — Instanced flock of pigeons soaring overhead with
## separation, alignment, cohesion steering, and animated wing-flapping!

const BIRD_COUNT := 28

var _mm: MultiMesh
var _inst: MultiMeshInstance3D
var _pos: PackedVector3Array = []
var _vel: PackedVector3Array = []
var _phase: PackedFloat32Array = []
var _anchor: Vector3 = Vector3.ZERO
var _time: float = 0.0

func _ready() -> void:
	name = "BoidsPigeonFlock"
	_pos.resize(BIRD_COUNT)
	_vel.resize(BIRD_COUNT)
	_phase.resize(BIRD_COUNT)

	# Stylized pigeon silhouette (compact wing-body mesh rendered in 1 MultiMesh draw call!)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var c_body := Color(0.56, 0.59, 0.64)
	var c_wing := Color(0.36, 0.39, 0.44)
	# Body diamond
	st.set_color(c_body); st.set_normal(Vector3.UP)
	st.add_vertex(Vector3(0, 0, -0.32)); st.add_vertex(Vector3(0.08, 0, 0.05)); st.add_vertex(Vector3(-0.08, 0, 0.05))
	st.add_vertex(Vector3(0, 0, 0.30)); st.add_vertex(Vector3(-0.08, 0, 0.05)); st.add_vertex(Vector3(0.08, 0, 0.05))
	# Left & Right wings
	st.set_color(c_wing); st.set_normal(Vector3.UP)
	st.add_vertex(Vector3(-0.06, 0, -0.10)); st.add_vertex(Vector3(-0.55, 0.14, 0.08)); st.add_vertex(Vector3(-0.06, 0, 0.16))
	st.add_vertex(Vector3(0.06, 0, -0.10)); st.add_vertex(Vector3(0.06, 0, 0.16)); st.add_vertex(Vector3(0.55, 0.14, 0.08))
	var mesh := st.commit()
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.roughness = 0.85
	mesh.surface_set_material(0, mat)

	_mm = MultiMesh.new()
	_mm.transform_format = MultiMesh.TRANSFORM_3D
	_mm.mesh = mesh
	_mm.instance_count = BIRD_COUNT
	var rng := RandomNumberGenerator.new()
	rng.seed = 909
	for i in range(BIRD_COUNT):
		_pos[i] = Vector3(rng.randf_range(-24, 24), rng.randf_range(22, 34), rng.randf_range(-24, 24))
		_vel[i] = Vector3(rng.randf_range(-6, 6), rng.randf_range(-1, 1), rng.randf_range(-6, 6))
		_phase[i] = rng.randf_range(0.0, TAU)

	_inst = MultiMeshInstance3D.new()
	_inst.multimesh = _mm
	_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_inst)

func tick(dt: float, focus_pos: Vector3) -> void:
	_time += dt
	# Slowly orbit flock anchor overhead around the player/car
	_anchor = focus_pos + Vector3(sin(_time * 0.11) * 28.0, 26.0, cos(_time * 0.11) * 28.0)
	for i in range(BIRD_COUNT):
		var sep := Vector3.ZERO
		var ali := Vector3.ZERO
		var coh := Vector3.ZERO
		var n_cnt := 0
		for j in range(BIRD_COUNT):
			if i == j:
				continue
			var d := _pos[j] - _pos[i]
			var dist := d.length()
			if dist < 14.0 and dist > 0.01:
				ali += _vel[j]
				coh += _pos[j]
				n_cnt += 1
				if dist < 4.2:
					sep -= d / maxf(dist * dist, 0.25)
		var steer := Vector3.ZERO
		if n_cnt > 0:
			ali = (ali / float(n_cnt)) - _vel[i]
			coh = ((coh / float(n_cnt)) - _pos[i]) * 0.45
			steer += sep * 5.2 + ali * 0.85 + coh
		# Gentle homing pull to keep the flock visible overhead
		steer += (_anchor - _pos[i]) * 0.28
		_vel[i] += steer * dt
		var spd := clampf(_vel[i].length(), 7.5, 14.5)
		_vel[i] = _vel[i].normalized() * spd
		_pos[i] += _vel[i] * dt
		_pos[i].y = clampf(_pos[i].y, focus_pos.y + 14.0, focus_pos.y + 42.0)

		var fwd := _vel[i].normalized()
		var right_v := fwd.cross(Vector3.UP).normalized()
		if right_v.length_squared() < 0.01:
			right_v = Vector3.RIGHT
		var up_v := right_v.cross(fwd).normalized()
		# Wing-flap vertical breathing pulse
		var flap := 0.55 + 0.85 * absf(sin(_time * 11.5 + _phase[i]))
		var b := Basis(right_v, up_v * flap, -fwd)
		_mm.set_instance_transform(i, Transform3D(b, _pos[i]))
