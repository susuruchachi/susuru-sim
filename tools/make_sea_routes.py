#!/usr/bin/env python3
"""sim/data/sea_routes.json を作る (自動航行の道順に使う、組み込みの航路)。

使い方: python3 tools/make_sea_routes.py <marnet_searoute.geojson>

- 世界の航路網: searoute (Apache-2.0, https://github.com/genthalili/searoute-py) の
  marnet_searoute.geojson (Eurostat SeaRoute / ORNL の航路網)。北極海の航路も入れる (氷は GlobalRoute が見る)。
- 東京湾: 海上交通安全法施行令 別表第一 の浦賀水道航路・中ノ瀬航路 (灯台からの方位・距離) から
  中心線を作る。浦賀水道は右側通行で上り下りの 2 本、中ノ瀬航路は北向きだけ。
- 港へ入る道: OpenStreetMap の水域 (OpenFreeMap のベクトルタイル、層 water。新しい埋立地も入っている) で
  陸を調べ、陸から離れた所を通る道を A* で探す。通る点 (実際の航路の入口など) を順にたどる。
  (地理院の標高タイルは古い測量で、羽田 D 滑走路などの埋立地が海になっているので使わない)
  pip install mapbox-vector-tile が要る。

出力: {"lanes": [{"n": 名前, "t": 種類, "o": 一方通行, "p": [lon, lat, ...]}], "net": [[lon, lat, ...], ...]}
"""
import heapq
import io
import json
import math
import os
import sys
import urllib.request

import numpy as np
from PIL import Image

OUT = os.path.join(os.path.dirname(__file__), "..", "sim", "data", "sea_routes.json")
CACHE = "/tmp/sea_routes_dem"


def dms(d, m, s):
    return d + m / 60 + s / 3600


def dest(p, brg, dist):
    """(lat, lon) から方位 brg [度]、dist [m] の点"""
    lat, lon = p
    b = math.radians(brg)
    return (lat + dist * math.cos(b) / 111320.0,
            lon + dist * math.sin(b) / (111320.0 * math.cos(math.radians(lat))))


def mid(a, b, t=0.5):
    return (a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t)


# --- 東京湾の航路 (海上交通安全法施行令 別表第一) ---
DAINI = (dms(35, 18, 42), dms(139, 44, 29))     # 第二海堡灯台
KANNON = (dms(35, 15, 22), dms(139, 44, 43))    # 観音埼灯台
ASHIKA = (dms(35, 12, 43), dms(139, 44, 7))     # 海獺島灯標

U1 = dest(DAINI, 320, 2600)
U2 = dest(DAINI, 280, 320)
U3 = dest(KANNON, 90, 3700)
U4 = dest(ASHIKA, 90, 4650)
U5 = dest(ASHIKA, 90, 2900)
U6 = dest(KANNON, 90, 1950)
U7 = dest(DAINI, 300, 3900)
N2 = dest(DAINI, 10, 3820)
N1 = dest(N2, 21, 7200)
N5 = dest(DAINI, 0, 4030)
N6 = dest(N5, 21, 7200)


def uraga():
    # 西の縁 U7-U6-U5、東の縁 U1-U2-U3-U4。北の縁の中ほど、観音埼、海獺島の 3 か所で横に切る
    west = [U7, U6, U5]
    east = [mid(U1, U2, 0.3), U3, U4]
    up = [mid(w, e, 0.72) for w, e in zip(west, east)]     # 北へ上る船は右 (東) 側
    down = [mid(w, e, 0.28) for w, e in zip(west, east)]   # 南へ下る船は西側
    return up[::-1], down


def nakanose():
    return [mid(U1, U2), mid(N5, N2), mid(N6, N1)]


# --- 国土地理院の標高タイルで陸を調べる ---
Z = 12
LON0, LON1, LAT0, LAT1 = 139.15, 140.2, 34.7, 35.72


def tile_xy(lat, lon, z=Z):
    n = 2 ** z
    x = (lon + 180) / 360 * n
    y = (1 - math.asinh(math.tan(math.radians(lat))) / math.pi) / 2 * n
    return x, y


def fetch(url):
    req = urllib.request.Request(url, headers={"User-Agent": "susuru-sim-tools/1.0"})
    return urllib.request.urlopen(req, timeout=60).read()


def load_land():
    """OpenStreetMap の水域でない所を陸とする (地図の画素 1 枚 = z12 の 1/256 タイル ≒ 31 m)"""
    import mapbox_vector_tile
    from PIL import ImageDraw
    x0, y1 = tile_xy(LAT0, LON0)
    x1, y0 = tile_xy(LAT1, LON1)
    tx0, tx1, ty0, ty1 = int(x0), int(x1), int(y0), int(y1)
    W, H = (tx1 - tx0 + 1) * 256, (ty1 - ty0 + 1) * 256
    land = np.zeros((H, W), bool)
    os.makedirs(CACHE, exist_ok=True)
    tj = json.loads(fetch("https://tiles.openfreemap.org/planet"))
    tmpl = tj["tiles"][0]
    for ty in range(ty0, ty1 + 1):
        for tx in range(tx0, tx1 + 1):
            f = os.path.join(CACHE, "of_%d_%d.pbf" % (tx, ty))
            if not os.path.exists(f):
                url = tmpl.replace("{z}", str(Z)).replace("{x}", str(tx)).replace("{y}", str(ty))
                open(f, "wb").write(fetch(url))
            data = open(f, "rb").read()
            img = Image.new("L", (256, 256), 0)
            dr = ImageDraw.Draw(img)
            t = mapbox_vector_tile.decode(data) if data else {}
            water = t.get("water", {"features": [], "extent": 4096})
            ext = water.get("extent", 4096)
            for ft in water["features"]:
                if ft["properties"].get("brunnel") == "tunnel":
                    continue
                g = ft["geometry"]
                polys = g["coordinates"] if g["type"] == "MultiPolygon" else [g["coordinates"]] if g["type"] == "Polygon" else []
                for poly in polys:
                    for k, ring in enumerate(poly):
                        # mapbox_vector_tile は y が上向き (y_coord_down=False)
                        xy = [(px * 256 / ext, 256 - py * 256 / ext) for px, py in ring]
                        if len(xy) >= 3:
                            dr.polygon(xy, fill=255 if k == 0 else 0)
            a = np.asarray(img) < 128
            land[(ty - ty0) * 256:(ty - ty0 + 1) * 256, (tx - tx0) * 256:(tx - tx0 + 1) * 256] = a
    return land, tx0, ty0


def px_of(land_info, lat, lon):
    _, tx0, ty0 = land_info
    x, y = tile_xy(lat, lon)
    return int((y - ty0) * 256), int((x - tx0) * 256)


def ll_of(land_info, r, c):
    _, tx0, ty0 = land_info
    n = 2 ** Z
    x = tx0 + (c + 0.5) / 256
    y = ty0 + (r + 0.5) / 256
    lon = x / n * 360 - 180
    lat = math.degrees(math.atan(math.sinh(math.pi * (1 - 2 * y / n))))
    return lat, lon


def near_cost(land):
    """陸に近いほど高くつく (陸から 1 画素 ≒ 31 m ごとに数える、10 画素まで)"""
    d = np.full(land.shape, 99, np.int32)
    cur = land.copy()
    d[cur] = 0
    for k in range(1, 11):
        g = cur.copy()
        g[1:] |= cur[:-1]
        g[:-1] |= cur[1:]
        g[:, 1:] |= cur[:, :-1]
        g[:, :-1] |= cur[:, 1:]
        d[g & ~cur] = k
        cur = g
    cost = np.where(d >= 10, 1.0, 1.0 + (10 - d) * 0.6).astype(np.float32)
    cost[d <= 1] = np.inf
    return cost


def snap(cost, rc):
    r, c = rc
    for rad in range(0, 60):
        best = None
        for dr in range(-rad, rad + 1):
            for dc in range(-rad, rad + 1):
                if max(abs(dr), abs(dc)) != rad:
                    continue
                rr, cc = r + dr, c + dc
                if 0 <= rr < cost.shape[0] and 0 <= cc < cost.shape[1] and cost[rr, cc] <= 1.6:
                    return rr, cc
    raise RuntimeError("no water near %s" % (rc,))


def astar(cost, a, b):
    H, W = cost.shape
    g = {a: 0.0}
    prev = {}
    h = lambda p: math.hypot(p[0] - b[0], p[1] - b[1])
    q = [(h(a), a)]
    nb = [(-1, 0, 1), (1, 0, 1), (0, -1, 1), (0, 1, 1), (-1, -1, 1.414), (-1, 1, 1.414), (1, -1, 1.414), (1, 1, 1.414)]
    done = set()
    while q:
        _, p = heapq.heappop(q)
        if p == b:
            break
        if p in done:
            continue
        done.add(p)
        for dr, dc, l in nb:
            n = (p[0] + dr, p[1] + dc)
            if not (0 <= n[0] < H and 0 <= n[1] < W):
                continue
            cst = cost[n]
            if cst == np.inf:
                continue
            ng = g[p] + l * cst
            if ng < g.get(n, 1e18):
                g[n] = ng
                prev[n] = p
                heapq.heappush(q, (ng + h(n), n))
    path = [b]
    while path[-1] != a:
        path.append(prev[path[-1]])
    return path[::-1]


def clear(cost, a, b):
    m = int(max(abs(a[0] - b[0]), abs(a[1] - b[1]))) + 1
    for i in range(m + 1):
        t = i / m
        if cost[int(round(a[0] + (b[0] - a[0]) * t)), int(round(a[1] + (b[1] - a[1]) * t))] > 2.5:
            return False
    return True


def simplify(cost, path):
    out = [path[0]]
    i = 0
    while i < len(path) - 1:
        j = len(path) - 1
        while j > i + 1 and not clear(cost, path[i], path[j]):
            j = (i + j) // 2 if j - i > 40 else j - 1
        out.append(path[j])
        i = j
    return out


# 港への道: 名前と、通る点 (lat, lon) の列。両向き。最初と最後は海の上の近い所に寄せる
NAKA_N = nakanose()[-1]
UP, DOWN = uraga()
WEST_OF_NAKANOSE = (35.375, 139.712)   # 南へ下る船は中ノ瀬の西を通る
CONNECTORS = [
    ("横浜港・大黒ふ頭", [NAKA_N, (35.447, 139.700)]),
    ("横浜港・本牧/山下", [NAKA_N, (35.438, 139.665)]),
    ("中ノ瀬西側 (北から浦賀水道へ)", [NAKA_N, WEST_OF_NAKANOSE, DOWN[0]]),
    ("横浜港 → 浦賀水道", [(35.438, 139.690), WEST_OF_NAKANOSE]),
    ("川崎港", [NAKA_N, (35.495, 139.765)]),
    ("東京港", [NAKA_N, (35.500, 139.845), (35.560, 139.845), (35.590, 139.810)]),
    ("千葉港", [NAKA_N, (35.580, 140.060)]),
    ("木更津港", [NAKA_N, (35.375, 139.885)]),
    ("横須賀港", [DOWN[0], (35.300, 139.680)]),
    ("浦賀水道 → 太平洋 (東)", [DOWN[-1], (139.9, 34.8)[::-1]]),
    ("浦賀水道 → 相模湾 (西)", [DOWN[-1], (139.3, 35.0)[::-1]]),
    ("太平洋 → 浦賀水道", [(34.8, 139.9), UP[0]]),
    ("相模湾 → 浦賀水道", [(35.0, 139.3), UP[0]]),
]
# 世界の航路網の点にそのままつなぐ端 (寄せない)
EXACT = {(34.8, 139.9), (35.0, 139.3)}


def connector(cost, info, pts):
    out = []
    for k in range(len(pts) - 1):
        a = px_of(info, *pts[k])
        b = px_of(info, *pts[k + 1])
        a2 = snap(cost, a)
        b2 = snap(cost, b)
        seg = simplify(cost, astar(cost, a2, b2))
        ll = [ll_of(info, *p) for p in seg]
        if k == 0:
            ll[0] = pts[0]
        else:
            ll = ll[1:]
        if k == len(pts) - 2 and tuple(pts[-1]) in EXACT:
            ll[-1] = pts[-1]
        out += ll
    return out


def flat(pts, nd=5):
    r = []
    for lat, lon in pts:
        r += [round(lon, nd), round(lat, nd)]
    return r


def marnet(path):
    d = json.load(open(path))
    net = []
    for f in d["features"]:
        # 北極海の航路も入れる (通れるかは GlobalRoute が海氷 (SeaIce) を見て決める)
        g = f["geometry"]
        lines = g["coordinates"] if g["type"] == "MultiLineString" else [g["coordinates"]]
        for l in lines:
            p = []
            for lon, lat in l:
                q = [round(lon, 3), round(lat, 3)]
                if p[-2:] != q:
                    p += q
            if len(p) >= 4:
                net.append(p)
    # 北極海の線のすき間 (元の網で切れている所: チュクチ海、ボーフォート海、ランカスター海峡) をつなぐ
    net += [[176.21, 70.172, 180, 70], [-128.383, 70.668, -122.494, 70.002], [-80.548, 72.233, -72.88, 72.462]]
    return net


def main():
    lanes = []
    up, down = UP, DOWN
    lanes.append({"n": "浦賀水道航路 (北航)", "t": "separation_lane", "o": True, "p": flat(up)})
    lanes.append({"n": "浦賀水道航路 (南航)", "t": "separation_lane", "o": True, "p": flat(down)})
    lanes.append({"n": "中ノ瀬航路", "t": "separation_lane", "o": True, "p": flat(nakanose())})
    land = load_land()
    cost = near_cost(land[0])
    for name, pts in CONNECTORS:
        one = "→" in name or "へ)" in name   # 「(北から浦賀水道へ)」も一方通行
        lanes.append({"n": name, "t": "recommended_track", "o": one, "p": flat(connector(cost, land, pts))})
        print(name, len(lanes[-1]["p"]) // 2, "点")
    net = marnet(sys.argv[1])
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    with open(OUT, "w", encoding="utf-8") as f:
        json.dump({"about": "航路網: searoute (Apache-2.0) の marnet (Eurostat SeaRoute / ORNL)。"
                            "東京湾の航路: 海上交通安全法施行令 別表第一。港への道: 国土地理院の標高タイルから作成。",
                   "lanes": lanes, "net": net}, f, ensure_ascii=False, separators=(",", ":"))
    print("net", len(net), "lines", sum(len(l) for l in net) // 2, "pts", os.path.getsize(OUT), "bytes")
    if os.environ.get("PREVIEW"):
        im = np.where(land[0], 90, 20).astype(np.uint8)
        rgb = np.stack([im, im, np.where(land[0], 90, 60).astype(np.uint8)], -1)
        from PIL import ImageDraw
        img = Image.fromarray(rgb)
        dr = ImageDraw.Draw(img)
        for ln in lanes:
            p = ln["p"]
            xy = [px_of(land, p[i + 1], p[i])[::-1] for i in range(0, len(p), 2)]
            dr.line(xy, fill=(255, 80, 80) if ln["t"] == "separation_lane" else (80, 255, 255), width=3)
        img.save(os.environ["PREVIEW"])


if __name__ == "__main__":
    main()
