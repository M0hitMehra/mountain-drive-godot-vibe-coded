# Mixamo / Rokoko Video Animation Drop Folder

Drop your downloaded **`.fbx`** mocap clips into this folder, then run:

```powershell
& "C:\Program Files\Blender Foundation\Blender <ver>\blender.exe" --background --python "C:\Users\PC\Desktop\projects\antigravity\random\mountain-drive\godot-native\tools\merge_mixamo_anims.py"
```

## Download Settings (Adobe Mixamo — https://www.mixamo.com)
- **Format:** FBX Binary (`.fbx`)
- **Skin:** Without Skin
- **Frames per Second:** 30
- **Keyframe Reduction:** None
- **In Place:** Checked (ON) for looping locomotion (`Walking`, `Running`, `FastRun`, `CrouchWalk`, `Swimming`, `Climbing`, `ClimbShimmyL/R`)

## Suggested Filenames (Action Names in Godot `AnimationPlayer`)
- Locomotion: `Sprint.fbx`, `Jump.fbx`, `Fall.fbx`, `Land.fbx`, `CrouchIdle.fbx`, `CrouchWalk.fbx`, `Vault.fbx`
- Climbing: `ClimbIdle.fbx`, `ClimbUp.fbx`, `ClimbDown.fbx`, `ClimbShimmyL.fbx`, `ClimbShimmyR.fbx`, `ClimbMantle.fbx`, `ClimbLadder.fbx`
- Swimming: `SwimIdle.fbx`, `SwimForward.fbx`, `SwimToEdge.fbx`
- Vehicle: `CarEnter.fbx`, `CarExit.fbx`, `Driving.fbx`

## Rokoko Video (https://vision.rokoko.com)
- Upload any MP4 clip (free web tool — runs in cloud, zero GPU load on Iris Xe).
- Export as **FBX (Mixamo-compatible skeleton)** and drop straight into this folder.
