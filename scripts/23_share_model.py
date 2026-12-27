"""Blender headless: the preview USDZ as a GLB, the form of the model that travels outside Apple's viewers.

    Blender --background --python scripts/23_share_model.py -- --usdz preview.usdz --out preview.glb

The same mesh and texture, in the same place: X east, Y up, Z south, in the preview's units (metres for a site plan).
Nothing is decimated here; the preview already is.
"""
import argparse
import sys
from pathlib import Path

import bpy

argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
ap = argparse.ArgumentParser(description=__doc__)
ap.add_argument("--usdz", required=True)
ap.add_argument("--out", required=True)
args = ap.parse_args(argv)

bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.wm.usd_import(filepath=str(Path(args.usdz).resolve()), import_cameras=False, import_lights=False, import_textures_mode="IMPORT_PACK")
meshes = [o for o in bpy.context.scene.objects if o.type == "MESH"]
if not meshes:
    sys.exit("no mesh in the preview")
for o in bpy.context.scene.objects:
    o.select_set(o.type == "MESH")
bpy.context.view_layer.objects.active = meshes[0]
bpy.ops.object.parent_clear(type="CLEAR_KEEP_TRANSFORM")
bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)     # so the accessors' bounds are the site's
out = Path(args.out).resolve()
bpy.ops.export_scene.gltf(filepath=str(out), export_format="GLB", use_selection=True, export_yup=True, export_animations=False,
                          export_image_format="JPEG", export_jpeg_quality=85)
print(f"wrote {out} ({out.stat().st_size / 1e6:.1f} MB)")
