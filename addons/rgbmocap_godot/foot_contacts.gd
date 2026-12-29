extends RefCounted
## Native Godot 4.8 port of toyxyz/toyxyz_RGBMocap mocap/foot_contacts.py
## Sparse frame-based contact timing tracks for feet, hands, and body segments.

const BASES := [
	"initial", "refined", "footmr_initial", "footmr_refined",
	"handflow_initial", "handflow_refined", "handflow_footmr_initial", "handflow_footmr_refined"
]

const BODY_TRACKS := [
	["knee", 0, "L knee"], ["knee", 1, "R knee"],
	["shin", 0, "L shin"], ["shin", 1, "R shin"],
	["thigh", 0, "L thigh / seat"], ["thigh", 1, "R thigh / seat"],
	["elbow", 0, "L elbow"], ["elbow", 1, "R elbow"],
	["shoulder", 0, "L shoulder"], ["shoulder", 1, "R shoulder"],
	["hip", 0, "Pelvis"], ["head", 0, "Head"],
]

## Sorts and merges overlapping (and optionally adjacent) zero-based [start, end) intervals.
## Returns empty Array if any interval is invalid or exceeds clip frame count.
func normalize_track(track: Array, frames: int = -1, join_adjacent: bool = false) -> Array:
	var sorted_items: Array = []
	for item in track:
		if not (item is Array) or item.size() != 2:
			return []
		var s := int(item[0])
		var e := int(item[1])
		if s < 0 or e <= s or (frames >= 0 and e > frames):
			return []
		sorted_items.append([s, e])
	sorted_items.sort_custom(func(a, b): return int(a[0]) < int(b[0]) or (int(a[0]) == int(b[0]) and int(a[1]) < int(b[1])))

	var result: Array = []
	for pair in sorted_items:
		var s: int = int(pair[0])
		var e: int = int(pair[1])
		if not result.is_empty():
			var prev: Array = result[result.size() - 1]
			var ps: int = int(prev[0])
			var pe: int = int(prev[1])
			if s < pe or (join_adjacent and s == pe):
				result[result.size() - 1] = [ps, maxi(e, pe)]
				continue
		result.append([s, e])
	return result

## Validates 2 foot tracks or 4 foot/hand tracks.
func normalize_ranges(ranges: Array, frames: int) -> Dictionary:
	if ranges.size() != 2 and ranges.size() != 4:
		return {"ok": false, "error": "Expected 2 foot or 4 foot/hand tracks"}
	var out: Array = []
	for track in ranges:
		if track == null:
			out.append(null)
		else:
			out.append(normalize_track(track as Array, frames, false))
	return {"ok": true, "ranges": out}

## Builds a per-frame contact mask (1 = any contact active, 0 = airborne).
func range_mask(ranges: Array, frames: int) -> PackedByteArray:
	var mask := PackedByteArray()
	mask.resize(maxi(0, frames))
	for i in range(mask.size()):
		mask[i] = 0
	for track in ranges:
		if track == null or not (track is Array):
			continue
		for pair in (track as Array):
			if not (pair is Array) or pair.size() != 2:
				continue
			var s := clampi(int(pair[0]), 0, frames)
			var e := clampi(int(pair[1]), 0, frames)
			for f in range(s, e):
				mask[f] = 1
	return mask
