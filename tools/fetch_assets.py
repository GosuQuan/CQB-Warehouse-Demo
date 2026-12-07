#!/usr/bin/env python3
"""
fetch_assets.py -- reproducible asset fetcher for the CQB Warehouse Demo.

Fetches (all Poly Haven assets are CC0):
  * Poly Haven glTF models  -> game/assets/models/props/<id>/<id>.gltf (+ side files)
  * Poly Haven PBR textures -> game/assets/textures/<id>/<id>_<map>.jpg
  * Poly Haven HDRIs        -> game/assets/hdri/<id>_2k.hdr
  * three.js Soldier.glb    -> game/assets/models/enemy/Soldier.glb

Writes:
  * game/assets/models/props/manifest.json    (world-space AABB, triangles, node lists)
  * game/assets/models/enemy/soldier_info.json (animations, bones, AABB, triangles)
  * game/assets/CREDITS.md

Re-running skips files that already exist and are non-empty.

Usage:
    python tools/fetch_assets.py
    python tools/fetch_assets.py --only models
    python tools/fetch_assets.py --only models textures hdri enemy manifest
"""

from __future__ import annotations

import argparse
import json
import math
import os
import struct
import sys
import time
import urllib.parse
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import numpy as np

# --------------------------------------------------------------------------- paths

ROOT = Path(__file__).resolve().parent.parent
ASSETS = ROOT / "game" / "assets"
PROPS_DIR = ASSETS / "models" / "props"
ENEMY_DIR = ASSETS / "models" / "enemy"
TEX_DIR = ASSETS / "textures"
HDRI_DIR = ASSETS / "hdri"
CREDITS = ASSETS / "CREDITS.md"
TOOLS = ROOT / "tools"

PH_FILES_API = "https://api.polyhaven.com/files/"
SOLDIER_URL = (
    "https://raw.githubusercontent.com/mrdoob/three.js/dev/examples/models/gltf/Soldier.glb"
)
SOLDIER_PAGE = "https://github.com/mrdoob/three.js/tree/dev/examples/models/gltf"
USER_AGENT = "polyhaven-cqb-asset-fetch/1.0"

# --------------------------------------------------------------------------- asset lists

MODEL_IDS = [
    "Barrel_01", "Barrel_02", "barrel_03",
    "concrete_road_barrier", "concrete_road_barrier_02",
    "wooden_crate_01", "wooden_crate_02",
    "old_military_crate", "wooden_military_crate",
    "ammo_box",
    "metal_jerrycan", "metal_jerrycan_green",
    "propane_tank", "small_lpg_tank",
    "portable_generator",
    "power_box_01", "utility_box_01", "utility_box_02",
    "hanging_industrial_lamp", "industrial_caged_sconce", "industrial_wall_lamp",
    "industrial_storage_cart",
    "metal_tool_chest", "metal_toolbox", "metal_trash_can",
    "plastic_crate_01", "cardboard_box_01",
    "old_tyre",
    "worn_metal_rack", "painted_wooden_shelves",
    "ladder_sectioned_01",
    "modular_industrial_pipes_01",
    "tool_cart",
    "industrial_pastic_container", "plastic_jerrycan",
    "wooden_barrels_01",
    "metal_office_desk", "metal_stool_01",
]

TEXTURE_SPECS = [
    # (id, preferred resolution)
    ("concrete_floor_worn_001", "2k"), ("hangar_concrete_floor", "2k"),
    ("garage_floor", "2k"), ("corrugated_iron_02", "2k"),
    ("rusty_corrugated_iron", "2k"), ("painted_concrete", "2k"),
    ("factory_brick", "2k"), ("painted_brick", "2k"),
    ("metal_plate", "2k"), ("metal_plate_02", "2k"),
    ("blue_metal_plate", "2k"), ("rusty_metal_02", "2k"),
    ("green_metal_rust", "2k"), ("rusty_painted_metal", "2k"),
    ("painted_metal_shutter", "2k"), ("metal_grate_rusty", "2k"),
    ("dark_wooden_planks", "2k"), ("brown_planks_05", "2k"),
    ("denim_fabric_05", "1k"), ("rubber_tiles", "1k"),
]

# API channel name -> output filename suffix
MAP_SPECS = [
    ("Diffuse", "diff"), ("nor_gl", "nor_gl"), ("Rough", "rough"),
    ("AO", "ao"), ("Displacement", "disp"), ("arm", "arm"),
]

HDRI_IDS = ["empty_warehouse_01", "industrial_workshop_foundry"]


# --------------------------------------------------------------------------- net

def http_get(url: str, retries: int = 4, timeout: int = 120) -> bytes:
    last = None
    for attempt in range(retries):
        try:
            req = urllib.request.Request(
                url, headers={"User-Agent": USER_AGENT, "Accept": "*/*"}
            )
            with urllib.request.urlopen(req, timeout=timeout) as resp:
                return resp.read()
        except Exception as exc:
            last = exc
            if attempt + 1 < retries:
                time.sleep(1.5 * (2 ** attempt))
    raise last


def fetch_json(url: str) -> dict:
    return json.loads(http_get(url).decode("utf-8"))


def download_file(url: str, dest: Path, retries: int = 4) -> tuple:
    """Download to dest. Returns (ok, message). Skips existing non-empty files."""
    if dest.exists() and dest.stat().st_size > 0:
        return True, "skipped (already present)"
    dest.parent.mkdir(parents=True, exist_ok=True)
    try:
        data = http_get(url, retries=retries)
    except Exception as exc:
        return False, "%s: %s" % (type(exc).__name__, exc)
    if not data:
        return False, "empty response body"
    tmp = dest.with_name(dest.name + ".part")
    tmp.write_bytes(data)
    os.replace(str(tmp), str(dest))
    return True, "%d bytes" % len(data)


def res_rank(res: str) -> int:
    digits = "".join(ch for ch in res if ch.isdigit())
    return int(digits) if digits else 9999


def pick_res(available: dict, preferred: str):
    """Preferred resolution if present, else the smallest available one."""
    if not available:
        return None
    if preferred in available:
        return preferred
    return min(available.keys(), key=res_rank)


def rel(p: Path) -> str:
    return p.relative_to(ROOT).as_posix()


# --------------------------------------------------------------------------- fetchers

def fetch_model(mid: str) -> dict:
    out = {"id": mid, "ok": False, "res": None, "files": [], "errors": []}
    try:
        data = fetch_json(PH_FILES_API + urllib.parse.quote(mid))
    except Exception as exc:
        out["errors"].append("files API failed: %s: %s" % (type(exc).__name__, exc))
        return out

    gltf_block = data.get("gltf")
    if not gltf_block:
        out["errors"].append("no 'gltf' entry in files API")
        return out

    res = pick_res(gltf_block, "1k")
    if res is None:
        out["errors"].append("'gltf' entry has no resolutions")
        return out
    entry = gltf_block[res].get("gltf")
    if not entry or not entry.get("url"):
        out["errors"].append("no gltf format at resolution %s" % res)
        return out
    out["res"] = res

    out_dir = PROPS_DIR / mid
    targets = [(entry["url"], out_dir / ("%s.gltf" % mid))]
    for rpath, info in (entry.get("include") or {}).items():
        url = (info or {}).get("url")
        targets.append((url, out_dir / rpath))

    ok = True
    for url, dest in targets:
        if not url:
            out["errors"].append("no download url for %s" % rel(dest))
            ok = False
            continue
        good, msg = download_file(url, dest)
        out["files"].append({"path": rel(dest), "ok": good, "msg": msg})
        if not good:
            ok = False
            out["errors"].append("%s: %s" % (rel(dest), msg))
    out["ok"] = ok
    return out


def fetch_texture(tid: str, preferred: str) -> dict:
    out = {"id": tid, "res_request": preferred, "ok": False, "maps": [], "errors": []}
    try:
        data = fetch_json(PH_FILES_API + urllib.parse.quote(tid))
    except Exception as exc:
        out["errors"].append("files API failed: %s: %s" % (type(exc).__name__, exc))
        return out

    out_dir = TEX_DIR / tid
    for key, short in MAP_SPECS:
        chan = data.get(key)
        if not chan:
            continue
        res = pick_res(chan, preferred)
        if res is None:
            out["errors"].append("%s: no resolutions" % key)
            continue
        fmts = chan[res] or {}
        fmt = "jpg" if "jpg" in fmts else ("png" if "png" in fmts else None)
        if fmt is None:
            out["errors"].append(
                "%s: no jpg/png at %s (formats: %s)" % (key, res, sorted(fmts.keys()))
            )
            continue
        url = (fmts[fmt] or {}).get("url")
        if not url:
            out["errors"].append("%s: missing url at %s/%s" % (key, res, fmt))
            continue
        dest = out_dir / ("%s_%s.%s" % (tid, short, fmt))
        good, msg = download_file(url, dest)
        out["maps"].append(
            {"channel": key, "file": short, "res": res, "fmt": fmt,
             "path": rel(dest), "ok": good, "msg": msg}
        )
        if not good:
            out["errors"].append("%s: %s" % (rel(dest), msg))
    out["ok"] = bool(out["maps"]) and all(m["ok"] for m in out["maps"])
    return out


def fetch_hdri(hid: str) -> dict:
    out = {"id": hid, "ok": False, "res": None, "files": [], "errors": []}
    try:
        data = fetch_json(PH_FILES_API + urllib.parse.quote(hid))
    except Exception as exc:
        out["errors"].append("files API failed: %s: %s" % (type(exc).__name__, exc))
        return out

    block = data.get("hdri")
    if not block:
        out["errors"].append("no 'hdri' entry in files API")
        return out
    res = pick_res(block, "2k")
    if res is None:
        out["errors"].append("'hdri' entry has no resolutions")
        return out
    fmts = block[res] or {}
    if "hdr" not in fmts:
        out["errors"].append("no hdr format at %s (formats: %s)" % (res, sorted(fmts)))
        return out
    out["res"] = res
    name = "%s_2k.hdr" % hid if res == "2k" else "%s_%s.hdr" % (hid, res)
    dest = HDRI_DIR / name
    good, msg = download_file(fmts["hdr"]["url"], dest)
    out["files"].append({"path": rel(dest), "ok": good, "msg": msg})
    if not good:
        out["errors"].append("%s: %s" % (rel(dest), msg))
    out["ok"] = good
    return out


def fetch_soldier() -> dict:
    out = {"id": "Soldier.glb", "ok": False, "files": [], "errors": []}
    dest = ENEMY_DIR / "Soldier.glb"
    good, msg = download_file(SOLDIER_URL, dest)
    out["files"].append({"path": rel(dest), "ok": good, "msg": msg})
    if not good:
        out["errors"].append("%s: %s" % (rel(dest), msg))
    out["ok"] = good
    return out


# --------------------------------------------------------------------------- glTF math

def quat_to_mat(q) -> np.ndarray:
    x, y, z, w = [float(v) for v in q]
    n = math.sqrt(x * x + y * y + z * z + w * w)
    if n == 0.0:
        return np.eye(3)
    x, y, z, w = x / n, y / n, z / n, w / n
    return np.array([
        [1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
        [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
        [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)],
    ], dtype=float)


def node_local_matrix(node: dict) -> np.ndarray:
    if "matrix" in node:
        m = [float(v) for v in node["matrix"]]
        return np.array([
            [m[0], m[4], m[8], m[12]],
            [m[1], m[5], m[9], m[13]],
            [m[2], m[6], m[10], m[14]],
            [m[3], m[7], m[11], m[15]],
        ], dtype=float)
    t = [float(v) for v in node.get("translation", [0.0, 0.0, 0.0])]
    r = [float(v) for v in node.get("rotation", [0.0, 0.0, 0.0, 1.0])]
    s = [float(v) for v in node.get("scale", [1.0, 1.0, 1.0])]
    T = np.array([[1, 0, 0, t[0]], [0, 1, 0, t[1]], [0, 0, 1, t[2]], [0, 0, 0, 1]], dtype=float)
    R4 = np.eye(4)
    R4[:3, :3] = quat_to_mat(r)
    S4 = np.diag([s[0], s[1], s[2], 1.0])
    return T @ R4 @ S4


def world_matrices(gltf: dict) -> list:
    nodes = gltf.get("nodes", [])
    parent = {}
    for i, n in enumerate(nodes):
        for c in n.get("children", []):
            parent[c] = i
    cache = {}

    def resolve(i: int) -> np.ndarray:
        if i in cache:
            return cache[i]
        local = node_local_matrix(nodes[i])
        p = parent.get(i)
        w = local if p is None else resolve(p) @ local
        cache[i] = w
        return w

    return [resolve(i) for i in range(len(nodes))]


def node_name(nodes: list, idx: int) -> str:
    nm = nodes[idx].get("name")
    return nm if nm else "node_%d" % idx


def scene_aabb(gltf: dict):
    """World-space AABB over every mesh primitive POSITION accessor min/max."""
    nodes = gltf.get("nodes", [])
    meshes = gltf.get("meshes", [])
    accessors = gltf.get("accessors", [])
    world = world_matrices(gltf)
    pts = []
    for ni, node in enumerate(nodes):
        if "mesh" not in node:
            continue
        mesh = meshes[node["mesh"]]
        for prim in mesh.get("primitives", []):
            pos = prim.get("attributes", {}).get("POSITION")
            if pos is None:
                continue
            acc = accessors[pos]
            if "min" not in acc or "max" not in acc:
                continue
            lo = np.array([float(v) for v in acc["min"]])
            hi = np.array([float(v) for v in acc["max"]])
            M = world[ni]
            for cx in (lo[0], hi[0]):
                for cy in (lo[1], hi[1]):
                    for cz in (lo[2], hi[2]):
                        w = M @ np.array([cx, cy, cz, 1.0])
                        pts.append(w[:3])
    if not pts:
        return [0.0, 0.0, 0.0], [0.0, 0.0, 0.0]
    arr = np.array(pts)
    return arr.min(axis=0).tolist(), arr.max(axis=0).tolist()


def scene_triangles(gltf: dict) -> int:
    meshes = gltf.get("meshes", [])
    accessors = gltf.get("accessors", [])
    tris = 0
    for mesh in meshes:
        for prim in mesh.get("primitives", []):
            if "indices" in prim:
                tris += int(accessors[prim["indices"]]["count"]) // 3
            else:
                pos = prim.get("attributes", {}).get("POSITION")
                if pos is not None:
                    tris += int(accessors[pos]["count"]) // 3
    return tris


def r5(v) -> list:
    return [round(float(x), 5) for x in v]


# --------------------------------------------------------------------------- manifest

def build_manifest() -> dict:
    manifest = {}
    problems = []
    for mid in MODEL_IDS:
        gpath = PROPS_DIR / mid / ("%s.gltf" % mid)
        if not gpath.exists() or gpath.stat().st_size == 0:
            problems.append("%s: missing %s" % (mid, rel(gpath)))
            continue
        try:
            gltf = json.loads(gpath.read_text(encoding="utf-8"))
        except Exception as exc:
            problems.append("%s: unreadable gltf: %s" % (mid, exc))
            continue
        nodes = gltf.get("nodes", [])
        aabb_min, aabb_max = scene_aabb(gltf)
        mesh_nodes = [node_name(nodes, i) for i, n in enumerate(nodes) if "mesh" in n]
        manifest[mid] = {
            "file": "res://assets/models/props/%s/%s.gltf" % (mid, mid),
            "aabb_min": r5(aabb_min),
            "aabb_max": r5(aabb_max),
            "size": r5([b - a for a, b in zip(aabb_min, aabb_max)]),
            "triangles": scene_triangles(gltf),
            "nodes": [node_name(nodes, i) for i in range(len(nodes))],
            "mesh_nodes": mesh_nodes,
        }
    return {"manifest": manifest, "problems": problems}


def load_glb_json(path: Path) -> dict:
    raw = path.read_bytes()
    if len(raw) < 12:
        raise ValueError("file too short to be a GLB")
    magic, version, total = struct.unpack("<III", raw[:12])
    if magic != 0x46546C67:
        raise ValueError("bad GLB magic 0x%08X" % magic)
    off = 12
    js = None
    while off + 8 <= min(total, len(raw)):
        clen, ctype = struct.unpack("<II", raw[off:off + 8])
        cdata = raw[off + 8:off + 8 + clen]
        if ctype == 0x4E4F534A:
            js = json.loads(cdata.decode("utf-8"))
        off += 8 + clen
    if js is None:
        raise ValueError("no JSON chunk in GLB")
    return js


def build_soldier_info() -> dict:
    path = ENEMY_DIR / "Soldier.glb"
    gltf = load_glb_json(path)
    nodes = gltf.get("nodes", [])
    accessors = gltf.get("accessors", [])

    animations = []
    for i, anim in enumerate(gltf.get("animations", [])):
        dur = 0.0
        for samp in anim.get("samplers", []):
            inp = samp.get("input")
            if inp is None:
                continue
            acc = accessors[inp]
            if "max" in acc and acc["max"]:
                dur = max(dur, float(acc["max"][0]))
        animations.append({"name": anim.get("name") or ("animation_%d" % i),
                           "duration": round(dur, 6)})

    bones = []
    skins = []
    for si, skin in enumerate(gltf.get("skins", [])):
        joints = [node_name(nodes, j) for j in skin.get("joints", [])]
        skins.append({"index": si, "joint_count": len(joints), "joints": joints})
        for nm in joints:
            bones.append(nm)
    bones_unique = []
    for nm in bones:
        if nm not in bones_unique:
            bones_unique.append(nm)

    aabb_min, aabb_max = scene_aabb(gltf)
    return {
        "animations": animations,
        "bones": bones,
        "bones_unique": bones_unique,
        "skins": skins,
        "meshes": len(gltf.get("meshes", [])),
        "aabb_min": r5(aabb_min),
        "aabb_max": r5(aabb_max),
        "triangles": scene_triangles(gltf),
    }


# --------------------------------------------------------------------------- credits

def load_catalog(name: str) -> dict:
    p = TOOLS / name
    if not p.exists():
        return {}
    try:
        return json.loads(p.read_text(encoding="utf-8"))
    except Exception:
        return {}


def authors_of(catalog: dict, aid: str) -> str:
    entry = catalog.get(aid) or {}
    authors = entry.get("authors") or []
    if isinstance(authors, dict):
        authors = [authors]
    names = []
    for a in authors:
        if isinstance(a, dict):
            names.append(str(a.get("name", "")).strip())
        else:
            names.append(str(a).strip())
    names = [n for n in names if n]
    return ", ".join(names) if names else "Poly Haven"


def write_credits(model_results, tex_results, hdri_results, enemy_ok) -> None:
    if not model_results:
        model_results = [{"id": m, "res": "1k"} for m in MODEL_IDS]
    if not tex_results:
        tex_results = [{"id": t[0]} for t in TEXTURE_SPECS]
    if not hdri_results:
        hdri_results = [{"id": h} for h in HDRI_IDS]

    mc = load_catalog("ph_models.json")
    tc = load_catalog("ph_textures.json")
    hc = load_catalog("ph_hdris.json")

    lines = []
    lines.append("# Asset Credits")
    lines.append("")
    lines.append("All Poly Haven assets are released under the "
                 "[CC0 1.0 Universal (CC0 1.0)](https://creativecommons.org/publicdomain/zero/1.0/) "
                 "public domain dedication.")
    lines.append("Poly Haven home: <https://polyhaven.com/>")
    lines.append("")
    lines.append("## Models (Poly Haven, glTF + 1k textures)")
    lines.append("")
    lines.append("| id | type | source | license | authors |")
    lines.append("| --- | --- | --- | --- | --- |")
    for r in model_results:
        mid = r["id"]
        lines.append("| `%s` | model (glTF %s) | <https://polyhaven.com/a/%s> | CC0 | %s |"
                     % (mid, r.get("res") or "?", mid, authors_of(mc, mid)))
    lines.append("")
    lines.append("## PBR textures (Poly Haven)")
    lines.append("")
    lines.append("| id | type | source | license | authors |")
    lines.append("| --- | --- | --- | --- | --- |")
    for r in tex_results:
        tid = r["id"]
        lines.append("| `%s` | texture (PBR maps) | <https://polyhaven.com/a/%s> | CC0 | %s |"
                     % (tid, tid, authors_of(tc, tid)))
    lines.append("")
    lines.append("## HDRIs (Poly Haven)")
    lines.append("")
    lines.append("| id | type | source | license | authors |")
    lines.append("| --- | --- | --- | --- | --- |")
    for r in hdri_results:
        hid = r["id"]
        lines.append("| `%s` | HDRI (.hdr) | <https://polyhaven.com/a/%s> | CC0 | %s |"
                     % (hid, hid, authors_of(hc, hid)))
    lines.append("")
    lines.append("## Enemy character")
    lines.append("")
    lines.append("| file | type | source | license |")
    lines.append("| --- | --- | --- | --- |")
    lines.append("| `res://assets/models/enemy/Soldier.glb` | animated humanoid | "
                 "three.js example repository: <%s> | three.js repository is MIT licensed; "
                 "the `Soldier` model originates from Mixamo (Adobe Mixamo terms apply) |"
                 % SOLDIER_PAGE)
    lines.append("")
    lines.append("Direct download used by `tools/fetch_assets.py`:")
    lines.append("")
    lines.append("- `%s`" % SOLDIER_URL)
    lines.append("")
    lines.append("## Audio (bundled in `game/assets/audio/`, not fetched by this script)")
    lines.append("")
    lines.append("| asset | source | license | attribution required |")
    lines.append("| --- | --- | --- | --- |")
    lines.append("| Rifle / shotgun report, pistol shell bounce, bullet whiz | "
                 "OpenGameArt - \"Chaingun, pistol, rifle, shotgun shots\" | CC BY 3.0 | "
                 "Sounds (c) by Michel Baradari - apollo-music.de |")
    lines.append("| Impacts: stone / metal / wood / flesh | "
                 "OpenGameArt - \"Impact\" (qubodupImpact) | CC0 | - |")
    lines.append("| Suppressed pistol report | "
                 "OpenGameArt - \"Hollywood-style pistol silencer sound effect\" | CC0 | - |")
    lines.append("| Magazine out / magazine in / bolt rack | "
                 "OpenGameArt - \"Gun Reload Sound Effects\" | CC0 | - |")
    lines.append("| Footsteps: tunnel / heels / stones | "
                 "Mixkit Sound Effects | Mixkit Sound Effects Free License | - |")
    lines.append("")
    lines.append("Sounds (c) by Michel Baradari - apollo-music.de")
    lines.append("")
    lines.append("## Fetch tooling")
    lines.append("")
    lines.append("`tools/fetch_assets.py` downloads every asset above from the "
                 "Poly Haven files API (`https://api.polyhaven.com/files/<id>`) and the "
                 "three.js raw file endpoint. Re-running it skips files already present.")
    lines.append("")

    CREDITS.parent.mkdir(parents=True, exist_ok=True)
    CREDITS.write_text("\n".join(lines), encoding="utf-8")


# --------------------------------------------------------------------------- validation

def validate() -> dict:
    rep = {"gltf_refs": [], "missing_refs": [], "empty_files": [], "checked_files": 0}
    for mid in MODEL_IDS:
        gpath = PROPS_DIR / mid / ("%s.gltf" % mid)
        if not gpath.exists():
            rep["missing_refs"].append("%s: gltf missing" % mid)
            continue
        gltf = json.loads(gpath.read_text(encoding="utf-8"))
        uris = []
        for buf in gltf.get("buffers", []):
            if buf.get("uri"):
                uris.append(buf["uri"])
        for img in gltf.get("images", []):
            if img.get("uri"):
                uris.append(img["uri"])
        for uri in uris:
            if uri.startswith("data:"):
                continue
            local = (gpath.parent / urllib.parse.unquote(uri)).resolve()
            if local.exists() and local.stat().st_size > 0:
                rep["gltf_refs"].append({"model": mid, "uri": uri, "ok": True})
            else:
                rep["gltf_refs"].append({"model": mid, "uri": uri, "ok": False})
                rep["missing_refs"].append("%s: %s" % (mid, uri))

    for base in (PROPS_DIR, TEX_DIR, HDRI_DIR, ENEMY_DIR):
        if not base.exists():
            continue
        for p in base.rglob("*"):
            if p.is_file():
                rep["checked_files"] += 1
                if p.stat().st_size == 0:
                    rep["empty_files"].append(rel(p))
    return rep


# --------------------------------------------------------------------------- main

def run_parallel(fn, items, jobs=8):
    results = []
    with ThreadPoolExecutor(max_workers=jobs) as ex:
        for res in ex.map(fn, items):
            results.append(res)
    return results


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--only", nargs="*", default=["all"],
                    choices=["all", "models", "textures", "hdri", "enemy", "manifest"])
    ap.add_argument("--jobs", type=int, default=8)
    args = ap.parse_args()
    only = set(args.only)
    if "all" in only:
        only = {"models", "textures", "hdri", "enemy", "manifest"}

    for d in (PROPS_DIR, ENEMY_DIR, TEX_DIR, HDRI_DIR):
        d.mkdir(parents=True, exist_ok=True)

    model_results, tex_results, hdri_results, enemy_result = [], [], [], None

    if "models" in only:
        print("[models] fetching %d ids ..." % len(MODEL_IDS), flush=True)
        model_results = run_parallel(fetch_model, MODEL_IDS, args.jobs)
        ok = sum(1 for r in model_results if r["ok"])
        print("[models] ok=%d fail=%d" % (ok, len(model_results) - ok), flush=True)
        for r in model_results:
            if not r["ok"]:
                print("  FAIL %s -> %s" % (r["id"], "; ".join(r["errors"])), flush=True)

    if "textures" in only:
        print("[textures] fetching %d ids ..." % len(TEXTURE_SPECS), flush=True)
        tex_results = run_parallel(
            lambda s: fetch_texture(s[0], s[1]), TEXTURE_SPECS, args.jobs)
        ok = sum(1 for r in tex_results if r["ok"])
        print("[textures] ok=%d fail=%d" % (ok, len(tex_results) - ok), flush=True)
        for r in tex_results:
            if not r["ok"]:
                print("  FAIL %s -> %s" % (r["id"], "; ".join(r["errors"])), flush=True)

    if "hdri" in only:
        print("[hdri] fetching %d ids ..." % len(HDRI_IDS), flush=True)
        hdri_results = run_parallel(fetch_hdri, HDRI_IDS, args.jobs)
        for r in hdri_results:
            if not r["ok"]:
                print("  FAIL %s -> %s" % (r["id"], "; ".join(r["errors"])), flush=True)

    if "enemy" in only:
        print("[enemy] fetching Soldier.glb ...", flush=True)
        enemy_result = fetch_soldier()
        if not enemy_result["ok"]:
            print("  FAIL Soldier.glb -> %s" % "; ".join(enemy_result["errors"]), flush=True)

    if "manifest" in only:
        built = build_manifest()
        mpath = PROPS_DIR / "manifest.json"
        mpath.write_text(
            json.dumps(built["manifest"], indent=2, ensure_ascii=False) + "\n",
            encoding="utf-8")
        print("[manifest] wrote %s (%d models)" % (rel(mpath), len(built["manifest"])),
              flush=True)
        for p in built["problems"]:
            print("  PROBLEM %s" % p, flush=True)

        spath = ENEMY_DIR / "soldier_info.json"
        if (ENEMY_DIR / "Soldier.glb").exists():
            info = build_soldier_info()
            spath.write_text(json.dumps(info, indent=2, ensure_ascii=False) + "\n",
                             encoding="utf-8")
            print("[soldier] wrote %s (bones=%d animations=%d)"
                  % (rel(spath), len(info["bones"]), len(info["animations"])), flush=True)
        else:
            print("[soldier] Soldier.glb missing, skipped", flush=True)

        write_credits(model_results, tex_results, hdri_results,
                      bool(enemy_result and enemy_result["ok"]))

    print("[validate] checking gltf references ...", flush=True)
    rep = validate()
    print("  gltf external uris checked: %d" % len(rep["gltf_refs"]), flush=True)
    print("  missing refs: %d" % len(rep["missing_refs"]), flush=True)
    for m in rep["missing_refs"]:
        print("    MISSING %s" % m, flush=True)
    print("  files scanned: %d, empty: %d" % (rep["checked_files"], len(rep["empty_files"])),
          flush=True)
    for e in rep["empty_files"]:
        print("    EMPTY %s" % e, flush=True)

    bad = len(rep["missing_refs"]) + len(rep["empty_files"])
    print("[done] %s" % ("VALIDATION FAILED" if bad else "VALIDATION OK"), flush=True)
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
