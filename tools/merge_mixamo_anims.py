"""
Blender 5.3.1 pipeline: merges ALL Mixamo .fbx mocap clips in assets/anims/
onto player_character.glb's exact mixamorig_* armature as named NLA actions,
and exports assets/anims/mixamo_merged.glb (also compatible with Godot 4.8!).
"""
import os
import sys
import bpy

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
PROJECT_DIR = os.path.dirname(SCRIPT_DIR)
BASE_GLB = os.path.join(PROJECT_DIR, "assets", "player_character.glb")
ANIMS_DIR = os.path.join(PROJECT_DIR, "assets", "anims")
OUT_GLB = os.path.join(ANIMS_DIR, "mixamo_merged.glb")


def clear_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def find_armature(objs):
    for o in objs:
        if o.type == "ARMATURE":
            return o
    return None


def iter_fcurves(action):
    """Works in both Blender 4.x (action.fcurves) and Blender 5.x (layered channelbags)."""
    if hasattr(action, "fcurves") and action.fcurves:
        for fc in action.fcurves:
            yield fc
        return
    if hasattr(action, "layers"):
        for layer in action.layers:
            for strip in layer.strips:
                if hasattr(strip, "channelbags"):
                    for cb in strip.channelbags:
                        for fc in cb.fcurves:
                            yield fc


def sanitize_name(raw):
    return raw.strip().replace(" ", "_").replace("-", "_")


def main():
    if not os.path.exists(BASE_GLB):
        print(f"[ERROR] Missing base GLB: {BASE_GLB}")
        sys.exit(1)

    fbx_files = sorted(f for f in os.listdir(ANIMS_DIR) if f.lower().endswith(".fbx"))
    print(f"[Merge] Found {len(fbx_files)} Mixamo FBX files in {ANIMS_DIR}")

    clear_scene()
    bpy.ops.import_scene.gltf(filepath=BASE_GLB)
    base_arm = find_armature(bpy.data.objects)
    if base_arm is None:
        print("[ERROR] No Armature found inside player_character.glb")
        sys.exit(1)

    if base_arm.animation_data is None:
        base_arm.animation_data_create()

    # Keep base NLA tracks clear so mixamo_merged.glb holds ONLY the 11 new Mixamo clips cleanly
    for act in list(bpy.data.actions):
        bpy.data.actions.remove(act)
    base_arm.animation_data.action = None

    # Normalized bone name map: mixamorig:Hips / mixamorig_Hips / Hips -> exact base bone name
    base_bones = {}
    for b in base_arm.data.bones:
        base_bones[b.name] = b.name
        base_bones[b.name.replace(":", "_")] = b.name
        if b.name.startswith("mixamorig_"):
            base_bones[b.name[len("mixamorig_"):]] = b.name

    added = 0
    for fn in fbx_files:
        clip_name = sanitize_name(os.path.splitext(fn)[0])
        fbx_path = os.path.join(ANIMS_DIR, fn)
        before_objs = set(bpy.data.objects)
        before_acts = set(bpy.data.actions)

        bpy.ops.import_scene.fbx(filepath=fbx_path, ignore_leaf_bones=False)
        new_objs = [o for o in bpy.data.objects if o not in before_objs]
        new_acts = [a for a in bpy.data.actions if a not in before_acts]

        if not new_acts:
            print(f"[WARN] No action found in {fn}")
        else:
            src_act = new_acts[0].copy()
            src_act.name = clip_name
            renamed = 0
            for fc in iter_fcurves(src_act):
                dp = fc.data_path
                if 'pose.bones["' in dp:
                    start = dp.index('pose.bones["') + len('pose.bones["')
                    end = dp.index('"]', start)
                    raw_bone = dp[start:end]
                    norm = raw_bone.replace(":", "_")
                    target_bone = base_bones.get(norm) or base_bones.get(raw_bone.split(":")[-1])
                    if target_bone and target_bone != raw_bone:
                        fc.data_path = dp[:start] + target_bone + dp[end:]
                        renamed += 1

            # Handle Blender 5.x action slots: create track + assign slot if present
            track = base_arm.animation_data.nla_tracks.new()
            track.name = clip_name
            strip = track.strips.new(clip_name, int(src_act.frame_range[0]), src_act)
            strip.name = clip_name
            if hasattr(strip, "action_slot") and hasattr(src_act, "slots") and len(src_act.slots) > 0:
                strip.action_slot = src_act.slots[0]
            added += 1
            print(f"[Merge] Added {clip_name} frames={int(src_act.frame_range[0])}..{int(src_act.frame_range[1])} renamed_fcurves={renamed}")

        for o in new_objs:
            bpy.data.objects.remove(o, do_unlink=True)
        for a in new_acts:
            bpy.data.actions.remove(a, do_unlink=True)

    bpy.ops.export_scene.gltf(
        filepath=OUT_GLB,
        export_format="GLB",
        export_yup=True,
        export_animations=True,
        export_nla_strips=True,
        export_force_sampling=True,
        export_optimize_animation_size=True,
    )
    print(f"[Merge] DONE -> {OUT_GLB} | clips_added={added}")


if __name__ == "__main__":
    main()
