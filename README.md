# Mountain Drive — Godot 4.8 (Forward+ / Jolt Physics)

A 3D free-roam mountain driving & exploration game built in **Godot 4.8** with **Vulkan Forward+**, **Jolt Physics**, **Recast Navigation**, **FastNoiseLite**, **Terrain3D v1.1.0**, and **EffekseerForGodot4 1.80.7**.

## Features
- **3 Real High-Poly 3D Cars** (`G` or Pause Menu):
  - **Apex Vision** (`CarConcept.glb`)
  - **Spectral GT RS** (`spectral_gt_rs_game_ready.glb` — CC0 1.0)
  - **Mid-Engine Supercar** (`supercar_mid_engine.glb` — CC0 1.0)
- **Custom RigidBody3D + RayCast3D Controller** (`spectral_gt_rs_vehicle.gd` + `spectral_gt_rs_car.tscn`)
- **Forza-style Free-Roam Driving & 5 Cameras** (`V` to cycle, `B` look back, mouse drag to orbit with auto-return)
- **11 Graphics & Shader Modules:** photoscanned assets, clearcoat flake shader, dynamic reflections, parallax occlusion mapping road, leaf translucency, cascaded shadow maps, water puddle ripple simulation, volumetric smoke, heat haze distortion, god rays, per-object motion blur
- **Full Sky Cycle:** moving sun, cratered moon, twinkling stars, drifting clouds, rain dimming both sun and moon, physical day/night puddle evaporation
- **Directional Destruction & Audio:** 4-zone hit tracking, real GLB mesh detachment (hood, doors, mirrors, wings), shattering glass, 16-piece blast wreckage, universal smoke/fire, synthesized crash/glass/debris/explosion SFX, `L` key headlights (`AUTO / ON / OFF`)
- **Terrain, Forest & Off-Road Trails:** multi-biome snow-capped alpine terrain, pines & birch/aspen trees, grass & wildflowers, solid tree collisions, 3 branching dirt loops connected to the highway at both ends, slope gravity & off-road dust
- **Playable On-Foot Character** (`F` / `E` to exit/enter car): rigged human with `Idle`/`Walk`/`Run`, Jolt `CharacterBody3D`, sprint/stamina/HP recovery, crouch (`C`), jump/vault over fences & car roof, rain wetting, off-road dirt & puddle rinsing
- **Bonus 2D Controller Module** (`player_2d/`): `CharacterBody2D` 8-dir/platformer, Coyote Time, Jump Buffer, `CharacterStep` climbing, `Area2D` vehicle enter/exit, `AnimationTree` state machine

## Controls
| Key | Action |
| :--- | :--- |
| `W / A / S / D` | Drive / Steer (or Move on foot) |
| `Space` | Drift (in car) / Jump & Vault (on foot) |
| `Shift` | Sprint (on foot) |
| `C` | Crouch (on foot) |
| `F` / `E` | Enter / Exit Car |
| `G` | Swap Car (3 real 3D GLBs) |
| `L` | Headlights (`AUTO / ON / OFF`) |
| `V` | Cycle Camera Angle (5 modes) |
| `B` | Look Back |
| `T` | Toggle Rain |
| `O` | Toggle Day/Night Cycle |
| `R` | Repair & Respawn |
| `P` / `Esc` | Pause Menu |

## How to Run
1. Open **Godot 4.8-stable** (Vulkan Forward+).
2. Import `project.godot`.
3. Press **F5** to play.

> Standalone Windows builds (`MountainDrive.exe` + `MountainDrive.pck`) exceed GitHub's 100 MB file limit and are excluded via `.gitignore`; export locally from Godot 4.8 using `export_presets.cfg`.
