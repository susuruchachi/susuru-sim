#!/usr/bin/env python3
"""PLATEAU の橋梁モデル (3D Tiles) の索引 sim/terrain/plateau_bridges.json を作る。

  pip install DracoPy numpy
  python3 tools/make_plateau_bridges.py [取ったファイルを置く場所]

中身:
  tiles: [{u: b3dm の URL, r: [西, 南, 東, 北] 度, g: ジオイド高 m, big: 一番大きな橋の長さ m, drop: [ほかの組と重なる番号]}]
  cells: base64(gzip(…))。z14 のタイルを 256 x 256 に分けたます目のうち、橋の床版がある所。
         前から uint16 タイル x, uint16 タイル y, uint8 ます x, uint8 ます y, uint16 tiles の番号, int16 床版の標高 [dm]
         を、それぞれ全部のます目の分ずつ並べたもの
  n: ます目の数
OSM の橋 (bridges.gd) は、このます目の上では PLATEAU の橋が読み込まれたら消える。
"""
import base64, gzip, hashlib, json, math, os, struct, sys, time, urllib.request
from concurrent.futures import ThreadPoolExecutor
from multiprocessing import Pool
from urllib.parse import urljoin

import DracoPy
import numpy as np

CATALOG = "https://api.plateau.reearth.io/datacatalog/plateau-datasets"
GEOID = "https://vldb.gsi.go.jp/sokuchi/surveycalc/geoid/calcgh/cgi/geoidcalc.pl?outputType=json&latitude=%.4f&longitude=%.4f"
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "sim", "terrain", "plateau_bridges.json")
CACHE = sys.argv[1] if len(sys.argv) > 1 else "/tmp/plateau_bridges"
MAX_BYTES = 5_000_000  # 重すぎるタイル (仙台の LOD3 など 1 枚で 100 MB) は使わない
MAX_TRI = 40000
A, E2 = 6378137.0, 0.00669438002290
Z, N = 14, 256


def get(url):
    p = os.path.join(CACHE, hashlib.md5(url.encode()).hexdigest())
    if not os.path.exists(p):
        for k in range(3):
            try:
                body = urllib.request.urlopen(url, timeout=90).read()
                break
            except OSError:
                if k == 2:
                    raise
        with open(p, "wb") as f:
            f.write(body)
    with open(p, "rb") as f:
        return f.read()


def geoid_height(lat, lon):
    """国土地理院の計算サービス。続けて呼ぶと断られるので間をあける"""
    url = GEOID % (lat, lon)
    p = os.path.join(CACHE, hashlib.md5(url.encode()).hexdigest())
    for _ in range(6):
        j = json.loads(get(url))
        if "OutputData" in j:
            return float(j["OutputData"]["geoidHeight"])
        os.remove(p)
        time.sleep(10)
    raise RuntimeError("geoid: %s" % j)


def leaves(url, node, out):
    kids = node.get("children") or []
    c = node.get("content")
    if c:
        u = urljoin(url, c.get("uri") or c.get("url"))
        if u.endswith(".json"):
            leaves(u, json.loads(get(u))["root"], out)
        elif not kids:
            out.append(u)
    for k in kids:
        leaves(url, k, out)


def load(url):
    """b3dm → [(番号, gml_id, 三角形 (n, 3, 3) = 経度・緯度・楕円体高)]。読めない・重すぎるなら None"""
    a = get(url)
    if a[:4] != b"b3dm" or len(a) > MAX_BYTES:
        return None
    _, _, _, fj, fb, bj, bb = struct.unpack("<4sIIIIII", a[:28])
    ids = json.loads(a[28 + fj + fb:28 + fj + fb + bj]).get("gml_id", []) if bj else []
    g = 28 + fj + fb + bj + bb
    jl = struct.unpack("<I", a[g + 12:g + 16])[0]
    gj = json.loads(a[g + 20:g + 20 + jl])
    blob = a[g + 28 + jl:]
    center = np.array(gj["extensions"]["CESIUM_RTC"]["center"])
    parts, total = {}, 0
    for m in gj["meshes"]:
        for p in m["primitives"]:
            d = p["extensions"]["KHR_draco_mesh_compression"]
            bv = gj["bufferViews"][d["bufferView"]]
            o = bv.get("byteOffset", 0)
            me = DracoPy.decode(bytes(blob[o:o + bv["byteLength"]]))
            q = np.array(me.points).reshape(-1, 3).astype(float)
            q = np.stack([q[:, 0], -q[:, 2], q[:, 1]], 1) + center
            at = [x for x in me.attributes if x["unique_id"] == d["attributes"]["_BATCHID"]][0]
            batch = np.array(at["data"]).reshape(-1).astype(int)
            r = np.hypot(q[:, 0], q[:, 1])
            lat = np.arctan2(q[:, 2], r * (1 - E2))
            for _ in range(4):
                n = A / np.sqrt(1 - E2 * np.sin(lat) ** 2)
                lat = np.arctan2(q[:, 2] + E2 * n * np.sin(lat), r)
            h = r / np.cos(lat) - A / np.sqrt(1 - E2 * np.sin(lat) ** 2)
            llh = np.stack([np.degrees(np.arctan2(q[:, 1], q[:, 0])), np.degrees(lat), h], 1)
            f = np.array(me.faces).reshape(-1, 3)
            total += len(f)
            for b in np.unique(batch):
                parts.setdefault(int(b), []).append(llh[f[batch[f[:, 0]] == b]])
    if total > MAX_TRI:
        return None
    return [(b, ids[b] if b < len(ids) else "%s#%d" % (url, b), np.concatenate(t)) for b, t in parts.items()]


def deck_cells(tri):
    """上を向いた面を 3 m おきの点にして、ます目 (全体の番号 x, y) ごとの高さを返す。
    面積の重みを付けた真ん中の高さ (細かい三角形の多いアーチや手すりではなく、広い床版の高さになる)"""
    lat0 = math.radians(tri[0, 0, 1])
    xy = np.stack([tri[..., 0] * 111320 * math.cos(lat0), tri[..., 1] * 110950, tri[..., 2]], -1)
    xy -= xy[0, 0].copy()
    nrm = np.cross(xy[:, 1] - xy[:, 0], xy[:, 2] - xy[:, 0])
    ln = np.linalg.norm(nrm, axis=1)
    up = (ln > 1e-6) & (nrm[:, 2] > 0.9 * ln)
    tri, xy, area = tri[up], xy[up], ln[up] / 2
    if not len(tri):
        return {}
    edge = np.max(np.linalg.norm(xy - np.roll(xy, 1, axis=1), axis=2), axis=1)
    cnt = np.clip(np.ceil(edge / 3.0), 1, 400).astype(int)
    pts, wts = [], []
    for n in np.unique(cnt):
        i, j = np.meshgrid(np.arange(n + 1), np.arange(n + 1))
        ok = i + j <= n
        w = np.stack([i[ok], j[ok], n - i[ok] - j[ok]], 1) / n
        pts.append(np.einsum("kv,tvc->tkc", w, tri[cnt == n]).reshape(-1, 3))
        wts.append(np.repeat(area[cnt == n] / len(w), len(w)))
    p, wt = np.concatenate(pts), np.concatenate(wts)
    size = 2 ** Z * N
    la = np.radians(p[:, 1])
    cx = ((p[:, 0] + 180) / 360 * size).astype(int)
    cy = ((1 - np.log(np.tan(la) + 1 / np.cos(la)) / math.pi) / 2 * size).astype(int)
    key = cx * size + cy
    o = np.lexsort((p[:, 2], key))
    key, h, wt = key[o], p[o, 2], np.cumsum(wt[o])
    uk, st, c = np.unique(key, return_index=True, return_counts=True)
    out = {}
    for k, s, n in zip(uk, st, c):
        w = wt[s:s + n]
        w0 = wt[s - 1] if s else 0.0
        out[(int(k // size), int(k % size))] = float(h[s + min(np.searchsorted(w, (w0 + w[-1]) / 2), n - 1)])
    return out


def work(url):
    parts = load(url)
    if parts is None:
        return url, None
    out = []
    for b, gid, tri in parts:
        lo, hi = tri.reshape(-1, 3).min(0), tri.reshape(-1, 3).max(0)
        out.append((b, gid, lo.tolist(), hi.tolist(), deck_cells(tri)))
    return url, out


def main():
    os.makedirs(CACHE, exist_ok=True)
    cat = json.loads(get(CATALOG))
    best = {}
    for x in cat["datasets"]:
        if x.get("type_en") == "brid" and x["format"] == "3D Tiles" and x["lod"] != "1":
            k = (x["city_code"], x["lod"])
            if k not in best or x["year"] > best[k]["year"]:
                best[k] = x
    # 東京 23 区全体の組 (13) が先、同じ橋は先に出た方だけを使う。LOD2 が LOD3 より先
    sets = sorted(best.values(), key=lambda x: (x["city_code"] is not None, x["lod"], x["city_code"] or ""))

    def urls(x):
        out = []
        leaves(x["url"], json.loads(get(x["url"]))["root"], out)
        list(map(get, [u for u in out if u.endswith(".b3dm")]))
        return [u for u in out if u.endswith(".b3dm")]

    with ThreadPoolExecutor(12) as ex:
        lists = list(ex.map(urls, sets))
    with Pool() as pool:
        done = dict(pool.imap_unordered(work, sorted({u for l in lists for u in l}), 4))
    seen, tiles, cells, geoid = set(), [], {}, {}
    for x, l in zip(sets, lists):
        fresh = 0
        for u in l:
            parts = done[u]
            if parts is None:
                continue
            new = [p for p in parts if p[1] not in seen]
            if not new:
                continue
            fresh += len(new)
            seen.update(p[1] for p in new)
            lo = np.min([p[2] for p in new], 0)
            hi = np.max([p[3] for p in new], 0)
            big = max(math.hypot((p[3][0] - p[2][0]) * 91000, (p[3][1] - p[2][1]) * 111000) for p in new)
            # ジオイド高は 0.05 度 (約 5 km) で数 cm しか変わらない
            gk = (round((lo[1] + hi[1]) * 10) / 20, round((lo[0] + hi[0]) * 10) / 20)
            if gk not in geoid:
                geoid[gk] = geoid_height(*gk)
            i = len(tiles)
            tiles.append({"u": u, "r": [round(float(v), 5) for v in (lo[0], lo[1], hi[0], hi[1])], "g": round(geoid[gk], 2),
                          "big": round(big), "drop": sorted(p[0] for p in parts if p not in new)})
            for p in new:
                for c, h in p[4].items():
                    # 重なる所は高い方 (上の高架) を採る
                    if c not in cells or cells[c][1] < h - geoid[gk]:
                        cells[c] = (i, h - geoid[gk])
        print(x["id"], x["city"], x["year"], "橋", fresh)
    # 道の線のずれのため、まわり 1 ますへ広げる
    grown = dict(cells)
    for (cx, cy), v in cells.items():
        for dx in (-1, 0, 1):
            for dy in (-1, 0, 1):
                grown.setdefault((cx + dx, cy + dy), v)
    ks = sorted(grown, key=lambda c: (c[0] // N, c[1] // N, c[1], c[0]))
    kx, ky = np.array([k[0] for k in ks]), np.array([k[1] for k in ks])
    raw = b"".join([(kx // N).astype("<u2").tobytes(), (ky // N).astype("<u2").tobytes(),
                    (kx % N).astype("u1").tobytes(), (ky % N).astype("u1").tobytes(),
                    np.array([grown[k][0] for k in ks]).astype("<u2").tobytes(),
                    np.clip(np.array([grown[k][1] * 10 for k in ks]), -3000, 30000).astype("<i2").tobytes()])
    with open(OUT, "w") as f:
        json.dump({"tiles": tiles, "n": len(ks), "cells": base64.b64encode(gzip.compress(raw, 9)).decode()}, f, separators=(",", ":"))
    print("tiles", len(tiles), "cells", len(ks), "KB", os.path.getsize(OUT) // 1024)


if __name__ == "__main__":
    main()
