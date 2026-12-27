# The environment file: `<name>.tricorder` (2026-12-27)

One environment as one file. The Mac app shares it, the iPhone app and the Mac app open it, and Simulacra imports it as a
place its minds can walk in. `tricorder/share.py` is its only writer; this page is what a reader needs.

```bash
.venv/bin/python -m tricorder.pipeline export backyard            # work/exports/backyard.tricorder
.venv/bin/python -m tricorder.pipeline export backyard --asset model3d-2 --out ~/Desktop/yard.tricorder
```

It is made from one asset: the one you name, else the newest site plan, else the newest 3D model. Blender turns the preview
into a GLB the first time and it is kept as `preview.glb` in the asset's folder.

## What is in it

A zip whose entries are **stored**, never compressed (what is large in it is compressed already, and a reader needs no
inflater). No zip64, so it stays under 4 GB.

| entry | | |
|---|---|---|
| `environment.json` | always | the manifest, below |
| `model.usdz` | always | the textured preview mesh, for Apple's viewers |
| `model.glb` | always | the same mesh and texture, for everything else |
| `cover.jpg` | mostly | a small picture |
| `plan.json` | from a site plan | the plan's drawing, as the asset's `overlay.json` |
| `plan.jpg` | from a site plan | the orthomosaic, 3000 px at most |
| `plan.pdf` | from a site plan | the sheet |

**What is left out:** the videos, photos and frames, camera poses, dense clouds, run logs, paths and the environment's
notes. The names and descriptions of the things on the plan do go along, and so does what the place looks like.

## The manifest

```json
{
  "format": "tricorder.environment", "version": 1,
  "id": "yard", "name": "Yard", "created_at": "2026-12-19T10:00:00", "exported_at": "2026-12-27T08:00:00",
  "asset": {"id": "site_plan-1", "kind": "site_plan", "name": "Site Plan · r2", "created_at": "2026-12-20T10:00:00"},
  "metric": true, "scale_estimated": false,
  "bounds": {"min": [-7, -5, -0.1], "max": [7, 5, 4.7]}, "triangles": 300000,
  "things": [{"id": "e1", "name": "apple tree", "class": "tree", "shape": "polygon", "points": [[-2.9, 0.1], [-0.1, 0.1], [-0.1, 2.9]],
              "z": [0, 4.7], "height": 4.7, "area": 7.8, "color": "#6a8f4e", "description": "…", "minor": true}],
  "measurements": [{"a": [-6.2, 2.4], "b": [-4.2, 2.4], "meters": 2.0}],
  "files": ["model.usdz", "model.glb", "cover.jpg", "plan.json", "plan.jpg", "plan.pdf"]
}
```

- **Axes.** Everything in the manifest and in `plan.json` is `[x east, y north, z up]`. The two model files have y up, so a
  point `[x, y, z]` of the manifest is at `(x, z, -y)` in them.
- **`metric`** is true for a site plan: its units are metres. A 3D model without a plan has units of its own and says false;
  a reader must not call its lengths metres. `scale_estimated` is true when no tape measurement went into the scale.
- **`bounds`** hold everything in the mesh, stray fragments too. Photogrammetry leaves some far from the site, so frame a view
  on where most of the mesh is.
- **A thing's `class`** is one of wall, fence, window, door, stairs, area, tree, bush, object; `material` goes with an area.
  `minor` marks the small and the unsure ones, which the plan does not draw. Optional keys are left out when unknown.
- **`version`** goes up when a reader of the old one would get the new one wrong. A reader refuses a version it does not know;
  a key it does not know it ignores.
