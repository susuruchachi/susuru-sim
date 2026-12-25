#!/usr/bin/env python3
"""英国の港の建物を、測量の高さから本物の形にする (data/uk/<街>/ に 3D Tiles の表と SRB1 のタイルを書く)。

  pip install numpy scipy pillow shapely pyproj mapbox-vector-tile
  python3 tools/make_uk_roofs.py liv 南,西,北,東 SJ39sw_LZ_DSM_1m.tif [...]

作り直したら <街> の名前を変える (liv → liv2)。アプリは一度読んだタイルを取っておくので、同じ名前だと古いまま。

高さ: Environment Agency の LIDAR Composite Last Return DSM 1 m (Open Government Licence v3.0)。
https://environment.data.gov.uk/survey で範囲を囲んで 5 km のタイルを落とす。
輪郭: アプリの箱の建物と同じ OpenFreeMap (OpenStreetMap)。

屋根は輪郭の中の高さを、ずれが TOL 以下になるまで点を足した三角形の網で近似する。
SRB1 (gzip): "SRB1", f64 緯度, f64 経度, u32 建物の数, u32 頂点の数, u32 三角形の数,
  建物ごとに u32 頂点の数, u32 三角形の数, 頂点 i16×3 (東, 高さ, 南 [5 cm]), 三角形 u16×3 (建物の中の番号)。
"""
import gzip, json, math, os, struct, sys, urllib.request
from multiprocessing import Pool

os.environ["OPENBLAS_NUM_THREADS"] = "1"   # 並べて動かすので、行列の計算は 1 本ずつ
import numpy as np
from PIL import Image
from pyproj import Transformer
from scipy import ndimage
from scipy.spatial import Delaunay
import mapbox_vector_tile
import shapely
from shapely.geometry import Polygon, shape

Image.MAX_IMAGE_PIXELS = None
R = 6378137.0
Q = 0.05          # 頂点の刻み [m]
TOL = 0.7         # 屋根の許すずれ [m]
Z = 16            # 書き出すタイルの細かさ
TO_OS = Transformer.from_crs(4326, 27700, always_xy=True)
TO_LL = Transformer.from_crs(27700, 4326, always_xy=True)


class Dsm:
    """5 km の GeoTIFF を並べた 1 m の高さ。dx, dy = 輪郭とのずれの補正"""

    def __init__(self, paths):
        ims = []
        for p in paths:
            im = Image.open(p)
            t = im.tag_v2[33922]
            ims.append((int(t[3]), int(t[4]), np.asarray(im, dtype=np.float32)))
        self.x0 = min(i[0] for i in ims)
        self.y1 = max(i[1] for i in ims)
        w = max(i[0] + i[2].shape[1] for i in ims) - self.x0
        h = self.y1 - min(i[1] - i[2].shape[0] for i in ims)
        self.a = np.full((h, w), np.nan, np.float32)
        for x, y, a in ims:
            b = np.where(a < -100, np.nan, a)
            self.a[self.y1 - y:self.y1 - y + a.shape[0], x - self.x0:x - self.x0 + a.shape[1]] = b
        self.dx = self.dy = 0.0

    def window(self, x0, y0, x1, y1):
        """範囲の画素 (高さ, 左下の画素の中心)。行は北 → 南"""
        c0 = int(math.floor(x0 + self.dx - self.x0))
        c1 = int(math.ceil(x1 + self.dx - self.x0))
        r0 = int(math.floor(self.y1 - y1 - self.dy))
        r1 = int(math.ceil(self.y1 - y0 - self.dy))
        if c0 < 0 or r0 < 0 or c1 > self.a.shape[1] or r1 > self.a.shape[0]:
            return None
        xs = self.x0 + np.arange(c0, c1) + 0.5 - self.dx
        ys = self.y1 - np.arange(r0, r1) - 0.5 - self.dy
        return self.a[r0:r1, c0:c1], xs, ys

    def at(self, x, y):
        c = np.floor(x + self.dx - self.x0).astype(int)
        r = np.floor(self.y1 - y - self.dy).astype(int)
        ok = (c >= 0) & (r >= 0) & (c < self.a.shape[1]) & (r < self.a.shape[0])
        out = np.full(len(x), np.nan)
        out[ok] = self.a[r[ok], c[ok]]
        return out


def get(url):
    q = urllib.request.Request(url, headers={"User-Agent": "susuru-sim-tools"})
    b = urllib.request.urlopen(q, timeout=60).read()
    return gzip.decompress(b) if b[:2] == b"\x1f\x8b" else b


def tile_xy(lon, lat, z):
    n = 2 ** z
    return (lon + 180) / 360 * n, (1 - math.asinh(math.tan(math.radians(lat))) / math.pi) / 2 * n


def outlines(box):
    """建物の輪郭 (英国の座標) と OSM の高さ。細かい部品に分けた建物は全体の輪郭を使う (屋根は測量が持つ)"""
    s, w, n, e = box
    x0, y0 = tile_xy(w, n, 14)
    x1, y1 = tile_xy(e, s, 14)
    url = json.loads(get("https://tiles.openfreemap.org/planet"))["tiles"][0]
    out = []
    for x in range(int(x0), int(x1) + 1):
        for y in range(int(y0), int(y1) + 1):
            t = mapbox_vector_tile.decode(get(url.format(z=14, x=x, y=y)), default_options={"y_coord_down": True})
            lay = t.get("building")
            if not lay:
                continue
            ext = lay["extent"]
            whole, part = [], []
            for f in lay["features"]:
                p = f["properties"]
                g = shape(f["geometry"])
                for poly in getattr(g, "geoms", [g]):
                    if poly.geom_type != "Polygon" or not poly.is_valid:
                        poly = poly.buffer(0)
                    for q in getattr(poly, "geoms", [poly]):
                        c = q.centroid if not q.is_empty else None
                        if c is None or not (0 <= c.x < ext and 0 <= c.y < ext):
                            continue
                        if not (x0 <= x + c.x / ext < x1 and y0 <= y + c.y / ext < y1):
                            continue
                        (whole if p.get("hide_3d") else part).append((q, float(p.get("render_height", 6)), float(p.get("render_min_height", 0))))
            cover = shapely.unary_union([q for q, _, _ in whole]) if whole else None
            if cover is not None:
                shapely.prepare(cover)
            use = whole + [i for i in part if cover is None or not cover.contains(i[0].representative_point())]
            for q, top, bot in use:
                if bot > 0:
                    continue

                def ll(a):
                    m = (a[:, 1] / ext + y) / 2 ** 14
                    lon = (a[:, 0] / ext + x) / 2 ** 14 * 360 - 180
                    lat = np.degrees(np.arctan(np.sinh(np.pi * (1 - 2 * m))))
                    return np.column_stack(TO_OS.transform(lon, lat))
                q = shapely.transform(q, ll).simplify(0.4)
                if not q.is_valid:
                    q = q.buffer(0)
                for g in getattr(q, "geoms", [q]):
                    if g.geom_type == "Polygon" and g.area > 12:
                        out.append((shapely.geometry.polygon.orient(g), top))
    return out


def register(dsm, polys):
    """測地系の変換と地図のずれ (数 m) を、輪郭の内外の高さの差が一番大きくなる所で合わせる"""
    big = [p for p, _ in polys if 150 < p.area < 5000][:3000]
    pi, po = [], []
    for p in big:
        for buf, dst in ((-1.5, pi), (1.5, po)):
            g = p.buffer(buf, join_style="mitre")
            for h in getattr(g, "geoms", [g]):
                if not h.is_empty:
                    d = np.arange(0, h.exterior.length, 4.0)
                    dst.append(shapely.get_coordinates(shapely.line_interpolate_point(h.exterior, d)))
    pi, po = np.vstack(pi), np.vstack(po)
    best = (-1e9, 0, 0)
    for dx in np.arange(-4, 4.1, 0.5):
        for dy in np.arange(-4, 4.1, 0.5):
            dsm.dx, dsm.dy = dx, dy
            a = np.clip(dsm.at(pi[:, 0], pi[:, 1]), -5, 40)
            b = np.clip(dsm.at(po[:, 0], po[:, 1]), -5, 40)
            best = max(best, (float(np.nanmean(a) - np.nanmean(b)), dx, dy))
    _, dsm.dx, dsm.dy = best
    print("ずれの補正 [m]:", best[1:], "内外の差 %.2f m" % best[0])


def ring_points(poly, step):
    rings = []
    for r in [poly.exterior, *poly.interiors]:
        c = np.asarray(r.coords)[:-1]
        pts = []
        for i in range(len(c)):
            a, b = c[i], c[(i + 1) % len(c)]
            n = max(1, int(math.ceil(np.hypot(*(b - a)) / step)))
            pts += [a + (b - a) * k / n for k in range(n)]
        rings.append(np.array(pts))
    return rings


def mesh_roof(poly, height, step, cand, cand_h, tol, cap):
    """輪郭と点を結んだ網。height(xy) = 高さ。cand = 足せる点。戻り: 点 (x, y, 高さ), 三角形, 輪の辺"""
    rings = ring_points(poly, step)
    inner = np.zeros((0, 2))
    shapely.prepare(poly)
    for round_i in range(14):
        # 輪の辺が必ず三角形の辺になるまで割る
        for _ in range(6):
            pts = np.vstack(rings + [inner])
            tri = Delaunay(pts)
            s = tri.simplices
            es = set(map(tuple, np.sort(np.vstack([s[:, [0, 1]], s[:, [1, 2]], s[:, [2, 0]]]), axis=1).tolist()))
            o, bad, new = 0, 0, []
            for r in rings:
                n, q = len(r), []
                for i in range(n):
                    q.append(r[i])
                    a, b = o + i, o + (i + 1) % n
                    # 穴と外周が触れる所などは割っても辺にならないので、短くなったら諦める
                    if (min(a, b), max(a, b)) not in es and np.hypot(*(r[i] - r[(i + 1) % n])) > 0.6:
                        q.append((r[i] + r[(i + 1) % n]) / 2)
                        bad += 1
                new.append(np.array(q))
                o += n
            if bad == 0:
                break
            rings = new
        pts = np.vstack(rings + [inner])
        tri = Delaunay(pts)
        h = height(pts)
        if len(cand) == 0 or len(inner) >= cap or round_i == 13:
            break
        # ずれの大きい候補を、近すぎないように選んで足す
        k = tri.find_simplex(cand)
        ok = k >= 0
        T = tri.transform[k]
        b2 = np.einsum("nij,nj->ni", T[:, :2], cand - T[:, 2])
        w = np.column_stack([b2, 1 - b2.sum(1)])
        err = np.where(ok, np.abs((h[tri.simplices[k]] * w).sum(1) - cand_h), 0)
        err = np.nan_to_num(err)
        order = np.argsort(-err)
        add = []
        used = set()
        for i in order:
            if err[i] < tol or len(add) >= 4 + len(inner) // 2 or len(inner) + len(add) >= cap:
                break
            if k[i] in used:
                continue
            used.add(k[i])
            add.append(cand[i])
        if not add:
            break
        inner = np.vstack([inner, add])
    s = tri.simplices
    keep = shapely.contains_xy(poly, *pts[s].mean(1).T)
    return pts, h, s[keep], [len(r) for r in rings]


def building(job):
    """1 つの建物 → (頂点 [東, 北, 高さ], 三角形)。測量に写っていなければ OSM の高さの箱"""
    poly, osm_top = job
    x0, y0, x1, y1 = poly.bounds
    win = DSM.window(x0 - 9, y0 - 9, x1 + 9, y1 + 9)
    if win is None:
        return None
    a, xs, ys = win
    gx, gy = np.meshgrid(xs, ys)
    shapely.prepare(poly)
    inside = shapely.contains_xy(poly, gx, gy) & ~np.isnan(a)
    near = poly.buffer(8)
    out = shapely.contains_xy(near, gx, gy) & ~shapely.contains_xy(poly.buffer(1.5), gx, gy) & ~np.isnan(a)
    if out.sum() < 8:
        return None
    ground = float(np.percentile(a[out], 10))
    core = shapely.contains_xy(poly.buffer(-1.0), gx, gy) & inside
    if core.sum() < 6:
        core = inside
    med = float(np.median(a[core])) if core.sum() >= 4 else -99.0
    if med - ground > 20.0:
        # 高い建物は、縁の画素に壁の途中の高さが混ざりやすい
        deep = shapely.contains_xy(poly.buffer(-2.5), gx, gy) & inside
        if deep.sum() >= 30:
            core = deep
            med = float(np.median(a[core]))
    flat = None
    if med - ground < 2.0:
        flat = ground + osm_top
    else:
        # 縁の画素は壁と混ざるので、内側の値を外へ延ばす
        idx = ndimage.distance_transform_edt(~core, return_distances=False, return_indices=True)
        f = a[idx[0], idx[1]]
        f = ndimage.median_filter(f, 3)
        f = np.maximum(f, ground + 1.5)
        v = f[core]
        if np.percentile(v, 97) - np.percentile(v, 3) < 0.8:
            flat = med
    if flat is not None:
        pts, h, tri, rings = mesh_roof(poly, lambda p: np.full(len(p), flat), 1e9, np.zeros((0, 2)), None, TOL, 0)
    else:
        def height(p):
            c = np.clip((p[:, 0] - xs[0] + 0.5).astype(int), 0, f.shape[1] - 1)
            r = np.clip((ys[0] - p[:, 1] + 0.5).astype(int), 0, f.shape[0] - 1)
            return f[r, c].astype(float)
        deep = shapely.contains_xy(poly.buffer(-0.9), gx, gy) & core
        cand = np.column_stack([gx[deep], gy[deep]])
        big = poly.area > 2500
        pts, h, tri, rings = mesh_roof(poly, height, 8.0 if big else 5.0, cand, f[deep], TOL * (1.4 if big else 1.0),
                                       int(np.clip(poly.area / 10, 8, 400)))
    if len(tri) == 0:
        return None
    V = [np.column_stack([pts, h])]
    T = [ccw(pts, tri)]
    o, base = 0, len(pts)
    low = np.column_stack([pts, np.full(len(pts), ground)])[:sum(rings)]
    V.append(low)
    for n in rings:
        i = o + np.arange(n)
        j = o + (np.arange(n) + 1) % n
        # 外周は反時計回り、穴は時計回り: どちらも右が外
        T += [np.column_stack([base + i, base + j, j]), np.column_stack([base + i, j, i])]
        o += n
    return np.vstack(V), np.vstack(T)


def ccw(p, t):
    a, b, c = p[t[:, 0]], p[t[:, 1]], p[t[:, 2]]
    s = (b[:, 0] - a[:, 0]) * (c[:, 1] - a[:, 1]) - (b[:, 1] - a[:, 1]) * (c[:, 0] - a[:, 0])
    t = t.copy()
    t[s < 0] = t[s < 0][:, ::-1]
    return t


def init(d):
    global DSM
    DSM = d


def main():
    code = sys.argv[1]
    box = [float(v) for v in sys.argv[2].split(",")]
    dsm = Dsm(sys.argv[3:])
    polys = outlines(box)
    print("輪郭", len(polys))
    register(dsm, polys)
    with Pool(os.cpu_count(), init, (dsm,)) as pool:
        res = pool.map(building, polys, chunksize=32)
    tiles = {}
    skipped = 0
    for (poly, _), m in zip(polys, res):
        c = poly.centroid
        lon, lat = TO_LL.transform(c.x, c.y)
        if not (box[0] <= lat < box[2] and box[1] <= lon < box[3]):
            continue
        if m is None or len(m[0]) > 65535:
            skipped += 1
            continue
        x, y = tile_xy(lon, lat, Z)
        tiles.setdefault((int(x), int(y)), []).append(m)
    out = os.path.join(os.path.dirname(__file__), "..", "data", "uk", code)
    os.makedirs(out, exist_ok=True)
    for f in os.listdir(out):
        os.remove(os.path.join(out, f))
    kids, total, nt = [], 0, 0
    for (x, y), ms in sorted(tiles.items()):
        lon0 = (x + 0.5) / 2 ** Z * 360 - 180
        lat0 = math.degrees(math.atan(math.sinh(math.pi * (1 - 2 * (y + 0.5) / 2 ** Z))))
        V = np.vstack([m[0] for m in ms])
        lon, lat = TO_LL.transform(V[:, 0], V[:, 1])
        my = np.arctanh(np.sin(np.radians(lat))) - math.atanh(math.sin(math.radians(lat0)))
        k = R * math.cos(math.radians(lat0))
        q = np.column_stack([np.radians(lon - lon0) * k, V[:, 2], -my * k]) / Q
        T = np.vstack([m[1] for m in ms])
        head = struct.pack("<4sddIII", b"SRB1", lat0, lon0, len(ms), len(V), len(T))
        cnt = np.array([[len(m[0]), len(m[1])] for m in ms], "<u4").tobytes()
        b = gzip.compress(head + cnt + np.round(q).astype("<i2").tobytes() + T.astype("<u2").tobytes(), 9, mtime=0)
        name = "%d_%d.srb" % (x, y)
        open(os.path.join(out, name), "wb").write(b)
        total += len(b)
        nt += len(T)
        reg = [math.radians(v) for v in (lon.min(), lat.min(), lon.max(), lat.max())]
        kids.append({"boundingVolume": {"region": [round(v, 8) for v in reg] + [round(float(V[:, 2].min()), 1), round(float(V[:, 2].max()), 1)]},
                     "geometricError": 0, "refine": "REPLACE", "content": {"uri": name}})
    r = np.array([k["boundingVolume"]["region"] for k in kids])
    root = {"boundingVolume": {"region": r[:, :2].min(0).tolist() + r[:, 2:4].max(0).tolist() + [float(r[:, 4].min()), float(r[:, 5].max())]},
            "geometricError": 200, "refine": "REPLACE", "children": kids}
    json.dump({"asset": {"version": "1.1"}, "geometricError": 500, "root": root}, open(os.path.join(out, "tileset.json"), "w"), separators=(",", ":"))
    print("タイル %d, 建物 %d (飛ばした %d), 三角形 %d, %.1f MB" % (len(kids), sum(map(len, tiles.values())), skipped, nt, total / 1e6))


if __name__ == "__main__":
    main()
