"""The environment file (tricorder/share.py, docs/ENVIRONMENT_FILE.md), on an invented yard. No Blender needed: the GLB is already there.

    .venv/bin/python -m pytest tests          (pip install pytest)
"""
import json
import os
import struct
import zipfile

import pytest

from tricorder import models, share


def glb(points):
    body = b"".join(struct.pack("<3f", *p) for p in points)
    lo, hi = [min(c) for c in zip(*points)], [max(c) for c in zip(*points)]
    doc = json.dumps({"asset": {"version": "2.0"}, "buffers": [{"byteLength": len(body)}], "bufferViews": [{"buffer": 0, "byteLength": len(body)}],
                      "accessors": [{"bufferView": 0, "componentType": 5126, "count": len(points), "type": "VEC3", "min": lo, "max": hi}],
                      "meshes": [{"primitives": [{"attributes": {"POSITION": 0}}]}]}).encode()
    doc += b" " * (-len(doc) % 4)
    return (struct.pack("<4sII", b"glTF", 2, 28 + len(doc) + len(body)) + struct.pack("<I4s", len(doc), b"JSON") + doc
            + struct.pack("<I4s", len(body), b"BIN\0") + body)


@pytest.fixture
def yard(tmp_path, monkeypatch):
    monkeypatch.setattr(models, "ENVS", tmp_path / "environments")
    env = models.Environment("yard", "Made-up yard", "2026-01-01T10:00:00", notes="the key is under the pot")
    env.save()

    def asset(id, kind, when):
        a = models.Asset(id, env.id, kind, f"{kind} {id}", "r1", when)
        a.save()
        (a.dir / "preview.usdz").write_bytes(b"usdz")
        # X east, Y up, Z south: two metres east, one up, three north
        (a.dir / "preview.glb").write_bytes(glb([(0, 0, 0), (2, 0, 0), (0, 1, -3)]))
        os.utime(a.dir / "preview.usdz", (1, 1))
        return a

    model, plan = asset("model3d-2", "model3d", "2026-01-03T10:00:00"), asset("site_plan-1", "site_plan", "2026-01-02T10:00:00")
    (plan.dir / "transform.json").write_text(json.dumps({"estimated": True}))
    (plan.dir / "overlay.json").write_text(json.dumps({
        "elements": [{"id": "e1", "cls": "tree", "name": "plum", "shape": "point", "points": [[1, 2]], "z": [0, 3], "height_m": 3, "note": ""}],
        "measurements": [{"id": "1", "a": [0, 0], "b": [2, 0], "meters": 2.0}]}))
    # levelled at twice the model's units
    (model.dir / "transform_preview.json").write_text(json.dumps({"matrix": [[2, 0, 0, 0], [0, 2, 0, 0], [0, 0, 2, 1], [0, 0, 0, 1]]}))
    models.Recording("rec1", env.id, "Inventory", "2026-01-03T11:00:00", kind="marks", source={"generated": True, "frame": model.id},
                     items=[{"id": "e1", "cls": "bush", "name": "box", "shape": "line", "points": [[1, 2, 0], [3, 2, 1]], "area_m2": 4.0}]).save()
    return env, plan, model


def test_the_plan_is_shared_in_the_sites_metres(yard, tmp_path):
    path = share.export("yard", out=tmp_path / "yard.tricorder")
    info = share.read(path)
    assert info["asset"]["id"] == "site_plan-1" and info["metric"] and info["scale_estimated"]
    assert info["bounds"] == {"min": [0, 0, 0], "max": [2, 3, 1]} and info["triangles"] == 1
    assert info["things"][0]["name"] == "plum" and info["things"][0]["height"] == 3
    assert info["measurements"] == [{"a": [0, 0], "b": [2, 0], "meters": 2.0}]
    with zipfile.ZipFile(path) as z:
        assert z.namelist() == ["environment.json", *info["files"]] and set(info["files"]) == {"model.usdz", "model.glb", "plan.json"}
        assert {e.compress_type for e in z.infolist()} == {zipfile.ZIP_STORED}      # the phone's reader takes stored entries only
        assert b"under the pot" not in path.read_bytes()


def test_a_model_without_a_plan_says_it_is_not_metric(yard, tmp_path):
    info = share.read(share.export("yard", "model3d-2", tmp_path / "m.tricorder"))
    assert not info["metric"] and not info["scale_estimated"] and info["files"] == ["model.usdz", "model.glb"]
    box, = info["things"]
    assert box["points"] == [[2, 4], [6, 4]] and box["z"] == [1, 3] and "area" not in box


def test_what_cannot_be_shared_says_why(yard, tmp_path):
    env, plan, model = yard
    with pytest.raises(share.ShareError, match="no asset site_plan-9"):
        share.export("yard", "site_plan-9")
    for a in (plan, model):
        (a.dir / "preview.usdz").unlink()
    with pytest.raises(share.ShareError, match="Scan a recording"):
        share.export("yard")
    (tmp_path / "x.tricorder").write_text("hello")
    with pytest.raises(share.ShareError, match="not a Tricorder environment"):
        share.read(tmp_path / "x.tricorder")


def test_a_newer_file_is_refused(tmp_path):
    with zipfile.ZipFile(tmp_path / "n.tricorder", "w") as z:
        z.writestr("environment.json", json.dumps({"format": share.FORMAT, "version": 99}))
    with pytest.raises(share.ShareError, match="newer Tricorder"):
        share.read(tmp_path / "n.tricorder")
