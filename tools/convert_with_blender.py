"""Blender で読める 3D モデルを .glb に変換する。

使い方 (Windows の例):
    "C:\\Program Files\\Blender Foundation\\Blender 4.5\\blender.exe" -b -P tools/convert_with_blender.py -- 入力ファイル 出力.glb

.blend はそのまま開き、それ以外は拡張子に合う Blender のインポーターで読み込む。
"""
import os
import sys

import bpy

argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
if len(argv) < 2:
    print("usage: blender -b -P convert_with_blender.py -- <input> <output.glb>")
    sys.exit(1)

src, dst = os.path.abspath(argv[0]), os.path.abspath(argv[1])
ext = os.path.splitext(src)[1].lower()

if ext == ".blend":
    bpy.ops.wm.open_mainfile(filepath=src)
else:
    bpy.ops.wm.read_factory_settings(use_empty=True)
    importers = {
        ".obj": lambda p: bpy.ops.wm.obj_import(filepath=p),
        ".fbx": lambda p: bpy.ops.import_scene.fbx(filepath=p),
        ".gltf": lambda p: bpy.ops.import_scene.gltf(filepath=p),
        ".glb": lambda p: bpy.ops.import_scene.gltf(filepath=p),
        ".stl": lambda p: bpy.ops.wm.stl_import(filepath=p),
        ".ply": lambda p: bpy.ops.wm.ply_import(filepath=p),
        ".dae": lambda p: bpy.ops.wm.collada_import(filepath=p),
        ".abc": lambda p: bpy.ops.wm.alembic_import(filepath=p),
        ".usd": lambda p: bpy.ops.wm.usd_import(filepath=p),
        ".usda": lambda p: bpy.ops.wm.usd_import(filepath=p),
        ".usdc": lambda p: bpy.ops.wm.usd_import(filepath=p),
        ".usdz": lambda p: bpy.ops.wm.usd_import(filepath=p),
        ".x3d": lambda p: bpy.ops.import_scene.x3d(filepath=p),
        ".wrl": lambda p: bpy.ops.import_scene.x3d(filepath=p),
        ".svg": lambda p: bpy.ops.import_curve.svg(filepath=p),
    }
    if ext not in importers:
        print(f"unsupported extension: {ext} (enable the matching Blender add-on and add it here)")
        sys.exit(2)
    importers[ext](src)

bpy.ops.export_scene.gltf(filepath=dst, export_format="GLB", export_apply=True)
print(f"exported: {dst}")
