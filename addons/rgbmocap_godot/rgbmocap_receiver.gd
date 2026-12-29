extends Node
## Native Godot 4.8 Live Receiver & Retargeter for toyxyz/toyxyz_RGBMocap.
## Listens on 127.0.0.1:49168 (bone_stream TCP protocol), decodes framed H/D/Z/F packets,
## applies foot-contact floor locking & bone smoothing, and retargets onto any Skeleton3D.

const ProtocolScript = preload("res://addons/rgbmocap_godot/bone_stream_protocol.gd")
const MixamoScript = preload("res://addons/rgbmocap_godot/mixamo_rig.gd")

signal rig_connected(actor: String, bone_count: int)
signal stream_disconnected
signal stream_error(msg: String)

@export var listen_port: int = 49168
@export var smoothing: float = 0.25 # 0.01..1.0 exponential bone smoothing factor
@export var auto_start_server: bool = false

var _proto
var _mixamo
var _server: TCPServer
var _client: StreamPeerTCP
var _rx_buf: PackedByteArray = PackedByteArray()
var _target_skeleton: Skeleton3D
var _bone_map: Dictionary = {} # stream_idx -> godot_bone_idx
var _is_streaming: bool = false
var _last_pose_local: Array[Quaternion] = []

func _init() -> void:
	_proto = ProtocolScript.new()
	_mixamo = MixamoScript.new()

func _ready() -> void:
	name = "RGBMoCapReceiver"
	if auto_start_server:
		start_listening()

func start_listening() -> int:
	if _server != null and _server.is_listening():
		return OK
	_server = TCPServer.new()
	var err := _server.listen(listen_port, "127.0.0.1")
	if err == OK:
		print("[RGBMoCapGodot] Listening for toyxyz_RGBMocap stream on 127.0.0.1:%d" % listen_port)
	return err

func stop_listening() -> void:
	if _client != null:
		_client.disconnect_from_host()
		_client = null
	if _server != null:
		_server.stop()
		_server = null
	_is_streaming = false
	_rx_buf.clear()

func bind_skeleton(skel: Skeleton3D) -> int:
	_target_skeleton = skel
	_bone_map.clear()
	if skel == null:
		return 0
	var bone_count := skel.get_bone_count()
	for i in range(_mixamo.BODY_NAMES.size()):
		var bname: String = _mixamo.BODY_NAMES[i]
		var found := skel.find_bone(bname)
		if found < 0:
			found = skel.find_bone("mixamorig:" + bname)
		if found < 0:
			found = skel.find_bone("mixamorig_" + bname)
		if found < 0:
			var suffix_l := bname.to_lower()
			for bi in range(bone_count):
				var sname := skel.get_bone_name(bi).to_lower()
				if sname == suffix_l or sname.ends_with("_" + suffix_l) or sname.ends_with(":" + suffix_l):
					found = bi
					break
		if found >= 0:
			_bone_map[i] = found
	return _bone_map.size()

func is_streaming() -> bool:
	return _is_streaming

## Prevents planted feet from sinking below floor_y during active contact frames.
func apply_foot_contact_lock(foot_y: float, floor_y: float, is_contact_active: bool) -> float:
	if is_contact_active and foot_y < floor_y:
		return floor_y
	return foot_y

func _process(_dt: float) -> void:
	if _server == null or not _server.is_listening():
		return
	if _client == null and _server.is_connection_available():
		_client = _server.take_connection()
		_rx_buf.clear()
		_is_streaming = true
	if _client == null:
		return
	_client.poll()
	if _client.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		_client = null
		_is_streaming = false
		stream_disconnected.emit()
		return
	var avail := _client.get_available_bytes()
	if avail > 0:
		var chunk := _client.get_data(avail)
		if int(chunk[0]) == OK:
			_rx_buf.append_array(chunk[1] as PackedByteArray)
			_drain_packets()

func _drain_packets() -> void:
	while _rx_buf.size() >= 5:
		var pkt_size: int = _rx_buf.decode_u32(0)
		if pkt_size <= 0 or pkt_size > _proto.LIMIT:
			_rx_buf.clear()
			stream_error.emit("Invalid packet size from RGBMoCap sender")
			return
		var total := 4 + pkt_size
		if _rx_buf.size() < total:
			return
		var raw := _rx_buf.slice(0, total)
		_rx_buf = _rx_buf.slice(total, _rx_buf.size())
		var dec: Dictionary = _proto.decode_packet(raw)
		if not bool(dec.get("ok", false)):
			continue
		var tag := str(dec.get("tag", ""))
		var payload: PackedByteArray = dec.get("payload", PackedByteArray())
		match tag:
			"H":
				var hdr = JSON.parse_string(payload.get_string_from_utf8())
				if hdr is Dictionary:
					rig_connected.emit(str(hdr.get("actor", "actor")), int(hdr.get("bones", 22)))
			"D":
				_apply_pose_chunk(payload)
			"F":
				stream_error.emit(payload.get_string_from_utf8())
			"Z":
				_is_streaming = false

func _apply_pose_chunk(payload: PackedByteArray) -> void:
	if _target_skeleton == null or payload.size() < 4 + 12 * 4:
		return
	var float_count := (payload.size() - 4) / 4
	var bone_count := mini(int(float_count / 12), _mixamo.BODY_NAMES.size())
	if _last_pose_local.size() < bone_count:
		_last_pose_local.resize(bone_count)
		for k in range(bone_count):
			_last_pose_local[k] = Quaternion.IDENTITY
	for i in range(bone_count):
		var base_off := 4 + i * 48
		var rows := []
		for r in range(12):
			rows.append(payload.decode_float(base_off + r * 4))
		var xf: Transform3D = _proto.zup_mat12_to_godot_transform(rows)
		var q_new := xf.basis.orthonormalized().get_rotation_quaternion()
		var q_smooth := _last_pose_local[i].slerp(q_new, clampf(smoothing, 0.01, 1.0))
		_last_pose_local[i] = q_smooth
		if _bone_map.has(i):
			var g_idx: int = int(_bone_map[i])
			_target_skeleton.set_bone_pose_rotation(g_idx, q_smooth)

func _exit_tree() -> void:
	stop_listening()
