"""One environment as one file: `<name>.tricorder`, what the app shares, the phone opens and Simulacra imports.

The format is written down in docs/ENVIRONMENT_FILE.md.  In short: a zip whose entries are stored, not compressed, with a
manifest (environment.json), the 3D model twice (model.usdz for Apple's viewers, model.glb for everything else) and, when it
is made from a site plan, the plan.  It carries the result, never the footage: no videos, frames, notes, camera poses or
paths leave this Mac with it.
"""
from __future__ import annotations

import json
import math
import os
import struct
import subprocess
import tempfile
import zipfile
from pathlib import Path
from typing import Any

from .models import ROOT, Asset, Environment, Recording, now, slugify

FORMAT = "tricorder.environment"
VERSION = 1
EXTENSION = ".tricorder"
EXPORTS = ROOT / "work" / "exports"
BLENDER = os.environ.get("BLENDER", "/Applications/Blender.app/Contents/MacOS/Blender")
GLB_SCRIPT = ROOT / "scripts" / "23_share_model.py"
PLAN_PIXELS = 3000                              # longest side of the plan picture
STORED_AT = (1980, 1, 1, 0, 0, 0)               # no clock in the zip: the same environment gives the same bytes


class ShareError(ValueError):
    """Why this environment can't be shared, in words for the person who asked."""


def _json(path: Path) -> dict:
    try:
        out = json.loads(path.read_text())
    except (OSError, ValueError):
        return {}
    return out if isinstance(out, dict) else {}


def _number(asset_id: str) -> int:
    digits = asset_id.rsplit("-", 1)[-1]
    return int(digits) if digits.isdigit() else 0


def pick_asset(env: Environment, asset_id: str | None = None) -> Asset:
    """The asset to share: the one asked for, else the newest site plan (true to scale), else the newest model."""
    if asset_id:
        try:
            asset = Asset.load(env.id, asset_id)
        except KeyError:
            raise ShareError(f"{env.name} has no asset {asset_id}.") from None
        if not (asset.dir / "preview.usdz").exists():
            raise ShareError(f"{asset.name} has no 3D preview yet. Run its preview stage first.")
        return asset
    assets = [Asset.load(env.id, a) for a in env.asset_ids()]
    ready = [a for a in assets if (a.dir / "preview.usdz").exists()]
    for kind in ("site_plan", "model3d"):
        of_kind = [a for a in ready if a.kind == kind]
        if of_kind:
            return max(of_kind, key=lambda a: (a.created_at, _number(a.id)))
    raise ShareError(f"{env.name} has no 3D model to share yet. Scan a recording first.")


# ---------------------------------------------------------------- the model

def glb_bounds(path: Path) -> tuple[list[float], list[float], int]:
    """(min, max, triangles) of a GLB in its own axes (X east, Y up, Z south), from the accessors' own bounds."""
    with open(path, "rb") as f:
        magic, _, _ = struct.unpack("<4sII", f.read(12))
        size, kind = struct.unpack("<I4s", f.read(8))
        if magic != b"glTF" or kind != b"JSON":
            raise ShareError(f"{path.name} is not a GLB.")
        doc = json.loads(f.read(size))
    lo, hi, triangles = [math.inf] * 3, [-math.inf] * 3, 0
    for mesh in doc.get("meshes", []):
        for prim in mesh["primitives"]:
            pos = doc["accessors"][prim["attributes"]["POSITION"]]
            lo = [min(a, b) for a, b in zip(lo, pos["min"])]
            hi = [max(a, b) for a, b in zip(hi, pos["max"])]
            count = doc["accessors"][prim["indices"]]["count"] if "indices" in prim else pos["count"]
            triangles += count // 3
    if not triangles:
        raise ShareError("The 3D preview has no surface in it.")
    return lo, hi, triangles


def model_glb(asset: Asset) -> Path:
    """The asset's preview as a GLB, made by Blender once and kept beside the USDZ."""
    usdz, glb = asset.dir / "preview.usdz", asset.dir / "preview.glb"
    if glb.exists() and glb.stat().st_mtime >= usdz.stat().st_mtime:
        return glb
    if not os.access(BLENDER, os.X_OK):
        raise ShareError(f"Blender turns the model into a shareable one, and it was not found at {BLENDER}.")
    fresh = asset.dir / "preview.partial.glb"
    done = subprocess.run([BLENDER, "--background", "--python-exit-code", "1", "--python", str(GLB_SCRIPT), "--",
                           "--usdz", str(usdz), "--out", str(fresh)], capture_output=True, text=True)
    if done.returncode or not fresh.exists():
        fresh.unlink(missing_ok=True)
        tail = " ".join((done.stderr or done.stdout).strip().splitlines()[-3:])
        raise ShareError(f"Blender could not convert the model: {tail}")
    os.replace(fresh, glb)
    return glb


# ---------------------------------------------------------------- what is in it

def _thing(id: str, name: str, cls: str, shape: str, points: list, z: list, **more: Any) -> dict:
    out = {"id": id, "name": name, "class": cls, "shape": shape,
           "points": [[round(float(p[0]), 3), round(float(p[1]), 3)] for p in points],
           "z": [round(float(z[0]), 3), round(float(z[1]), 3)]}
    out.update({k: v for k, v in more.items() if v not in (None, "", False)})
    return out


def plan_things(overlay: dict) -> list[dict]:
    """A site plan's named elements, already in the site's metres."""
    out = []
    for e in overlay.get("elements") or []:
        if not e.get("points"):
            continue
        z = e.get("z") or [0.0, 0.0]
        out.append(_thing(e["id"], e.get("name") or e.get("cls", "object"), e.get("cls", "object"), e.get("shape", "polygon"), e["points"], z,
                          material=e.get("material"), height=e.get("height_m"), length=e.get("length_m"), area=e.get("area_m2"),
                          color=e.get("color"), description=e.get("description"), minor=e.get("minor")))
    return out


def model_things(env: Environment, asset: Asset) -> list[dict]:
    """A model without a plan: the newest inventory made on its frame, moved into the preview's axes."""
    matrix = _json(asset.dir / "transform_preview.json").get("matrix")
    if not matrix:
        return []
    newest = None
    for rid in env.recording_ids():
        rec = Recording.load(env.id, rid)
        if rec.kind == "marks" and rec.source.get("generated") and rec.source.get("frame") == (asset.frame or asset.id):
            newest = rec
    gone, out = set(asset.removed_entities), []
    for it in newest.items if newest else []:
        if not it.get("points") or it["id"] in gone:
            continue
        pts = [[sum(row[k] * v for k, v in enumerate([*p, 1.0])) for row in matrix[:3]] for p in it["points"]]
        z = [min(p[2] for p in pts), max(p[2] for p in pts)]
        # its metres come from an estimated scale and the model has none, so only the outline goes along
        out.append(_thing(it["id"], it.get("name") or it.get("cls", "object"), it.get("cls", "object"), it.get("shape", "polygon"), pts, z,
                          material=it.get("material"), color=it.get("color"), description=it.get("note")))
    return out


def _plan_picture(src: Path, dst: Path) -> bool:
    from .metrics import make_thumbnail
    return src.exists() and make_thumbnail(src, dst, PLAN_PIXELS)


def manifest(env: Environment, asset: Asset, bounds: tuple[list[float], list[float], int], overlay: dict) -> dict:
    lo, hi, triangles = bounds
    metric = asset.kind == "site_plan"
    return {
        "format": FORMAT, "version": VERSION,
        "id": env.id, "name": env.name, "created_at": env.created_at, "exported_at": now(),
        "asset": {"id": asset.id, "kind": asset.kind, "name": asset.name, "created_at": asset.created_at},
        "metric": metric, "scale_estimated": bool(metric and _json(asset.dir / "transform.json").get("estimated")),
        # the site's axes: x east, y north, z up. The model files have y up, so there z is south.
        "bounds": {"min": [round(lo[0], 3), round(-hi[2], 3), round(lo[1], 3)], "max": [round(hi[0], 3), round(-lo[2], 3), round(hi[1], 3)]},
        "triangles": triangles,
        "things": plan_things(overlay) if metric else model_things(env, asset),
        "measurements": [{"a": m["a"], "b": m["b"], "meters": m["meters"], **({"note": m["note"]} if m.get("note") else {})}
                         for m in overlay.get("measurements") or [] if m.get("a") and m.get("b") and m.get("meters") is not None],
    }


# ---------------------------------------------------------------- the file

def export(env_id: str, asset_id: str | None = None, out: Path | None = None) -> Path:
    """Write the environment's file and return where it is."""
    env = Environment.load(env_id)
    asset = pick_asset(env, asset_id)
    glb = model_glb(asset)
    overlay = _json(asset.dir / "overlay.json") if asset.kind == "site_plan" else {}
    info = manifest(env, asset, glb_bounds(glb), overlay)
    out = Path(out) if out else EXPORTS / f"{slugify(env.name)}{EXTENSION}"
    out.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out.parent) as tmp:
        files: list[tuple[str, Path]] = [("model.usdz", asset.dir / "preview.usdz"), ("model.glb", glb)]
        if (asset.dir / "thumb.jpg").exists():
            files.append(("cover.jpg", asset.dir / "thumb.jpg"))
        if overlay:
            files.append(("plan.json", asset.dir / "overlay.json"))
            picture = Path(tmp) / "plan.jpg"
            if _plan_picture(asset.dir / "orthomosaic.png", picture):
                files.append(("plan.jpg", picture))
            if (asset.dir / "site_plan.pdf").exists():
                files.append(("plan.pdf", asset.dir / "site_plan.pdf"))
        info["files"] = [name for name, _ in files]
        part = Path(tmp) / "environment.zip"
        with zipfile.ZipFile(part, "w", zipfile.ZIP_STORED, allowZip64=False) as z:
            z.writestr(zipfile.ZipInfo("environment.json", STORED_AT), json.dumps(info, ensure_ascii=False, indent=1))
            for name, src in files:
                with open(src, "rb") as f, z.open(zipfile.ZipInfo(name, STORED_AT), "w") as dst:
                    while chunk := f.read(1 << 20):
                        dst.write(chunk)
        os.replace(part, out)
    return out


def read(path: Path) -> dict:
    """The manifest of an environment file. ShareError if it isn't one, or a newer kind than this one knows."""
    try:
        with zipfile.ZipFile(path) as z:
            info = json.loads(z.read("environment.json"))
    except (OSError, KeyError, ValueError, zipfile.BadZipFile):
        raise ShareError(f"{Path(path).name} is not a Tricorder environment.") from None
    if not isinstance(info, dict) or info.get("format") != FORMAT:
        raise ShareError(f"{Path(path).name} is not a Tricorder environment.")
    if int(info.get("version", 0)) > VERSION:
        raise ShareError(f"{Path(path).name} was made by a newer Tricorder.")
    return info
