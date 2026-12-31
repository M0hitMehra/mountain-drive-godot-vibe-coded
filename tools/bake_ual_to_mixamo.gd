extends SceneTree
## Bakes ALL 46 CC0 Quaternius Universal Animation Library mocap clips
## directly onto player_character.glb's exact mixamorig_* Skeleton3D
## using exact global-delta rest-pose quaternion retargeting!
##
## Output: res://assets/anims/ual_mixamo_lib.res (Godot 4.8 AnimationLibrary)

const SRC_PATH := "res://assets/anims/ual/AnimationLibrary_Godot_Standard.gltf"
const DST_PATH := "res://assets/player_character.glb"
const OUT_LIB := "res://assets/anims/ual_mixamo_lib.res"

const BONE_PAIRS := [
	# Ordered parent-before-child so parent pose is always computed first!
	["DEF-hips", "mixamorig_Hips"],
	["DEF-spine.001", "mixamorig_Spine"],
	["DEF-spine.002", "mixamorig_Spine1"],
	["DEF-spine.003", "mixamorig_Spine2"],
	["DEF-neck", "mixamorig_Neck"],
	["DEF-head", "mixamorig_Head"],
	["DEF-shoulder.L", "mixamorig_LeftShoulder"],
	["DEF-upper_arm.L", "mixamorig_LeftArm"],
	["DEF-forearm.L", "mixamorig_LeftForeArm"],
	["DEF-hand.L", "mixamorig_LeftHand"],
	["DEF-shoulder.R", "mixamorig_RightShoulder"],
	["DEF-upper_arm.R", "mixamorig_RightArm"],
	["DEF-forearm.R", "mixamorig_RightForeArm"],
	["DEF-hand.R", "mixamorig_RightHand"],
	["DEF-thigh.L", "mixamorig_LeftUpLeg"],
	["DEF-shin.L", "mixamorig_LeftLeg"],
	["DEF-foot.L", "mixamorig_LeftFoot"],
	["DEF-toe.L", "mixamorig_LeftToeBase"],
	["DEF-thigh.R", "mixamorig_RightUpLeg"],
	["DEF-shin.R", "mixamorig_RightLeg"],
	["DEF-foot.R", "mixamorig_RightFoot"],
	["DEF-toe.R", "mixamorig_RightToeBase"],
]

const LOOP_CLIPS := [
	"Crouch_Fwd", "Crouch_Idle", "Dance", "Driving",
	"Idle", "Idle_Talking", "Idle_Torch", "Jog_Fwd",
	"Jump", "Pistol_Idle", "Push", "Sitting_Idle",
	"Sitting_Talking", "Spell_Simple_Idle", "Sprint",
	"Swim_Fwd", "Swim_Idle", "Sword_Idle", "Walk", "Walk_Formal",
]

var _src_inst: Node3D
var _dst_inst: Node3D
var _done := false

func _init() -> void:
	_src_inst = (load(SRC_PATH) as PackedScene).instantiate() as Node3D
	_dst_inst = (load(DST_PATH) as PackedScene).instantiate() as Node3D
	root.add_child(_src_inst)
	root.add_child(_dst_inst)

func _process(_dt: float) -> bool:
	if _done:
		return true
	_done = true
	var src_inst := _src_inst
	var dst_inst := _dst_inst

	var src_sk: Skeleton3D = src_inst.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D
	var dst_sk: Skeleton3D = dst_inst.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D
	var src_ap: AnimationPlayer = src_inst.find_children("*", "AnimationPlayer", true, false)[0] as AnimationPlayer
	var dst_sk_path: String = str(dst_inst.get_path_to(dst_sk))
	var src_sk_gxf: Transform3D = src_sk.global_transform
	var dst_sk_gxf: Transform3D = dst_sk.global_transform
	var src_sk_rot: Basis = src_sk_gxf.basis.orthonormalized()
	var dst_sk_rot: Basis = dst_sk_gxf.basis.orthonormalized()
	var src_sk_scale: float = src_sk_gxf.basis.get_scale().y
	var dst_sk_scale: float = dst_sk_gxf.basis.get_scale().y

	# Precompute TRUE world-space rest transforms & true world-space hips height ratio!
	var src_hips_idx := src_sk.find_bone("DEF-hips")
	var dst_hips_idx := dst_sk.find_bone("mixamorig_Hips")
	var src_hips_rest := src_sk.get_bone_global_rest(src_hips_idx)
	var dst_hips_rest := dst_sk.get_bone_global_rest(dst_hips_idx)
	var src_hips_world_y := (src_sk_gxf * src_hips_rest.origin).y
	var dst_hips_world_y := (dst_sk_gxf * dst_hips_rest.origin).y
	var height_ratio: float = maxf(dst_hips_world_y, 0.1) / maxf(src_hips_world_y, 0.1)

	var src_idx_list: PackedInt32Array = []
	var dst_idx_list: PackedInt32Array = []
	var src_rest_world: Array[Basis] = []
	var dst_rest_world: Array[Basis] = []
	for pair in BONE_PAIRS:
		var si := src_sk.find_bone(pair[0])
		var di := dst_sk.find_bone(pair[1])
		if si >= 0 and di >= 0:
			src_idx_list.append(si)
			dst_idx_list.append(di)
			src_rest_world.append((src_sk_rot * src_sk.get_bone_global_rest(si).basis).orthonormalized())
			dst_rest_world.append((dst_sk_rot * dst_sk.get_bone_global_rest(di).basis).orthonormalized())

	print("[BakeUAL] Mapped %d humanoid bones | hips_world=%.3f->%.3f (ratio=%.3f) | src_sc=%.3f dst_sc=%.3f" % [dst_idx_list.size(), src_hips_world_y, dst_hips_world_y, height_ratio, src_sk_scale, dst_sk_scale])

	var lib := AnimationLibrary.new()
	var anim_names := src_ap.get_animation_list()
	var baked := 0

	for aname_raw in anim_names:
		var aname := str(aname_raw)
		if aname == "RESET":
			continue
		var src_anim := src_ap.get_animation(aname)
		if src_anim == null:
			continue

		var out_anim := Animation.new()
		out_anim.length = src_anim.length
		out_anim.step = 1.0 / 30.0
		out_anim.loop_mode = Animation.LOOP_LINEAR if aname in LOOP_CLIPS else Animation.LOOP_NONE

		# Create rotation tracks for all 22 mapped bones + position track for Hips
		var rot_tracks: PackedInt32Array = []
		for i in range(dst_idx_list.size()):
			var bname := dst_sk.get_bone_name(dst_idx_list[i])
			var tr := out_anim.add_track(Animation.TYPE_ROTATION_3D)
			out_anim.track_set_path(tr, NodePath(dst_sk_path + ":" + bname))
			rot_tracks.append(tr)
		var hips_pos_tr := out_anim.add_track(Animation.TYPE_POSITION_3D)
		out_anim.track_set_path(hips_pos_tr, NodePath(dst_sk_path + ":mixamorig_Hips"))

		# Sample source animation every 1/30s using a clean temporary reset + apply
		var fps := 30.0
		var frame_count := maxi(2, int(ceil(src_anim.length * fps)) + 1)
		src_ap.play(aname)
		for fi in range(frame_count):
			var t := minf(float(fi) / fps, src_anim.length)
			src_ap.seek(t, true)
			src_sk.reset_bone_poses()
			# Evaluate tracks manually from src_anim so it works deterministically headless without waiting frames!
			for ti in range(src_anim.get_track_count()):
				var tp := str(src_anim.track_get_path(ti))
				if ":" not in tp:
					continue
				var bn := tp.get_slice(":", 1)
				var bi := src_sk.find_bone(bn)
				if bi < 0:
					continue
				match src_anim.track_get_type(ti):
					Animation.TYPE_ROTATION_3D:
						var q: Quaternion = src_anim.rotation_track_interpolate(ti, t)
						src_sk.set_bone_pose_rotation(bi, q)
					Animation.TYPE_POSITION_3D:
						var p: Vector3 = src_anim.position_track_interpolate(ti, t)
						src_sk.set_bone_pose_position(bi, p)

			# Reset target skeleton and solve TRUE world-space delta rotations (UAL faces +Z, player_character faces -Z -> conjugate by Y180!)
			var y180 := Basis(Vector3.UP, PI)
			dst_sk.reset_bone_poses()
			var src_hips_world: Vector3 = src_sk_gxf * src_sk.get_bone_global_pose(src_hips_idx).origin
			var src_hips_rest_world: Vector3 = src_sk_gxf * src_hips_rest.origin
			var world_delta: Vector3 = y180 * ((src_hips_world - src_hips_rest_world) * height_ratio)
			if aname in LOOP_CLIPS and not (aname in ["Crouch_Idle", "Crouch_Fwd", "Driving", "Sitting_Idle", "Swim_Idle", "Swim_Fwd"]):
				world_delta.x = 0.0
				world_delta.z = 0.0
			var target_hips_world: Vector3 = (dst_sk_gxf * dst_hips_rest.origin) + world_delta
			var dst_hips_pos: Vector3 = dst_sk_gxf.affine_inverse() * target_hips_world
			out_anim.position_track_insert_key(hips_pos_tr, t, dst_hips_pos)
			dst_sk.set_bone_pose_position(dst_hips_idx, dst_hips_pos)

			for i in range(dst_idx_list.size()):
				var si := src_idx_list[i]
				var di := dst_idx_list[i]
				var sg_world := (src_sk_rot * src_sk.get_bone_global_pose(si).basis).orthonormalized()
				var delta_world := y180 * (sg_world * src_rest_world[i].inverse()) * y180.inverse()
				var target_world := delta_world * dst_rest_world[i]
				var parent_i := dst_sk.get_bone_parent(di)
				var parent_world := (dst_sk_rot * (dst_sk.get_bone_global_pose(parent_i).basis if parent_i >= 0 else Basis.IDENTITY)).orthonormalized()
				var local_rot := (parent_world.inverse() * target_world).get_rotation_quaternion().normalized()
				dst_sk.set_bone_pose_rotation(di, local_rot)
				out_anim.rotation_track_insert_key(rot_tracks[i], t, local_rot)

		lib.add_animation(aname, out_anim)
		baked += 1

	var err := ResourceSaver.save(lib, OUT_LIB)
	print("[BakeUAL] Saved %s | clips=%d | err=%d" % [OUT_LIB, baked, err])
	src_inst.free()
	dst_inst.free()
	quit(0 if err == OK else 1)
	return true
