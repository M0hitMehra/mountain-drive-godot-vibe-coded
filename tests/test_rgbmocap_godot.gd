extends SceneTree
## TDD Test Suite for toyxyz/toyxyz_RGBMocap Godot 4.8 Port
## Covers EVERY core module ported from toyxyz/toyxyz_RGBMocap:
##   1. MixamoRig (22-joint hierarchy, hinges, spine profile, align, perpendicular, FK)
##   2. BoneStreamProtocol (port 49168, framing, tags H/D/Z/F, Y_TO_Z/Z_TO_Y, schema validation, SHA-256)
##   3. FootContacts (12 body tracks, normalize_track, overlap merge, normalize_ranges, apply_timing_overrides)
##   4. RGBMoCapReceiver (TCP port listener, rig binding, foot-lock clamping, smoothing)

var passed := 0
var failed := 0

func _assert(cond: bool, name: String, detail: String = "") -> void:
	if cond:
		passed += 1
		print("[PASS] %s" % name)
	else:
		failed += 1
		print("[FAIL] %s %s" % [name, ("— " + detail) if not detail.is_empty() else ""])

func _init() -> void:
	print("=== RGBMoCap Godot 4.8 TDD Suite ===")
	var mixamo_script = load("res://addons/rgbmocap_godot/mixamo_rig.gd")
	var proto_script = load("res://addons/rgbmocap_godot/bone_stream_protocol.gd")
	var contacts_script = load("res://addons/rgbmocap_godot/foot_contacts.gd")
	var recv_script = load("res://addons/rgbmocap_godot/rgbmocap_receiver.gd")

	_assert(mixamo_script != null, "mixamo_rig.gd exists and loads")
	_assert(proto_script != null, "bone_stream_protocol.gd exists and loads")
	_assert(contacts_script != null, "foot_contacts.gd exists and loads")
	_assert(recv_script != null, "rgbmocap_receiver.gd exists and loads")

	if mixamo_script != null:
		_test_mixamo_rig(mixamo_script)
	if proto_script != null:
		_test_bone_stream_protocol(proto_script)
	if contacts_script != null:
		_test_foot_contacts(contacts_script)
	if recv_script != null:
		_test_receiver(recv_script, mixamo_script, proto_script)

	print("=== SUMMARY: %d passed, %d failed ===" % [passed, failed])
	quit(0 if failed == 0 else 1)

func _test_mixamo_rig(MixamoRig) -> void:
	var rig = MixamoRig.new()
	_assert(rig.BODY_NAMES.size() == 22, "MixamoRig has exact 22 body joints")
	_assert(rig.BODY_PARENTS.size() == 22, "MixamoRig has exact 22 parent links")
	_assert(rig.BODY_PARENTS[0] == -1 and rig.BODY_NAMES[0] == "Hips", "MixamoRig root is Hips with parent -1")
	_assert(rig.HINGES.size() == 4, "MixamoRig has 4 anatomical hinges (knees + elbows)")
	_assert(rig.SPINE_PROFILE.size() == 5, "MixamoRig has 5 spine profile segments")

	# align(a, b): 90 deg rotation
	var b90: Basis = rig.align(Vector3.UP, Vector3.RIGHT)
	_assert((b90 * Vector3.UP).distance_to(Vector3.RIGHT) < 0.001, "MixamoRig.align rotates UP to RIGHT")
	_assert(absf(b90.determinant() - 1.0) < 0.001, "MixamoRig.align returns proper rotation (det=+1)")

	# align(a, -a): antiparallel singularity must stay deterministic & proper
	var b180: Basis = rig.align(Vector3.UP, Vector3.DOWN)
	_assert((b180 * Vector3.UP).distance_to(Vector3.DOWN) < 0.001, "MixamoRig.align handles antiparallel 180 deg")
	_assert(absf(b180.determinant() - 1.0) < 0.001, "MixamoRig.align 180 deg has det=+1")

	# perpendicular
	var perp: Vector3 = rig.perpendicular(Vector3(1, 2, 0), Vector3.UP, Vector3.FORWARD)
	_assert(absf(perp.dot(Vector3.UP)) < 0.001 and absf(perp.length() - 1.0) < 0.001, "MixamoRig.perpendicular is unit orthogonal")

	# FK test: identity rotations preserve rest height sums
	var offsets := PackedVector3Array()
	var rots: Array[Basis] = []
	for i in range(22):
		offsets.append(Vector3(0, 0.1 if i > 0 else 1.0, 0))
		rots.append(Basis.IDENTITY)
	var world_xf: Array[Transform3D] = rig.compute_fk(rots, Vector3(0, 0, 0), offsets)
	_assert(world_xf.size() == 22, "MixamoRig.compute_fk returns 22 world transforms")
	_assert(absf(world_xf[15].origin.y - 1.5) < 0.001, "MixamoRig.compute_fk accumulates Head height along spine chain")

func _test_bone_stream_protocol(Proto) -> void:
	var p = Proto.new()
	_assert(p.PORT == 49168, "BoneStreamProtocol uses exact toyxyz_RGBMocap TCP port 49168")
	_assert(p.LIMIT == 1048576, "BoneStreamProtocol enforces 1 MiB packet limit")

	# Round-trip Y_TO_Z -> Z_TO_Y basis conversion
	var v_godot := Vector3(1.5, 2.25, -3.75)
	var v_zup: Vector3 = p.godot_to_zup(v_godot)
	var v_back: Vector3 = p.zup_to_godot(v_zup)
	_assert(v_godot.distance_to(v_back) < 0.0001, "BoneStreamProtocol Y_TO_Z/Z_TO_Y round-trips vector")

	# Packet framing + decode
	var hdr_json := JSON.stringify({"actor": "hero", "rig": "abc", "fps": 30, "frames": 10})
	var framed: PackedByteArray = p.encode_packet("H", hdr_json.to_utf8_buffer())
	var decoded: Dictionary = p.decode_packet(framed)
	_assert(bool(decoded.get("ok", false)) and str(decoded.get("tag", "")) == "H", "BoneStreamProtocol encodes & decodes H packet")
	_assert(str(decoded.get("payload", PackedByteArray()).get_string_from_utf8()).contains("hero"), "BoneStreamProtocol preserves JSON payload")

	# Reject oversized / corrupt packet
	var bad: Dictionary = p.decode_packet(PackedByteArray([255, 255, 255, 127]))
	_assert(not bool(bad.get("ok", true)), "BoneStreamProtocol rejects oversized packet")

	# Rig schema validation (valid 2-bone chain)
	var id12 := [1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0]
	var valid_schema := {"actor": "driver", "bones": [["Hips", -1, id12, 0.25], ["Spine", 0, id12, 0.30]]}
	var vr: Dictionary = p.validate_rig_schema(valid_schema)
	_assert(bool(vr.get("ok", false)) and str(vr.get("key", "")).length() == 64, "BoneStreamProtocol validates rig schema and returns SHA-256 key")

	# Reject invalid parent link
	var bad_schema := {"actor": "driver", "bones": [["Hips", 0, id12, 0.25]]}
	_assert(not bool(p.validate_rig_schema(bad_schema).get("ok", true)), "BoneStreamProtocol rejects root with non -1 parent")

func _test_foot_contacts(Contacts) -> void:
	var c = Contacts.new()
	_assert(c.BODY_TRACKS.size() == 12, "FootContacts defines all 12 body contact tracks")

	# normalize_track merges overlapping & adjacent intervals
	var merged: Array = c.normalize_track([[4, 8], [1, 5], [8, 12]], 20, true)
	_assert(merged.size() == 1 and int(merged[0][0]) == 1 and int(merged[0][1]) == 12, "FootContacts.normalize_track merges overlap & adjacent intervals")

	# normalize_track rejects out-of-range interval
	var oor: Array = c.normalize_track([[0, 25]], 20, false)
	_assert(oor.is_empty(), "FootContacts.normalize_track rejects interval exceeding clip frames")

	# normalize_ranges validates 2 foot or 4 foot/hand tracks
	var nr_bad: Dictionary = c.normalize_ranges([[[0, 2]], [[1, 3]], [[0, 1]]], 10)
	_assert(not bool(nr_bad.get("ok", true)), "FootContacts.normalize_ranges rejects 3-track input")
	var nr_ok: Dictionary = c.normalize_ranges([[[0, 4]], null], 10)
	_assert(bool(nr_ok.get("ok", false)), "FootContacts.normalize_ranges accepts 2-track foot input")

	# range_mask marks contact frames accurately
	var mask: PackedByteArray = c.range_mask([[[2, 5]], [[4, 7]]], 8)
	_assert(mask.size() == 8 and mask[1] == 0 and mask[2] == 1 and mask[6] == 1 and mask[7] == 0, "FootContacts.range_mask marks active contact frames")

func _test_receiver(Recv, MixamoRig, Proto) -> void:
	var r = Recv.new()
	_assert(r.listen_port == 49168, "RGBMoCapReceiver defaults to TCP port 49168")
	_assert(r.smoothing > 0.0 and r.smoothing <= 1.0, "RGBMoCapReceiver exposes valid smoothing coefficient")

	# Floor-contact clamping prevents foot sinking below ground_y
	var clamped_y: float = r.apply_foot_contact_lock(-0.18, 0.0, true)
	_assert(absf(clamped_y - 0.0) < 0.001, "RGBMoCapReceiver locks planted foot at floor level")

	# Free-air foot is not artificially snapped
	var air_y: float = r.apply_foot_contact_lock(0.35, 0.0, false)
	_assert(absf(air_y - 0.35) < 0.001, "RGBMoCapReceiver preserves non-contact foot height")

	# Real Skeleton3D binding supports mixamorig_ prefix (Godot GLTF import)
	var sk := Skeleton3D.new()
	for bname in MixamoRig.new().BODY_NAMES:
		sk.add_bone("mixamorig_" + str(bname))
	var bound: int = r.bind_skeleton(sk)
	_assert(bound == 22, "RGBMoCapReceiver binds all 22 mixamorig_* bones on Skeleton3D", "got %d" % bound)
	sk.free()
	r.free()
