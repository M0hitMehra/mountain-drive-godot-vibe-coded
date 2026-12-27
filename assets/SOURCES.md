# Scan sources

The following assets are downloaded from Poly Haven and distributed under CC0.
Files were retrieved using the official Poly Haven files API at 1K resolution.
The included binary and texture files were checked against the API's MD5 hashes.

- https://polyhaven.com/a/fir_tree_01
- https://polyhaven.com/a/rock_face_01
- https://polyhaven.com/a/rock_moss_set_01
- License https://polyhaven.com/license

The fir tree has a large uncompressed geometry buffer (approximately 478 MB).
Use it for a small number of hero placements only, or optimize it offline before
using it throughout the forest.

## Runtime fir

`fir_hero.glb` was generated from the CC0 fir scan using glTF Transform
4.5.1 with meshoptimizer simplification, ratio 0.025 and error 0.02.
It includes textures and is 26.16 MB. The hero loader automatically selects
this file for `fir_tree_01`, avoiding the 478 MB source geometry at runtime.

## Optional CarConcept

CarConcept.glb is © 2024 Darmstadt Graphics Group GmbH, model and textures by
Eric Chadwick, distributed under CC BY 4.0:
https://creativecommons.org/licenses/by/4.0/
Source: https://github.com/KhronosGroup/glTF-Sample-Assets/tree/main/Models/CarConcept

Khronos and 3D Commerce logos are trademarks of Khronos Group. No endorsement
is implied. The source README is included as CarConcept-README.md.
The optional variant is loaded by features/car-variant.js.
