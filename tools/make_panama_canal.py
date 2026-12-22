#!/usr/bin/env python3
"""パナマ運河のデータ (sim/data/panama_canal.json と水面の地図 panama_pools.png) を作る。

使い方: pip install mapbox-vector-tile pillow numpy scipy; python tools/make_panama_canal.py [作業フォルダ]
元データ: OpenStreetMap (Overpass: 運河の中心線、閘門の閘室と扉。OpenFreeMap: 水域の形)。© OpenStreetMap contributors (ODbL)
水面の高さ・閘室の寸法: パナマ運河庁 (ACP) の公表値 (ガトゥン湖 約 26 m、ミラフローレス湖 約 16.5 m)。
"""
import concurrent.futures as cf, gzip, json, math, os, sys, urllib.parse, urllib.request
import numpy as np
import mapbox_vector_tile as mvt
from PIL import Image, ImageDraw
from scipy import ndimage as nd

W = sys.argv[1] if len(sys.argv) > 1 else "/tmp/panama"
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../sim/data")
UA = {"User-Agent": "Mozilla/5.0"}
Z = 12
GATUN, MIRA, SITE = 1, 2, 255
LEVEL = {0: 0.0, GATUN: 26.0, MIRA: 16.5}
os.makedirs(W, exist_ok=True)


def get(url, name, data=None):
    f = os.path.join(W, name)
    if not os.path.exists(f):
        r = urllib.request.Request(url, headers=UA, data=data)
        body = urllib.request.urlopen(r, timeout=150).read()
        open(f, "wb").write(body)
    return open(f, "rb").read()


def tx(lon): return (lon + 180) / 360 * 2 ** Z
def ty(lat): return (1 - math.asinh(math.tan(math.radians(lat))) / math.pi) / 2 * 2 ** Z


# ---------------------------------------------------------------- 運河の中心線 (OSM の way)
Q = """[out:json][timeout:120];(way["waterway"="canal"](8.85,-80.0,9.42,-79.5);way["waterway"="dam"](8.85,-80.1,9.42,-79.5);
way["seamark:type"="recommended_track"](8.6,-80.0,9.6,-79.3););out tags geom;"""
osm = json.loads(get("https://maps.mail.ru/osm/tools/overpass/api/interpreter", "osm.json",
                     urllib.parse.urlencode({"data": Q}).encode()))
ways = {e["id"]: [(p["lat"], p["lon"]) for p in e["geometry"]] for e in osm["elements"]}


def chain(*ids):
    """way をつなぐ (負の番号は逆向き)"""
    out = []
    for i in ids:
        g = ways[abs(i)] if i > 0 else ways[abs(i)][::-1]
        out += g if not out or out[-1] != g[0] else g[1:]
    return out


# 閘門: 低い側の扉から高い側の扉まで。gates は扉の位置 (緯度経度)、levels は扉の外・閘室・外の水面の番号
def lane(site, pts, w, depth, lower, upper):
    return {"site": site, "gates": pts, "width": w, "depth": depth, "lower": lower, "upper": upper}


OLD_W, OLD_D, NEW_W, NEW_D = 33.53, 12.8, 55.0, 18.3
mid = lambda a, b: ((a[0] + b[0]) / 2, (a[1] + b[1]) / 2)
LANES = {
    "gatun_e": lane("ガトゥン閘門", [(9.27825, -79.92200), (9.27529, -79.92241), mid((9.27235, -79.92283), (9.27213, -79.92286)), mid((9.26937, -79.92323), (9.26914, -79.92325))], OLD_W, OLD_D, 0, GATUN),
    "gatun_w": lane("ガトゥン閘門", [(9.27831, -79.92247), (9.27536, -79.92288), mid((9.27242, -79.92331), (9.27219, -79.92334)), mid((9.26944, -79.92370), (9.26919, -79.92373))], OLD_W, OLD_D, 0, GATUN),
    "pm_e": lane("ペドロ・ミゲル閘門", [(9.01591, -79.61114), (9.01809, -79.61360)], OLD_W, OLD_D, MIRA, GATUN),
    "pm_w": lane("ペドロ・ミゲル閘門", [(9.01557, -79.61146), (9.01758, -79.61372)], OLD_W, OLD_D, MIRA, GATUN),
    "mira_e": lane("ミラフローレス閘門", [(8.99465, -79.58938), mid((8.99678, -79.59147), (8.99695, -79.59163)), (8.99912, -79.59374)], OLD_W, OLD_D, 0, MIRA),
    "mira_w": lane("ミラフローレス閘門", [(8.99432, -79.58973), mid((8.99645, -79.59180), (8.99662, -79.59196)), (8.99881, -79.59409)], OLD_W, OLD_D, 0, MIRA),
    "agua": lane("アグア・クララ閘門", [(9.27747, -79.91331), (9.27328, -79.91267), (9.26908, -79.91203), (9.26486, -79.91139)], NEW_W, NEW_D, 0, GATUN),
    "cocoli": lane("ココリ閘門", [(8.97588, -79.58443), (8.97920, -79.58705), (8.98256, -79.58970), (8.98592, -79.59234)], NEW_W, NEW_D, 0, GATUN),
}

ATL = [(9.75, -80.0), (9.50, -79.925), (9.4035, -79.9188), (9.31665, -79.9192)]
PAC = [(8.94947, -79.56985)] + ways[830303040][::-1][1:] + [(8.80, -79.47), (8.6, -79.5)]
lake_old = chain(837625228, -837625225, -1413388543, -837625226, -179053888, 603141917)
new_atl = ways[516778212]            # 湖 → 海
new_pac = ways[516775939]            # 海 → 掘割
if new_atl[0][0] > new_atl[-1][0]: new_atl = new_atl[::-1]
if new_pac[0][0] > new_pac[-1][0]: new_pac = new_pac[::-1]


def m(a, b): return math.hypot((a[0] - b[0]) * 110574, (a[1] - b[1]) * 111320 * math.cos(math.radians(9.1)))


def ext(g, i, d):
    """閘門の軸を扉から外へ d [m] 延ばした点 (i = 0: 低い側、-1: 高い側)"""
    a, b = (g[0], g[-1]) if i == 0 else (g[-1], g[0])
    k = d / m(a, b)
    return (a[0] + (a[0] - b[0]) * k, a[1] + (a[1] - b[1]) * k)


def lock(name, up):
    g = LANES[name]["gates"]
    p = [ext(g, 0, 900), ext(g, 0, 400)] + g + [ext(g, -1, 400), ext(g, -1, 900)]
    return p if up else p[::-1]


def trim(line, a, r=950):
    """閘門の近く (軸に沿う点を入れる所) の点を除く"""
    return [p for p in line if min(m(p, q) for q in a) > r]


def path_old(e):
    ga, pm, mi = lock("gatun_" + e, True), lock("pm_" + e, False), lock("mira_" + e, False)
    # ミラフローレス湖は 1.6 km しかないので、両方の閘門の軸をすぐつなぐ
    a = trim(ATL + ways[1470097954][::-1], LANES["gatun_" + e]["gates"])
    c = trim(lake_old, LANES["gatun_" + e]["gates"] + LANES["pm_" + e]["gates"])
    d = trim(ways[179053882], LANES["mira_" + e]["gates"])
    d = [p for p in d if p[0] > 8.9500]
    return a + ga + c + pm[:-1] + mi[1:] + d + PAC


def path_new():
    ag, co = lock("agua", True), lock("cocoli", False)
    lk = [p for p in lake_old if p[0] < new_atl[0][0] and p[0] > new_pac[-1][0]]
    a = trim(ATL + new_atl[::-1], LANES["agua"]["gates"])
    a = [p for p in a if p[0] > 9.27]
    b = [p for p in trim(new_atl[::-1], LANES["agua"]["gates"]) if p[0] < 9.27]
    c = [p for p in trim(new_pac[::-1], LANES["cocoli"]["gates"]) if p[0] > 8.98]
    d = [p for p in trim(new_pac[::-1], LANES["cocoli"]["gates"]) if p[0] < 8.98]
    return a + ag + b + lk + c + co + d + PAC


PATHS = {"old_s": path_old("w"), "old_n": path_old("e")[::-1], "new": path_new()}

# ---------------------------------------------------------------- 水面の地図
tj = json.loads(get("https://tiles.openfreemap.org/planet", "tj.json"))["tiles"][0]
x0, x1, y0, y1 = int(tx(-80.13)), int(tx(-79.45)), int(ty(9.45)), int(ty(8.85))
S = 256
w, h = (x1 - x0 + 1) * S, (y1 - y0 + 1) * S


def one(t):
    u = tj.replace("{z}", str(Z)).replace("{x}", str(t[0])).replace("{y}", str(t[1]))
    try:
        a = get(u, "w%d_%d.pbf" % t)
    except urllib.error.HTTPError:
        a = b""
    return t, gzip.decompress(a) if a[:2] == b"\x1f\x8b" else a


fresh = np.zeros((h, w), bool)
sea = fresh.copy()
with cf.ThreadPoolExecutor(8) as ex:
    res = list(ex.map(one, [(x, y) for x in range(x0, x1 + 1) for y in range(y0, y1 + 1)]))
for (x, y), a in res:
    L = mvt.decode(a, default_options={"y_coord_down": True}).get("water") if a else None
    if not L:
        continue
    k = S / L["extent"]
    for f in L["features"]:
        g = f["geometry"]
        im = Image.new("1", (S, S))
        d = ImageDraw.Draw(im)
        for p in g["coordinates"] if g["type"] == "MultiPolygon" else [g["coordinates"]]:
            for i, r in enumerate(p):
                d.polygon([(q[0] * k - .5, q[1] * k - .5) for q in r], fill=int(i == 0))
        (sea if f["properties"].get("class") == "ocean" else fresh)[(y - y0) * S:(y - y0 + 1) * S, (x - x0) * S:(x - x0 + 1) * S] |= np.asarray(im)


def px(p): return ((tx(p[1]) - x0) * S - .5, (ty(p[0]) - y0) * S - .5)


# 閘門とダムで水域を切り分けてから、つながった水域を調べる
site = Image.new("1", (w, h))
ds = ImageDraw.Draw(site)
mpp = 40075016.7 / 2 ** Z / S * math.cos(math.radians(9.1))
for l in LANES.values():
    a, b = np.array(px(l["gates"][0])), np.array(px(l["gates"][-1]))
    u = (b - a) / np.linalg.norm(b - a)
    n = np.array([-u[1], u[0]]) * (260 if l["width"] > 40 else 110) / mpp
    ds.polygon([tuple(a - n), tuple(b - n), tuple(b + n), tuple(a + n)], fill=1)
site = np.asarray(site)
cut = Image.new("1", (w, h))
dc = ImageDraw.Draw(cut)
for i in (69200315, 844822180, 844822181, 69545432):
    dc.line([px(p) for p in ways[i]], fill=1, width=3)
dc.line([px((9.2125, -79.622)), px((9.2095, -79.610))], fill=1, width=5)   # マッデンダム (上は別の湖)
water = fresh & ~site & ~np.asarray(cut)
lab, _ = nd.label(water)


def comp(lat, lon):
    q = px((lat, lon))
    i = lab[round(q[1]), round(q[0])]
    assert i, (lat, lon)
    return lab == i


pools = np.zeros((h, w), np.uint8)
gat = comp(9.2, -79.9)
for p in PATHS["new"]:            # 掘割など、細くて切れた所も湖に入れる
    q = px(p)
    i = lab[round(q[1]), round(q[0])] if 8.99 < p[0] < 9.26 else 0
    if i:
        gat |= lab == i
mir = comp(9.005, -79.5995)
assert not (gat & mir).any(), "ガトゥン湖とミラフローレス湖がつながっている"
print("湖の面積 [km²]", gat.sum() * (mpp / 1000) ** 2, mir.sum() * (mpp / 1000) ** 2)
# 岸に 2 画素ひろげる (水面の板は陸の下に少し入る)。海・もう一方の湖・閘門へは広げない
pools[nd.binary_dilation(gat, iterations=2) & ~sea & ~nd.binary_dilation(mir)] = GATUN
pools[nd.binary_dilation(mir, iterations=2) & ~sea & (pools == 0)] = MIRA
pools[site] = SITE
Image.fromarray(pools).save(os.path.join(OUT, "panama_pools.png"))

for n, p in PATHS.items():
    print(n, len(p), "%.1f km" % (sum(m(a, b) for a, b in zip(p, p[1:])) / 1000))
    # 中心線が水の上を通っているか
    bad = 0
    for a, b in zip(p, p[1:]):
        for i in range(int(m(a, b) / 40) + 1):
            t = i * 40 / max(m(a, b), 1)
            q = px((a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t))
            r, c = round(q[1]), round(q[0])
            if 0 <= r < h and 0 <= c < w and not (sea[r, c] or fresh[r, c] or site[r, c]):
                bad += 1
                if bad < 6: print("  陸", a, b)
    print("  陸にかかる所", bad * 40, "m")
rd = lambda p: [round(p[0], 6), round(p[1], 6)]
json.dump({"about": "パナマ運河。中心線・閘門・水域: © OpenStreetMap contributors (ODbL)。tools/make_panama_canal.py で作成",
           "z": Z, "x0": x0, "y0": y0, "levels": [0.0, LEVEL[GATUN], LEVEL[MIRA]],
           "lanes": {k: {**v, "gates": [rd(p) for p in v["gates"]]} for k, v in LANES.items()},
           "paths": {k: [rd(p) for p in v] for k, v in PATHS.items()}},
          open(os.path.join(OUT, "panama_canal.json"), "w"), ensure_ascii=False, separators=(",", ":"))
