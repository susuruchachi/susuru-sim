"""スエズ運河の水路 (sim/data/suez_canal.json) を OpenFreeMap の z12 タイル (層 waterway の canal「Suez Canal」「New Suez Canal」) から作る。

OpenFreeMap / OpenMapTiles の水域 (層 water) にはスエズ運河の面が無く、中心線だけある。SuezCanal はこの線から
水路の幅の水面を地形に描く (LandMask.from_terrarium)。
使い方: python3 tools/make_suez_canal.py  (mapbox-vector-tile が要る。タイルは /tmp/suez_of/ に保存)
出力: segs = 全部の線分 [lat0, lon0, lat1, lon1] (分岐・新運河も)、main = 航路に使う一本の中心線 (北 → 南)
データ: © OpenStreetMap contributors (ODbL), OpenFreeMap
"""
import json, math, os, urllib.request
import mapbox_vector_tile as mvt

URL = "https://tiles.openfreemap.org/planet/20261220_080001_pt/12/{x}/{y}.pbf"
OUT = os.path.join(os.path.dirname(__file__), "..", "sim", "data", "suez_canal.json")
BOX = (29.85, 32.2, 31.4, 32.65)   # s, w, n, e
NAMES = ("Suez Canal", "New Suez Canal")


def tile(lat, lon, z=12):
    n = 2 ** z
    return int((lon + 180) / 360 * n), int((1 - math.asinh(math.tan(math.radians(lat))) / math.pi) / 2 * n)


def ll(tx, ty, x, y, ext, z=12):
    n = 2 ** z
    fx, fy = tx + x / ext, ty + 1 - y / ext
    return math.degrees(math.atan(math.sinh(math.pi * (1 - 2 * fy / n)))), fx / n * 360 - 180


def main():
    x0, y0 = tile(BOX[2], BOX[1])
    x1, y1 = tile(BOX[0], BOX[3])
    segs, pts = [], []
    for tx in range(x0, x1 + 1):
        for ty in range(y0, y1 + 1):
            p = f"/tmp/suez_of/{tx}/{ty}.pbf"
            if not os.path.exists(p):
                os.makedirs(os.path.dirname(p), exist_ok=True)
                req = urllib.request.Request(URL.format(x=tx, y=ty), headers={"User-Agent": "susuru-sim-tools/1.0"})
                open(p, "wb").write(urllib.request.urlopen(req, timeout=30).read())
            d = mvt.decode(open(p, "rb").read())
            lay = d.get("waterway", {})
            ext = lay.get("extent", 4096)
            for f in lay.get("features", []):
                pr = f["properties"]
                if pr.get("class") != "canal" or (pr.get("name:en") or pr.get("name_en") or pr.get("name", "")) not in NAMES:
                    continue
                g = f["geometry"]
                for c in ([g["coordinates"]] if g["type"] == "LineString" else g["coordinates"]):
                    q = [ll(tx, ty, x, y, ext) for x, y in c]
                    for a, b in zip(q, q[1:]):
                        segs.append([round(a[0], 5), round(a[1], 5), round(b[0], 5), round(b[1], 5)])
                    if (pr.get("name:en") or pr.get("name_en") or pr.get("name", "")) == "Suez Canal":
                        pts += q
    # 一本の中心線: 緯度 0.004° ごとに一番西の点 (並ぶ二本の水路 (新運河・ポートサイドの東の水路) では西の本流)
    bins = {}
    for a, b in pts:
        k = round(a / 0.004)
        if k not in bins or b < bins[k][1]:
            bins[k] = (a, b)
    main_ = [[round(a, 5), round(b, 5)] for a, b in sorted(bins.values(), key=lambda p: -p[0])]
    # 本流から外れた点 (分岐の水路だけがある緯度の点) を除く: 前後の点を結ぶ線から 600 m 以上離れた点
    ok = True
    while ok:
        ok = False
        for i in range(1, len(main_) - 1):
            a, b, c = main_[i - 1], main_[i], main_[i + 1]
            t = (b[0] - a[0]) / (c[0] - a[0]) if c[0] != a[0] else 0.5
            lon = a[1] + (c[1] - a[1]) * t
            if abs(b[1] - lon) * 96 > 0.6:
                del main_[i]
                ok = True
                break
    json.dump({"about": "スエズ運河の中心線 © OpenStreetMap contributors (ODbL), OpenFreeMap。tools/make_suez_canal.py",
               "segs": segs, "main": main_}, open(OUT, "w"), separators=(",", ":"))
    print(len(segs), "segs", len(main_), "main pts")


main()
