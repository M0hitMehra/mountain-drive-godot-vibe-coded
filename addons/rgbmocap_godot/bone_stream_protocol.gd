extends RefCounted
## Native Godot 4.8 port of toyxyz/toyxyz_RGBMocap mocap/bone_stream.py
## Exact TCP port (49168), packet framing (<I size + 1-byte tag H/D/Z/F),
## Y_TO_Z / Z_TO_Y basis conversion, rig schema validation, and SHA-256 rig key.

const PORT := 49168
const LIMIT := 1024 * 1024 # 1 MiB max packet
const MAX_ACTORS := 128
const MAX_BAKE_FRAMES := 36000

## Godot Y-up -> RGBMocap/Blender Z-up: (x, y, z) -> (x, -z, y)
func godot_to_zup(v: Vector3) -> Vector3:
	return Vector3(v.x, -v.z, v.y)

## RGBMocap/Blender Z-up -> Godot Y-up: (x, y, z) -> (x, z, -y)
func zup_to_godot(v: Vector3) -> Vector3:
	return Vector3(v.x, v.z, -v.y)

func zup_mat12_to_godot_transform(rows: Array) -> Transform3D:
	if rows.size() != 12:
		return Transform3D.IDENTITY
	var c0 := zup_to_godot(Vector3(float(rows[0]), float(rows[4]), float(rows[8])))
	var c1 := zup_to_godot(Vector3(float(rows[1]), float(rows[5]), float(rows[9])))
	var c2 := zup_to_godot(Vector3(float(rows[2]), float(rows[6]), float(rows[10])))
	var org := zup_to_godot(Vector3(float(rows[3]), float(rows[7]), float(rows[11])))
	return Transform3D(Basis(c0, c1, c2), org)

## Encodes a framed bone_stream packet: <I (len(payload)+1) + 1-byte tag + payload
func encode_packet(tag: String, payload: PackedByteArray) -> PackedByteArray:
	var out := PackedByteArray()
	var size := payload.size() + 1
	if size > LIMIT or tag.length() != 1:
		return out
	out.resize(4 + size)
	out.encode_u32(0, size)
	out[4] = tag.to_ascii_buffer()[0]
	for i in range(payload.size()):
		out[5 + i] = payload[i]
	return out

## Decodes a framed bone_stream packet into {ok, tag, payload}
func decode_packet(raw: PackedByteArray) -> Dictionary:
	if raw.size() < 5:
		return {"ok": false, "error": "Packet too short"}
	var size: int = raw.decode_u32(0)
	if size <= 0 or size > LIMIT or raw.size() < 4 + size:
		return {"ok": false, "error": "Invalid packet size"}
	var tag := PackedByteArray([raw[4]]).get_string_from_ascii()
	var payload := raw.slice(5, 4 + size)
	return {"ok": true, "tag": tag, "payload": payload}

## Validates incoming RGBMocap rig schema and computes SHA-256 rig key.
func validate_rig_schema(schema: Dictionary) -> Dictionary:
	if not schema.has("bones") or not (schema["bones"] is Array):
		return {"ok": false, "error": "Missing bones array"}
	var bones: Array = schema["bones"]
	if bones.is_empty() or bones.size() > 128:
		return {"ok": false, "error": "Unsupported bone count"}
	var seen := {}
	for index in range(bones.size()):
		var entry = bones[index]
		if not (entry is Array) or entry.size() != 4:
			return {"ok": false, "error": "Invalid bone tuple"}
		var bname := str(entry[0])
		var parent: int = int(entry[1])
		var rows = entry[2]
		var blen := float(entry[3])
		if bname.is_empty() or bname.length() > 63 or seen.has(bname):
			return {"ok": false, "error": "Invalid bone name"}
		if (index == 0 and parent != -1) or (index > 0 and (parent < 0 or parent >= index)):
			return {"ok": false, "error": "Invalid parent link"}
		if blen < 0.0001 or blen > 10.0 or not is_finite(blen):
			return {"ok": false, "error": "Invalid bone length"}
		if not (rows is Array) or rows.size() != 12:
			return {"ok": false, "error": "Expected 12-float rest matrix"}
		var xf := zup_mat12_to_godot_transform(rows)
		if absf(xf.basis.determinant() - 1.0) > 0.01:
			return {"ok": false, "error": "Non-orthonormal rest rotation"}
		seen[bname] = true
	var key := JSON.stringify(bones).sha256_text()
	return {"ok": true, "key": key, "bone_count": bones.size()}
