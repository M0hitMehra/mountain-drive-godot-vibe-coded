"""
Automated Blender 4.x pipeline: merges player_character.glb + every .fbx mocap clip
in godot-native/assets/anims/ into ONE single Godot-ready .glb with named NLA Actions.

Usage:
  blender --background --python godot-native/tools/merge_mixamo_anims.py
"""
import os
import sys
import bpy

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
PROJECT_DIR = os.path.dirname(SCRIPT_DIR)
BASE_GLB = os.path.join(PROJECT_DIR, "assets", "player_character.glb")
ANIMS_DIR = os.path.join(PROJECT_DIR, "assets", "anims")
OUT_GLB = os.path.join(PROJECT_DIR, "assets", "player_character_animated.glb")


def clear_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def find_armature(objs):
    for o in objs:
        if o.type == "ARMATURE":
            return o
    return None


def main():
    if not os.path.exists(BASE_GLB):
        print(f"[ERROR] Missing base GLB: {BASE_GLB}")
        sys.exit(1)

    os.makedirs(ANIMS_DIR, exist_ok=True)
    fbx_files = sorted(f for f in os.listdir(ANIMS_DIR) if f.lower().endswith(".fbx"))
    print(f"[Merge] Base GLB: {BASE_GLB}")
    print(f"[Merge] Found {len(fbx_files)} FBX animation clips in {ANIMS_DIR}")

    clear_scene()
    bpy.ops.import_scene.gltf(filepath=BASE_GLB)
    base_arm = find_armature(bpy.data.objects)
    if base_arm is None:
        print("[ERROR] No Armature found inside player_character.glb")
        sys.exit(1)

    # Preserve existing GLB actions as named NLA tracks
    if base_arm.animation_data is None:
        base_arm.animation_data_create()
    existing_actions = list(bpy.data.actions)
    for act in existing_actions:
        track = base_arm.animation_data.nla_tracks.new()
        track.name = act.name
        strip = track.strips.new(act.name, int(act.frame_range[0]), act)
        strip.name = act.name
        print(f"[Merge] Preserved base action: {act.name} ({int(act.frame_range[0])}..{int(act.frame_range[1])})")
    base_arm.animation_data.action = None

    # Build normalized bone name map on base armature (handles mixamorig: vs mixamorig_)
    base_bones = {b.name.replace(":", "_"): b.name for b in base_arm.data.bones}

    imported_count = 0
    for fn in fbx_files:
        clip_name = os.path.splitext(fn)[0]
        fbx_path = os.path.join(ANIMS_DIR, fn)
        before_objs = set(bpy.data.objects)
        before_acts = set(bpy.data.actions)

        bpy.ops.import_scene.fbx(filepath=fbx_path, ignore_leaf_bones=False)
        new_objs = [o for o in bpy.data.objects if o not in before_objs]
        new_acts = [a for a in bpy.data.actions if a not in before_acts]

        if not new_acts:
            print(f"[WARN] No action found in {fn}, skipping.")
        else:
            src_act = new_acts[0].copy()
            src_act.name = clip_name
            # Rename fcurve bone paths to match base GLB armature bone names
            for fc in src_act.fcurves:
                if 'pose.bones["' in fc.data_path:
                    start = fc.data_path.index('pose.bones["') + len('pose.bones["')
                    end = fc.data_path.index('"]', start)
                    raw_bone = fc.data_path[start:end]
                    norm = raw_bone.replace(":", "_")
                    if norm in base_bones and base_bones[norm] != raw_bone:
                        fc.data_path = (
                            fc.data_path[:start]
                            + base_bones[norm]
                            + fc.data_path[end:]
                        )

            track = base_arm.animation_data.nla_tracks.new()
            track.name = clip_name
            strip = track.strips.new(clip_name, int(src_act.frame_range[0]), src_act)
            strip.name = clip_name
            imported_count += 1
            print(f"[Merge] Added clip: {clip_name} ({int(src_act.frame_range[0])}..{int(src_act.frame_range[1])})")

        # Clean up temporary imported FBX armature/objects & original temp actions
        for o in new_objs:
            bpy.data.objects.remove(o, do_unlink=True)
        for a in new_acts:
            bpy.data.actions.remove(a, do_unlink=True)

    # Export ONE single Godot-ready GLB containing all preserved + merged NLA actions
    bpy.ops.export_scene.gltf(
        filepath=OUT_GLB,
        export_format="GLB",
        export_yup=True,
        export_animations=True,
        export_nla_strips=True,
        export_force_sampling=True,
        export_optimize_animation_size=True,
    )
    print(f"[Merge] Exported {OUT_GLB} (base={len(existing_actions)} + added={imported_count})")


if __name__ == "__main__":
    main()
