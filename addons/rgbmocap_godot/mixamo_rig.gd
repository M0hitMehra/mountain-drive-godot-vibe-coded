extends RefCounted
## Native Godot 4.8 port of toyxyz/toyxyz_RGBMocap mocap/mixamo_rig.py
## Exact 22-joint body hierarchy, anatomical hinges, spine profile, alignment math, and FK.

const VERSION := 10

const BODY_NAMES := [
	"Hips", "LeftUpLeg", "RightUpLeg", "Spine", "LeftLeg", "RightLeg", "Spine1",
	"LeftFoot", "RightFoot", "Spine2", "LeftToeBase", "RightToeBase", "Neck",
	"LeftShoulder", "RightShoulder", "Head", "LeftArm", "RightArm",
	"LeftForeArm", "RightForeArm", "LeftHand", "RightHand"
]

const BODY_PARENTS := [
	-1, 0, 0, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 9, 9, 12, 13, 14, 16, 17, 18, 19
]

const HINGES := [
	[1, 4, 7, Vector3(1, 0, 0)],
	[2, 5, 8, Vector3(1, 0, 0)],
	[16, 18, 20, Vector3(0, -1, 0)],
	[17, 19, 21, Vector3(0, 1, 0)],
]

const SPINE_PROFILE := [
	[0, 3, 0.013],
	[3, 6, -0.149],
	[6, 9, -0.149],
	[9, 12, -0.122],
	[12, 15, 0.175],
]

func unit(v: Vector3, fallback: Vector3 = Vector3.UP) -> Vector3:
	var n := v.length()
	return v / n if n > 1e-10 else fallback.normalized()

func perpendicular(vector: Vector3, direction: Vector3, fallback: Vector3) -> Vector3:
	var d := unit(direction)
	var proj := vector - d * vector.dot(d)
	if proj.length() < 1e-8:
		proj = fallback - d * fallback.dot(d)
	if proj.length() < 1e-8:
		var ax := Vector3.RIGHT if absf(d.x) <= absf(d.y) and absf(d.x) <= absf(d.z) else (Vector3.UP if absf(d.y) <= absf(d.z) else Vector3.BACK)
		proj = ax - d * ax.dot(d)
	return unit(proj)

## Proper shortest-arc rotation aligning unit vector a onto b (deterministic at antiparallel singularity).
func align(a: Vector3, b: Vector3) -> Basis:
	var ua := unit(a)
	var ub := unit(b)
	var v := ua.cross(ub)
	var c := clampf(ua.dot(ub), -1.0, 1.0)
	if c < -1.0 + 1e-8:
		var pick := Vector3.RIGHT if absf(ua.x) <= absf(ua.y) and absf(ua.x) <= absf(ua.z) else (Vector3.UP if absf(ua.y) <= absf(ua.z) else Vector3.BACK)
		var axis := unit(ua.cross(pick))
		return Basis(axis, PI)
	var q := Quaternion(ua, ub).normalized()
	return Basis(q)

## Forward kinematics along the 22-joint Mixamo chain.
func compute_fk(local_rotations: Array[Basis], root_pos: Vector3, rest_offsets: PackedVector3Array) -> Array[Transform3D]:
	var out: Array[Transform3D] = []
	out.resize(BODY_NAMES.size())
	for i in range(BODY_NAMES.size()):
		var rot: Basis = local_rotations[i] if i < local_rotations.size() else Basis.IDENTITY
		var off: Vector3 = rest_offsets[i] if i < rest_offsets.size() else Vector3.ZERO
		var parent_idx: int = BODY_PARENTS[i]
		if parent_idx < 0:
			out[i] = Transform3D(rot, root_pos + off)
		else:
			var p_xf := out[parent_idx]
			out[i] = Transform3D(p_xf.basis * rot, p_xf.origin + p_xf.basis * off)
	return out
