#!/usr/bin/env python3
"""名所 (sim/landmarks/landmarks.gd) の形を作り、assets/landmarks/<id>.glb に書く。

  pip install numpy scikit-image trimesh fast-simplification shapely mapbox_earcut
  python3 tools/make_landmarks.py [id ...]

- 建物の外形は OpenStreetMap (tools/landmarks_osm.json, ODbL)、高さは OSM の building:part と公表値、飾りは写真を見て作った近似。
- 自由の女神の像は、体・布・顔を陰関数 (SDF) で組み立てて面にし、間引いたもの。
- 座標: x = 東, y = 上, z = 南 [m]、原点 = その名所の緯度経度の地面。
- 頂点色 rgb = 色 (sRGB)、a = 材質の番号 / 10 (landmark.gdshader の KIND)。UV = 窓の升目 (幅, 階)、UV2 = 升目の大きさ [m]。
"""
import json, math, os, sys
import numpy as np
import trimesh
from shapely.geometry import Polygon, Point

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "..", "assets", "landmarks")
OSM = json.load(open(os.path.join(HERE, "landmarks_osm.json")))
STONE, PLAIN, COPPER, STEEL, GLASS, WINDOW, ARCH, CLOCK, GLOW, GRASS = 10, 9, 8, 7, 6, 5, 4, 3, 2, 1

GRANITE = (205, 199, 184)
PORTLAND = (214, 208, 194)
ROOF = (108, 108, 106)
VERDIGRIS = (124, 176, 158)


def osm(name, lat, lon):
    k = math.cos(math.radians(lat)) * 111320.0
    p = [((b - lon) * k, -(a - lat) * 111200.0) for a, b in OSM[name]]
    return Polygon(p).buffer(0)


class Mesh:
    def __init__(self):
        self.v, self.n, self.c, self.u, self.u2, self.f = [], [], [], [], [], []

    def add(self, v, f, n, col, kind, uv=None, uv2=None):
        b = len(self.v)
        v = np.asarray(v, float)
        self.v.extend(v.tolist())
        self.n.extend(np.broadcast_to(np.asarray(n, float), v.shape).tolist())
        c = np.broadcast_to(np.asarray(col, float), v.shape)
        self.c.extend(np.c_[c, np.full(len(v), kind * 25.5)].tolist())
        self.u.extend((np.zeros((len(v), 2)) if uv is None else np.asarray(uv, float)).tolist())
        self.u2.extend((np.zeros((len(v), 2)) if uv2 is None else np.broadcast_to(np.asarray(uv2, float), (len(v), 2))).tolist())
        self.f.extend((np.asarray(f) + b).tolist())

    def quad(self, a, b, c, d, col, kind=PLAIN, uv=None, uv2=None):
        """a b が下、c d が上。外から見て a が左 (反時計回り)"""
        p = np.array([a, b, c, d], float)
        n = np.cross(p[1] - p[0], p[3] - p[0])
        if np.linalg.norm(n) < 1e-9:
            n = np.cross(p[2] - p[1], p[3] - p[1])
        n /= max(np.linalg.norm(n), 1e-9)
        self.add(p, [[0, 1, 2], [0, 2, 3]], n, col, kind, uv, uv2)

    def wall(self, pts, y0, y1, col, kind=STONE, bay=0.0, floors=0, top=None):
        """pts の輪 (向きは問わない) に沿って壁を立てる。top = 上端の輪 (傾いた壁)"""
        pts = [tuple(p) for p in pts]
        if pts[0] == pts[-1]:
            pts = pts[:-1]
            top = top[:-1] if top is not None else None
        area = sum(pts[i][0] * pts[(i + 1) % len(pts)][1] - pts[(i + 1) % len(pts)][0] * pts[i][1] for i in range(len(pts)))
        if area > 0:   # x 右・z 下で時計回り → 外から見て左から右へ進むよう反転
            pts = pts[::-1]
            top = top[::-1] if top is not None else None
        top = top if top is not None else pts
        for i in range(len(pts)):
            j = (i + 1) % len(pts)
            a, b, c, d = pts[i], pts[j], top[j], top[i]
            L = math.hypot(b[0] - a[0], b[1] - a[1])
            if L < 0.02:
                continue
            k, uv, uv2 = kind, None, None
            if kind in (WINDOW, ARCH, GLASS):
                m = round(L / bay)
                if m < 1:
                    k = STONE if kind != GLASS else PLAIN
                else:
                    uv = [(0, 0), (m, 0), (m, floors), (0, floors)]
                    uv2 = (L / m, (y1 - y0) / floors)
            self.quad((a[0], y0, a[1]), (b[0], y0, b[1]), (c[0], y1, c[1]), (d[0], y1, d[1]), col, k, uv, uv2)

    def cap(self, poly, y, col, kind=PLAIN, up=True):
        for g in getattr(poly, "geoms", [poly]):
            if g.is_empty:
                continue
            v, f = trimesh.creation.triangulate_polygon(g, engine="earcut")
            p = np.c_[v[:, 0], np.full(len(v), y), v[:, 1]]
            t = p[f]
            ny = np.cross(t[:, 1] - t[:, 0], t[:, 2] - t[:, 0])[:, 1]
            f = np.where((ny > 0)[:, None] == up, f, f[:, ::-1])
            self.add(p, f, (0, 1 if up else -1, 0), col, kind)

    def prism(self, poly, y0, y1, col, kind=STONE, bay=0.0, floors=0, roof=None, roof_kind=PLAIN, bottom=False):
        for g in getattr(poly, "geoms", [poly]):
            self.wall(list(g.exterior.coords), y0, y1, col, kind, bay, floors)
            for h in g.interiors:   # 中庭: 壁は内向き
                q = Mesh()
                q.wall(list(h.coords), y0, y1, col, kind, bay, floors)
                self.add(q.v, np.asarray(q.f)[:, ::-1], -np.asarray(q.n), col, kind, q.u, q.u2)
        self.cap(poly, y1, roof if roof is not None else col, roof_kind)
        if bottom:
            self.cap(poly, y0, col, PLAIN, False)

    def cornice(self, poly, y, h, out, col):
        """軒: 下から上へ張り出す帯"""
        a, b = poly.buffer(out * 0.45, join_style=2), poly.buffer(out, join_style=2)
        self.prism(a, y, y + h * 0.5, col, PLAIN, bottom=True)
        self.prism(b, y + h * 0.5, y + h, col, PLAIN, bottom=True)

    def balustrade(self, poly, y, h, col):
        self.prism(poly.buffer(-0.1, join_style=2).difference(poly.buffer(-0.7, join_style=2)), y, y + h, col, PLAIN)

    def box(self, c, size, rot, y0, y1, col, kind=STONE, **k):
        self.prism(rect(c, size, rot), y0, y1, col, kind, **k)

    def lathe(self, c, prof, seg, col, kind=PLAIN, smooth=True, bay_n=0, rot=0.0):
        """prof = [(半径, y), ...] を回す。bay_n > 0 = 窓を並べる"""
        for (r0, y0), (r1, y1) in zip(prof[:-1], prof[1:]):
            dr, dy = r1 - r0, y1 - y0
            l = math.hypot(dr, dy)
            if l < 1e-6:
                continue
            nr, ny = dy / l, -dr / l
            for i in range(seg):
                t0, t1 = rot - TAU * i / seg, rot - TAU * (i + 1) / seg
                d0, d1 = (math.cos(t0), math.sin(t0)), (math.cos(t1), math.sin(t1))
                p = [(c[0] + d0[0] * r0, y0, c[1] + d0[1] * r0), (c[0] + d1[0] * r0, y0, c[1] + d1[1] * r0),
                     (c[0] + d1[0] * r1, y1, c[1] + d1[1] * r1), (c[0] + d0[0] * r1, y1, c[1] + d0[1] * r1)]
                if smooth:
                    n = [(d[0] * nr, ny, d[1] * nr) for d in (d0, d1, d1, d0)]
                else:
                    tm = (t0 + t1) / 2
                    n = (math.cos(tm) * nr, ny, math.sin(tm) * nr)
                uv = uv2 = None
                if bay_n:
                    w = bay_n / seg
                    uv = [(i * w, 0), ((i + 1) * w, 0), ((i + 1) * w, 1), (i * w, 1)]
                    uv2 = (TAU * r0 / bay_n, y1 - y0)
                f = [[0, 1, 2], [0, 2, 3]]
                if r0 < 1e-6:
                    f = [[0, 2, 3]]
                elif r1 < 1e-6:
                    f = [[0, 1, 2]]
                self.add(p, f, n, col, kind, uv, uv2)

    def dome(self, c, r, y, h, seg, col, kind=PLAIN, n=6):
        b0 = len(self.n)
        self.lathe(c, [(r * math.cos(i / n * math.pi / 2), y + h * math.sin(i / n * math.pi / 2)) for i in range(n)] + [(0.0, y + h)], seg, col, kind)
        for i in range(b0, len(self.n)):     # 段のないなめらかな丸み (楕円体の法線)
            v = self.v[i]
            self.n[i] = [(v[0] - c[0]) / r ** 2, (v[1] - y) / h ** 2, (v[2] - c[1]) / r ** 2]

    def columns(self, c, r, num, cr, y0, y1, col, rot=0.0, seg=6):
        for i in range(num):
            t = rot + TAU * i / num
            self.lathe((c[0] + math.cos(t) * r, c[1] + math.sin(t) * r), [(cr * 1.25, y0), (cr, y0 + 0.4), (cr * 0.85, y1 - 0.5), (cr * 1.3, y1)], seg, col)

    def tri_mesh(self, v, n, f, col, kind):
        b = len(self.v)
        self.v.extend(v.tolist()); self.n.extend(n.tolist())
        self.c.extend(np.c_[col, np.full(len(v), kind * 25.5)].tolist())
        self.u.extend(np.zeros((len(v), 2)).tolist()); self.u2.extend(np.zeros((len(v), 2)).tolist())
        self.f.extend((f + b).tolist())

    def write(self, name):
        v = np.array(self.v, np.float32); n = np.array(self.n, np.float32)
        n /= np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-9)
        arrs = [("POSITION", v, "VEC3", 5126, False), ("NORMAL", n.astype(np.float32), "VEC3", 5126, False),
                ("COLOR_0", np.clip(np.rint(self.c), 0, 255).astype(np.uint8), "VEC4", 5121, True),
                ("TEXCOORD_0", np.array(self.u, np.float32), "VEC2", 5126, False),
                ("TEXCOORD_1", np.array(self.u2, np.float32), "VEC2", 5126, False)]
        blob, views, accs, attr = b"", [], [], {}
        for a, x, t, ct, norm in arrs:
            views.append({"buffer": 0, "byteOffset": len(blob), "byteLength": x.nbytes, "target": 34962})
            ac = {"bufferView": len(views) - 1, "componentType": ct, "count": len(x), "type": t}
            if norm:
                ac["normalized"] = True
            if a == "POSITION":
                ac["min"], ac["max"] = x.min(0).tolist(), x.max(0).tolist()
            attr[a] = len(accs); accs.append(ac); blob += x.tobytes()
        i = np.array(self.f, np.uint32).ravel()
        views.append({"buffer": 0, "byteOffset": len(blob), "byteLength": i.nbytes, "target": 34963})
        accs.append({"bufferView": len(views) - 1, "componentType": 5125, "count": len(i), "type": "SCALAR"})
        blob += i.tobytes()
        j = {"asset": {"version": "2.0", "generator": "make_landmarks.py"}, "scene": 0, "scenes": [{"nodes": [0]}],
             "nodes": [{"mesh": 0, "name": name}], "meshes": [{"primitives": [{"attributes": attr, "indices": len(accs) - 1}]}],
             "buffers": [{"byteLength": len(blob)}], "bufferViews": views, "accessors": accs}
        js = json.dumps(j, separators=(",", ":")).encode(); js += b" " * (-len(js) % 4)
        os.makedirs(OUT, exist_ok=True)
        path = os.path.join(OUT, name + ".glb")
        with open(path, "wb") as o:
            o.write(b"glTF" + np.array([2, 28 + len(js) + len(blob)], "<u4").tobytes())
            o.write(np.array([len(js), 0x4E4F534A], "<u4").tobytes() + js + np.array([len(blob), 0x004E4942], "<u4").tobytes() + blob)
        print(name, "tris", len(self.f), "verts", len(v), "height %.1f" % v[:, 1].max(), "%.0f KB" % (os.path.getsize(path) / 1024))


TAU = 2 * math.pi


def rect(c, size, rot):
    """rot = 幅 (size[0]) の向き (x 軸から z 軸へ [rad])"""
    u, w = (math.cos(rot), math.sin(rot)), (-math.sin(rot), math.cos(rot))
    a, b = size[0] / 2, size[1] / 2
    return Polygon([(c[0] + u[0] * s * a + w[0] * t * b, c[1] + u[1] * s * a + w[1] * t * b) for s, t in ((-1, -1), (1, -1), (1, 1), (-1, 1))])


# ------------------------------------------------------------------ 陰関数 (SDF)

def smin(a, b, k):
    h = np.clip(0.5 + 0.5 * (b - a) / k, 0, 1)
    return b + (a - b) * h - k * h * (1 - h)


def capsule(P, a, b, r0, r1=None):
    r1 = r0 if r1 is None else r1
    a, b = np.array(a, np.float32), np.array(b, np.float32)
    d = b - a
    t = np.clip(((P[0] - a[0]) * d[0] + (P[1] - a[1]) * d[1] + (P[2] - a[2]) * d[2]) / d.dot(d), 0, 1)
    return np.sqrt((P[0] - a[0] - d[0] * t) ** 2 + (P[1] - a[1] - d[1] * t) ** 2 + (P[2] - a[2] - d[2] * t) ** 2) - (r0 + (r1 - r0) * t)


def ellipsoid(P, c, r):
    q = [(P[i] - c[i]) / r[i] for i in range(3)]
    k0 = np.sqrt(q[0] ** 2 + q[1] ** 2 + q[2] ** 2)
    k1 = np.sqrt((q[0] / r[0]) ** 2 + (q[1] / r[1]) ** 2 + (q[2] / r[2]) ** 2)
    return k0 * (k0 - 1) / np.maximum(k1, 1e-6)


def obox(P, c, half, R, rnd=0.05):
    d = [P[i] - c[i] for i in range(3)]
    q = [np.abs(R[0][i] * d[0] + R[1][i] * d[1] + R[2][i] * d[2]) - half[i] + rnd for i in range(3)]
    o = np.sqrt(sum(np.maximum(x, 0) ** 2 for x in q))
    return o + np.minimum(np.maximum(q[0], np.maximum(q[1], q[2])), 0) - rnd


def crease(x):
    """布のひだ: 丸い山と鋭い谷 (0 = 谷, 1 = 山)"""
    return np.abs(np.sin(x)) ** 0.7


def mesh_sdf(fn, lo, hi, h, faces):
    """面にして間引く → (頂点, 法線, 面, 陰り 0..1)。法線と陰りは元の細かい形から取る"""
    from skimage.measure import marching_cubes
    from scipy.ndimage import map_coordinates
    import fast_simplification
    ax = [np.arange(lo[i], hi[i] + h, h, dtype=np.float32) for i in range(3)]
    P = np.meshgrid(*ax, indexing="ij", sparse=True)
    D = np.asarray(fn(P), np.float32)
    v, f, _, _ = marching_cubes(D, 0.0)
    m = trimesh.Trimesh(v, f, process=False)
    parts = m.split(only_watertight=False)
    m = trimesh.util.concatenate([p for p in parts if len(p.faces) > 60])
    v, f = m.vertices.astype(np.float32), m.faces
    if len(f) > faces:
        for agg in (3, 5, 7, 9):
            if len(f) > faces * 1.05:
                v, f = fast_simplification.simplify(v, f, target_count=faces, agg=agg)
    def at(p):
        return map_coordinates(D, np.asarray(p).T, order=1, mode="nearest")
    e = 0.9
    n = np.stack([at(v + np.eye(3)[i] * e) - at(v - np.eye(3)[i] * e) for i in range(3)], 1)
    n /= np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-9)
    occ = 0.0
    for s in (0.35, 0.8, 1.8):   # [m] 法線の先の空き具合
        occ = occ + np.clip(1 - at(v + n * s / h) / s, 0, 1) / 3
    t = v[f]
    fn_ = np.cross(t[:, 1] - t[:, 0], t[:, 2] - t[:, 0])
    if (fn_ * n[f].mean(1)).sum() < 0:
        f = f[:, ::-1]
    return v * h + np.array(lo), n, f, np.clip(1 - occ, 0, 1)


def patina(v, n, ao):
    """緑青: くぼみは暗く、上を向いた所は少し明るく、縦の流れ筋"""
    streak = np.sin(v[:, 0] * 5.1 + np.sin(v[:, 1] * 0.7) * 1.5) * np.sin(v[:, 2] * 4.3 + 1.0)
    k = (0.42 + 0.62 * ao) * (1 + 0.05 * streak) * (0.97 + 0.06 * n[:, 1])
    return np.clip(np.array([[136, 180, 163]]) * k[:, None] + np.array([[0, 2, 4]]) * (1 - ao)[:, None], 0, 255)


def interp(y, tab):
    t = np.array(tab, np.float32)
    return np.interp(y, t[:, 0], t[:, 1]).astype(np.float32)


# ------------------------------------------------------------------ 自由の女神
# 像の座標: x = 正面から見て右, y = 台座の上から, z = 正面。寸法は正面の写真 (Wikimedia Commons) と公表値 (かかと〜たいまつ 46.05 m)

def statue_body(P):
    X, Y, Z = P
    y = Y
    cx = interp(y, [(0, .3), (6, .5), (14, .7), (20, .3), (26, .2), (29, .3)])
    a = interp(y, [(0, 5.3), (2, 4.9), (8, 4.75), (14, 4.6), (19, 4.1), (22, 3.55), (25, 3.35), (26.5, 2.8), (27.8, 1.9), (29, 1.1), (31, .9)])
    b = interp(y, [(0, 4.6), (2, 4.1), (8, 3.6), (14, 3.3), (19, 2.9), (22, 2.6), (25, 2.55), (26.5, 2.1), (27.8, 1.5), (29, 1.0), (31, .9)])
    dx, dz = X - cx, Z
    th = np.arctan2(dx / a, dz / b)
    r = np.sqrt((dx / a) ** 2 + (dz / b) ** 2)
    m = np.minimum(a, b)
    s = th * 4.3
    # 下の衣: 縦のひだ
    amp = interp(y, [(0, .62), (6, .5), (12, .35), (20, .2), (30, .1)])
    pl = crease(s * 1.15 + 0.5 * np.sin(y * 0.22 + s * 0.9) + 0.4 * np.sin(s * 0.7))
    fine = crease(s * 2.7 + 0.8 * np.sin(y * 0.3))
    d = (r - 1) * m * 0.92 + 0.25 - amp * (pl * 0.75 + fine * 0.3)
    d = np.maximum(d, y - 29.3)
    # 踏み出した膝
    d = smin(d, ellipsoid(P, (-1.5, 10.5, 2.0), (1.7, 5.2, 1.9)), 1.2)
    # 上に巻いた布 (パラ): 斜めの裾まで。ひだは右の腰から左下へ流れる
    q = s - 0.42 * (y - 12) + 0.012 * (y - 12) ** 2
    big = crease(q * 0.78 + 0.35 * np.sin(y * 0.33 + s * 0.5))
    small = crease(q * 1.9 + 0.7 * np.sin(y * 0.21 - s * 0.4))
    up = interp(y, [(2, 1.), (18, .9), (24, .5), (28, .3)])
    thin = interp(y, [(20, 1.), (25, .75), (27.5, .15)])
    e = (r - 1) * m * 0.92 - 0.38 * thin - up * (0.62 * big + 0.2 * small)
    e = smin(e, ellipsoid(P, (-1.6, 11.5, 2.2), (1.9, 5.5, 2.1)) - 0.35 * big, 1.0)
    ht = [(-math.pi, 5.5), (-2.2, 4.6), (-1.5, 3.6), (-1.0, 4.4), (-0.45, 7.5), (0.1, 11.0), (0.42, 13.2), (0.6, 10.2), (1.1, 8.0), (1.7, 7.4), (2.4, 6.4), (math.pi, 5.5)]
    hem = np.interp(th, [t for t, _ in ht], [u for _, u in ht]).astype(np.float32) + 0.45 * np.sin(s * 2.3) + 0.25 * np.sin(s * 5.1)
    e = np.maximum(e, (hem - y) * 0.75)
    e = np.maximum(e, y - 28.8)
    d = np.minimum(d, e)
    # もう一枚の短い重ね: 右肩から左の腰へ
    o = (r - 1) * m * 0.92 - 0.85 * thin - 0.45 * thin * crease(q * 0.95 + 0.9)
    line = 17.2 + 2.6 * np.sin(np.clip(th, -1.6, 1.9) * 0.9 + 0.1) + 0.4 * np.sin(s * 1.9)
    o = np.maximum(o, (line - y) * 0.8)
    edge = 23.0 + 1.45 * np.clip(s, -5, 5)      # 上の縁: 左脇 → 右肩
    o = np.maximum(o, (y - np.minimum(edge, 27.6)) * 0.6)
    d = smin(d, o, 0.18)
    # 縁の太い巻き
    for p, w, rr in (((3.4, 27.6, .8), (1.2, 24.8, 2.7), .75), ((1.2, 24.8, 2.7), (-2.0, 21.6, 2.9), .8), ((-2.0, 21.6, 2.9), (-4.3, 20.2, .7), .85),
                     ((-4.3, 20.2, .7), (-3.2, 20.0, -2.0), .8), ((3.4, 27.6, .8), (3.2, 24.0, -2.2), .8)):
        d = smin(d, capsule(P, p, w, rr) - 0.1 * crease(X * 1.3 - Y * 2.9 + Z) - 0.05 * crease(X * 3.1 + Y * 1.2), 0.45)
    # 胸の細かいひだは下の衣 (pl) のまま。肩
    d = smin(d, ellipsoid(P, (-2.5, 27.2, 0.1), (2.0, 1.9, 1.7)), 0.8)
    d = smin(d, ellipsoid(P, (2.7, 26.3, 0.0), (1.7, 1.8, 1.6)), 0.9)
    d = smin(d, capsule(P, (.4, 26.5, 0), (.4, 30, .3), 1.35, 1.05), 0.7)     # 首
    # 右腕 (高く掲げる) と、ずり落ちた袖
    d = smin(d, capsule(P, (-3.0, 28.0, .1), (-4.3, 33.4, .3), 1.5, 1.05), 0.6)
    d = smin(d, capsule(P, (-4.3, 33.4, .3), (-4.95, 38.4, .5), 1.0, .62), 0.4)
    sl = capsule(P, (-3.9, 31.9, .2), (-3.6, 21.5, -.3), 1.35, 1.05)
    sl = smin(sl, capsule(P, (-2.6, 29.6, .2), (-4.2, 32.6, .2), 1.55, 1.35), 0.5)
    sl = sl - 0.3 * crease((X + .28 * Y) * 1.9 + 0.5 * np.sin(Y * .6)) - 0.12 * crease(Z * 2.6 + Y * .5)
    d = smin(d, sl + 0.12, 0.3)
    # 右手: 柄を握る指
    d = smin(d, ellipsoid(P, (-5.0, 39.0, .5), (.78, 1.05, .8)), 0.25)
    for i in range(4):
        d = smin(d, capsule(P, (-5.65, 38.45 + i * .38, .75), (-4.55, 38.5 + i * .38, 1.2), .2), 0.06)
    # 左腕: 肘を曲げて銘板を抱える
    d = smin(d, capsule(P, (3.2, 26.0, 0), (5.7, 20.4, .1), 1.4, 1.4) - 0.22 * crease(Y * 1.1 + X * 1.7), 0.7)
    d = smin(d, capsule(P, (5.9, 20.0, .1), (7.6, 19.6, 2.3), 1.25, .75), 0.5)
    d = smin(d, capsule(P, (5.9, 20.5, -.2), (6.0, 13.6, -.4), 1.25, .8) - 0.3 * crease((X - .5 * Z) * 2.3 + .3 * np.sin(Y)), 0.4)
    d = smin(d, capsule(P, (7.6, 19.6, 2.3), (8.6, 20.6, 2.4), .62, .5), 0.3)
    for i in range(4):
        d = smin(d, capsule(P, (8.75, 20.5 + i * .33, 1.9), (8.15 + .05 * i, 20.75 + i * .33, 2.75), .19), 0.05)
    # 足 (サンダルの先)
    for fx, fz in ((-1.7, 4.4), (1.6, 3.6)):
        d = smin(d, ellipsoid(P, (fx, .45, fz), (.75, .6, 1.5)), 0.15)
    return np.maximum(d, -Y)


def rot_xyz(rx, ry, rz):
    cx, sx, cy, sy, cz, sz = math.cos(rx), math.sin(rx), math.cos(ry), math.sin(ry), math.cos(rz), math.sin(rz)
    return (np.array([[cz, -sz, 0], [sz, cz, 0], [0, 0, 1]]) @ np.array([[cy, 0, sy], [0, 1, 0], [-sy, 0, cy]]) @ np.array([[1, 0, 0], [0, cx, -sx], [0, sx, cx]])).astype(np.float32)


HEAD = (0.4, 31.2, 0.45)


def statue_head(P):
    P = [P[i] - HEAD[i] for i in range(3)]
    X, Y, Z = P
    A = np.abs(X)
    S = [A, Y, Z]
    d = ellipsoid(P, (0, .45, 0), (1.42, 2.15, 1.72))
    d = smin(d, ellipsoid(P, (0, -.8, .5), (1.2, 1.55, 1.12)), .5)          # 頬・あご
    d = smin(d, ellipsoid(P, (0, -2.0, 1.12), (.42, .34, .38)), .35)
    d = smin(d, capsule(S, (.2, .62, 1.6), (.95, .55, 1.2), .13), .16)        # 眉
    d = -smin(-d, ellipsoid(S, (.55, .24, 1.95), (.42, .22, .42)), .12)       # 目のくぼみ
    d = smin(d, ellipsoid(S, (.55, .2, 1.36), (.36, .2, .26)), .03)           # 目とまぶた
    d = np.minimum(d, capsule(S, (.24, .3, 1.55), (.58, .4, 1.6), .05))
    d = np.minimum(d, capsule(S, (.58, .4, 1.6), (.92, .25, 1.36), .05))
    d = smin(d, capsule(P, (0, .55, 1.64), (0, -.5, 1.98), .15, .2), .12)     # 鼻
    d = smin(d, ellipsoid(S, (.18, -.56, 1.7), (.17, .13, .2)), .08)
    d = smin(d, capsule(S, (0, -1.0, 1.72), (.46, -1.06, 1.46), .12, .05), .06)
    d = smin(d, capsule(S, (0, -1.25, 1.68), (.38, -1.2, 1.47), .13, .05), .06)
    d = np.maximum(d, -capsule(S, (0, -1.115, 1.86), (.46, -1.12, 1.56), .035))
    d = smin(d, capsule(P, (0, -1.2, -.1), (0, -3.6, -.4), 1.02, 1.2), .35)   # 首
    wave = crease(Y * 5.2 + A * 2.6 + 0.8 * np.sin(Z * 2.3))
    hair = ellipsoid(S, (1.1, .3, .15), (.5, 1.35, 1.25)) - .08 * wave
    hair = np.minimum(hair, ellipsoid(P, (0, .7, -.55), (1.62, 1.75, 1.7)) - .08 * wave)
    hair = smin(hair, ellipsoid(P, (0, -.5, -1.9), (.95, .85, .8)) - .08 * wave, .3)
    hair = np.maximum(hair, -ellipsoid(P, (0, -.35, 1.9), (1.12, 1.55, 1.3)))
    d = smin(d, hair, .06)
    for sx in (-1, 1):   # 肩へ垂れる巻き毛
        d = smin(d, capsule(P, (sx * 1.15, -1.0, -.7), (sx * 1.35, -3.9, -.1), .42, .3) - .12 * crease(Y * 3.4 + X * 2), .1)
    # 前髪: 額の真ん中で分けた波
    fr = ellipsoid(P, (0, 1.15, .35), (1.42, .9, 1.46)) - .07 * crease(A * 4.5 + Y * 2.5)
    return smin(d, np.maximum(fr, (.86 - .3 * A) - Y), .05)


def statue_crown(P):
    P = [P[i] - HEAD[i] - (0, .4, 0)[i] for i in range(3)]
    X, Y, Z = P
    # 冠の帯 (前で高い) と展望窓
    c, s = math.cos(-.2), math.sin(-.2)
    Yt, Zt = c * (Y - 1.55) - s * Z, s * (Y - 1.55) + c * Z
    R = np.sqrt((X / 1.0) ** 2 + (Zt * .92) ** 2)
    hgt = .42 + .3 * np.clip(Zt / 1.9, -.4, 1)
    band = np.maximum(np.abs(R - 1.88) - .16, np.abs(Yt) - hgt)
    ang = np.arctan2(X, Zt)
    win = np.maximum(np.abs(np.mod(ang * 1.88 / .3, 1) - .5) * .3 - .095, np.abs(Yt - .05) - .24)
    band = np.maximum(band, -np.maximum(np.maximum(win, 1.92 - R), -Zt))
    d = band
    lip = np.maximum(np.abs(R - 1.95) - .2, np.minimum(np.abs(Yt - hgt) - .09, np.abs(Yt + hgt) - .09))
    d = np.minimum(d, lip)
    for i in range(7):   # 7 本の光
        t = math.radians(-81 + 27 * i)
        p0 = np.array([math.sin(t) * 1.75, 1.75 + .25 * math.cos(t), .35 + .75 * math.cos(t)])
        dr = np.array([math.sin(t), math.cos(t) * .97 + .08, .12]); dr /= np.linalg.norm(dr)
        d = np.minimum(d, capsule(P, p0, p0 + dr * 3.1, .27, .05))
    return d


def liberty():
    m = Mesh()
    lat, lon = 40.689253, -74.044532
    fort = osm("fort", lat, lon)
    wall = (158, 148, 130)
    base_top = [((x * .972), (z * .972)) for x, z in fort.exterior.coords]
    # 星形の要塞 (フォート・ウッド): 少し内へ倒れた石の壁、胸壁、芝と歩く道
    m.wall(list(fort.exterior.coords), -3.0, 9.0, wall, STONE, top=base_top)
    top = Polygon(base_top)
    m.cornice(top, 9.0, .7, .35, (170, 160, 142))
    m.prism(top.difference(top.buffer(-1.2, join_style=2)), 9.7, 10.8, wall, STONE, roof=(172, 162, 144))
    m.cap(top.buffer(-1.1, join_style=2), 9.75, (150, 146, 136))
    rot = math.radians(147 - 180)       # 正面 (方位 147 度) が正方形の辺に直角
    sq = lambda w: rect((0, 0), (w, w), rot)
    inner = top.buffer(-5.0, join_style=2).difference(sq(41))
    m.prism(inner, 9.7, 10.3, (96, 118, 70), GRASS, roof=(96, 118, 70), roof_kind=GRASS)
    g, g2 = (186, 172, 150), (198, 185, 163)
    m.prism(sq(39.7), 9.7, 14.0, g, STONE, roof=(165, 158, 146))
    m.balustrade(sq(39.7), 14.0, 1.1, g2)
    # 台座: 段 → 盾の並ぶ帯 → 粗い石の胴 (列柱の柱廊) → 展望の回廊
    y = 14.0
    for w0, w1, h in ((27.0, 26.2, 1.6), (25.4, 24.4, 2.4)):
        a, b = sq(w0), sq(w1)
        m.wall(list(a.exterior.coords), y, y + h, g, STONE, top=list(b.exterior.coords))
        m.cap(a, y + h, g2)
        y += h
    m.wall(list(sq(20.6).exterior.coords), y, 26.0, g, STONE, top=list(sq(18.6).exterior.coords))
    m.cornice(sq(18.6), 26.0, 1.2, .8, g2)
    F = np.array([math.sin(math.radians(147)), -math.cos(math.radians(147))])
    R = np.array([F[1], -F[0]])
    for k in range(4):                  # 盾 (各面 10 個)
        t = k * math.pi / 2
        f = F * math.cos(t) + R * math.sin(t); r = np.array([f[1], -f[0]])
        for i in range(10):
            c = f * 10.05 + r * (i - 4.5) * 1.78
            m.prism(rect(tuple(c), (1.25, .7), math.atan2(r[1], r[0])), 22.6, 24.0, g2, PLAIN, bottom=True)
    # 胴 27.2 → 43.6: 四隅は粗石の太い柱、間は奥まった 3 つの開口と 4 本の角柱
    y0, y1 = 27.2, 42.4
    wb, wt = 17.6, 15.6
    m.wall(list(sq(wb - 3.0).exterior.coords), y0, y1, (120, 110, 96), STONE, top=list(sq(wt - 2.6).exterior.coords))
    m.cap(sq(wb), y0 + .02, g2)
    def lerp_w(yy):
        return wb + (wt - wb) * (yy - y0) / (y1 - y0)
    for k in range(4):
        t = k * math.pi / 2
        f = F * math.cos(t) + R * math.sin(t); r = np.array([f[1], -f[0]])
        def slab(x0, x1, ya, yb, dep=1.55, col=g, kind=STONE, out=0.0):
            """面 k の上の板: 横 x0..x1 (半幅に対する割合), 高さ ya..yb"""
            P0 = []
            for yy in (ya, yb):
                h = lerp_w(yy) / 2
                for x in (x0, x1):
                    for o in (h + out, h + out - dep):
                        q = f * o + r * x * h
                        P0.append((q[0], yy, q[1]))
            a0, a1, b0, b1, c0, c1, d0, d1 = P0   # a = 下左(外,内) b = 下右 c = 上左 d = 上右
            m.quad(a0, b0, d0, c0, col, kind); m.quad(a1, a0, c0, c1, col, kind); m.quad(b0, b1, d1, d0, col, kind)
            m.quad(c0, d0, d1, c1, col, PLAIN); m.quad(a1, b1, b0, a0, col, PLAIN)
        for sgn in (-1, 1):             # 粗石の隅 (1 段ずつ少し出す)
            n = 13
            for i in range(n):
                ya, yb = y0 + (y1 - y0) * i / n, y0 + (y1 - y0) * (i + 1) / n
                lo, hi = (.58 if i % 2 else .62), 1.0 + .012
                slab(*((lo, hi) if sgn > 0 else (-hi, -lo)), ya + .07, yb - .07, 1.4, g, STONE, .18)
            slab(*((.62, 1.0) if sgn > 0 else (-1.0, -.62)), y0, y1, 1.4, (150, 138, 120), STONE)
        slab(-.62, .62, y0, 31.4)
        slab(-.62, .62, 31.4, 32.0, 1.6, g2, PLAIN, .2)
        slab(-.62, .62, 40.0, y1)
        for i in range(4):
            x = -.56 + i * .3733
            slab(x - .075, x + .075, 32.0, 40.0, 1.1, g2, PLAIN)
            slab(x - .1, x + .1, 39.4, 40.0, 1.2, g2, PLAIN, .1)
            slab(x - .1, x + .1, 32.0, 32.5, 1.2, g2, PLAIN, .1)
    m.cornice(sq(wt), y1, 1.8, 1.0, g2)
    m.prism(sq(wt + 1.6), 44.2, 44.5, g2, PLAIN)
    m.balustrade(sq(wt + 1.6), 44.5, 1.1, g2)
    m.prism(sq(13.6), 44.5, 46.2, g, STONE)
    m.prism(sq(12.7), 46.2, 46.9, (112, 160, 143), COPPER)
    # 像
    T = np.array([[R[0], 0, F[0]], [0, 1, 0], [R[1], 0, F[1]]])   # 像の座標 → 世界
    # R = 正面から見て右 = up x F
    T[:, 0] = np.cross([0, 1, 0], [F[0], 0, F[1]])
    def put(v, n, f, col, kind=COPPER):
        m.tri_mesh((T @ v.T).T + np.array([0, 46.9, 0]), (T @ n.T).T, f, col, kind)
    h = float(os.environ.get("LM_STEP", "0.11"))
    v, n, f, ao = mesh_sdf(statue_body, (-7.2, -.2, -6.2), (10.2, 40.6, 7.0), h, 17000)
    put(v, n, f, patina(v, n, ao))
    v, n, f, ao = mesh_sdf(statue_head, (-4.6, 27.6, -3.0), (5.4, 34.6, 3.8), h * .45, 8000)
    put(v, n, f, patina(v, n, ao))
    v, n, f, ao = mesh_sdf(statue_crown, (-4.8, 31.4, -2.6), (5.6, 37.8, 3.8), h * .5, 5000)
    put(v, n, f, patina(v, n, ao))
    # 銘板 (JULY IV MDCCLXXVI)
    Rt = rot_xyz(-.12, -.45, -.3)
    v, n, f, ao = mesh_sdf(lambda P: np.minimum(obox(P, (7.1, 22.0, 2.25), (2.0, 3.4, .28), Rt), np.maximum(obox(P, (7.1, 22.0, 2.25), (2.07, 3.5, .36), Rt), -obox(P, (7.1, 22.0, 2.25), (1.8, 3.2, .8), Rt))),
                           (3.6, 17.6, -.4), (10.6, 26.4, 4.8), .08, 900)
    put(v, n, f, patina(v, n, np.maximum(ao, .6)))
    # たいまつ
    s = Mesh()
    ax = (-5.0, .5)
    s.lathe(ax, [(.0, 37.2), (.32, 37.4), (.42, 38.2), (.42, 39.9), (.62, 40.3), (.5, 40.7), (.72, 41.6), (1.25, 42.3), (1.75, 42.55), (1.75, 42.75), (0, 42.76)], 16, VERDIGRIS, COPPER)
    s.lathe(ax, [(1.72, 42.7), (1.72, 43.5)], 16, (92, 134, 120), COPPER)
    s.lathe(ax, [(1.62, 43.5), (1.62, 42.7)], 16, (92, 134, 120), COPPER)
    s.lathe(ax, [(1.62, 43.5), (1.72, 43.5)], 16, VERDIGRIS, COPPER)
    s.lathe(ax, [(.8, 42.7), (.75, 43.6), (1.0, 43.8), (0, 43.85)], 12, VERDIGRIS, COPPER)
    put(np.array(s.v), np.array(s.n), np.array(s.f), np.array(s.c)[:, :3])
    def flame(P):
        X, Y, Z = P
        w = .28 * np.sin(Y * 2.6)
        d = capsule([X - ax[0] - w * .5, Y, Z - ax[1] - w * .3], (0, 44.4, 0), (0, 45.95, 0), .92, .1)
        return d - .13 * crease(3 * np.arctan2(X - ax[0], Z - ax[1]) + Y * 2.2)
    v, n, f, ao = mesh_sdf(flame, (-6.6, 43.2, -1.1), (-3.4, 46.6, 2.1), .06, 900)
    put(v, n, f, np.array([[236, 178, 62]]) * (.6 + .4 * ao)[:, None], GLOW)
    m.write("liberty")


# ------------------------------------------------------------------ リバプールのスリー・グレイセス

def liver_bird(P):
    X, Y, Z = P      # 前 = z、高さ 5.5 m
    A = [np.abs(X), Y, Z]
    d = ellipsoid(P, (0, 2.3, -.1), (.62, 1.25, .85))
    d = smin(d, capsule(P, (0, 3.0, .3), (0, 4.35, .55), .42, .24), .3)
    d = smin(d, ellipsoid(P, (0, 4.6, .7), (.27, .27, .42)), .12)
    d = np.minimum(d, capsule(P, (0, 4.6, 1.0), (0, 4.35, 1.75), .14, .05))
    d = np.minimum(d, capsule(P, (-.35, 4.2, 1.6), (.35, 4.4, 1.6), .1, .06))
    for a, b, w in (((.4, 3.0, -.2), (1.9, 4.3, -.5), .3), ((1.9, 4.3, -.5), (2.5, 5.3, -.7), .2), ((.5, 2.6, -.2), (2.2, 3.4, -.6), .26), ((1.2, 3.4, -.3), (2.5, 4.4, -.7), .24), ((.5, 2.2, -.3), (1.7, 2.6, -.7), .22)):
        d = smin(d, capsule(A, a, b, w, .1), .22)
    d = smin(d, capsule(P, (0, 1.6, -.6), (0, .5, -1.4), .45, .25), .2)
    return smin(d, capsule(A, (.25, 1.4, 0), (.3, 0, .1), .2, .16), .1)


def rounded(poly, r):
    return poly.buffer(-r).buffer(r)


def royal_liver():
    lat, lon = 53.405837, -2.995896
    m = Mesh()
    g, g2, roof = GRANITE, (218, 212, 198), ROOF
    out = osm("liver", lat, lon)
    body = out.buffer(-.9, join_style=2).buffer(.5, join_style=2)
    for c in ("liver_court_w", "liver_court_e"):
        body = body.difference(osm(c, lat, lon))
    solid = Polygon(body.exterior)
    m.prism(out, -3.0, 9.0, (190, 184, 170), ARCH, 4.4, 2, roof=g2)
    m.cornice(out, 9.0, .9, .5, g2)
    m.prism(body, 9.9, 34.8, g, WINDOW, 3.7, 6, roof=roof)
    m.cornice(solid, 34.8, 1.8, 1.7, g2)
    up = solid.buffer(-1.6, join_style=2)
    for c in ("liver_court_w", "liver_court_e"):
        up = up.difference(osm(c, lat, lon))
    m.prism(up, 36.6, 46.0, g, ARCH, 3.7, 2, roof=roof)
    m.cornice(Polygon(up.exterior), 46.0, 1.0, .8, g2)
    attic = Polygon(up.exterior).buffer(-2.2, join_style=2)
    for c in ("liver_court_w", "liver_court_e"):
        attic = attic.difference(osm(c, lat, lon).buffer(1.2, join_style=2))
    m.prism(attic, 47.0, 51.5, (176, 172, 162), WINDOW, 3.4, 1, roof=roof)
    ax = np.array([36.9 + 24.6, -(21.4 + 15.0)]); ax = ax / np.linalg.norm(ax)      # 長い方の軸 (街側へ)
    rot = math.atan2(ax[1], ax[0])
    side = np.array([-ax[1], ax[0]])
    for x, n in ((42.7, 1.1), (-35.8, .6), (-15.3, -33.0), (21.8, 34.8)):            # 四隅寄りの小塔
        c = (x, -n)
        m.box(c, (7.6, 7.6), rot, 46.0, 52.5, g, STONE)
        m.cornice(rect(c, (7.6, 7.6), rot), 52.5, .7, .5, g2)
        m.lathe(c, [(2.9, 53.2), (2.9, 56.6)], 12, g, ARCH, bay_n=8)
        m.lathe(c, [(2.9, 56.6), (3.3, 56.8), (3.3, 57.3), (2.8, 57.4)], 12, g2)
        m.dome(c, 2.8, 57.4, 3.0, 12, (190, 186, 174))
        m.lathe(c, [(.35, 60.2), (.3, 61.4), (0, 62.6)], 6, g2)
    bv, bn, bf, bao = mesh_sdf(liver_bird, (-3.2, -.1, -2.2), (3.2, 5.8, 2.3), .1, 1100)
    for c, s in (((33.65, -19.3), 1), ((-27.75, 17.4), -1)):                          # 時計塔 (街側・川側)
        c = np.array(c)
        q = lambda w: rect(tuple(c), (w, w), rot)
        m.prism(q(16.5), 46.0, 58.0, g, ARCH, 4.1, 2)
        m.cornice(q(16.5), 58.0, 1.0, .8, g2)
        m.balustrade(q(16.5), 59.0, 1.2, g2)
        m.prism(q(13.6), 59.0, 68.0, g, ARCH, 4.5, 1)
        m.cornice(q(13.6), 68.0, 1.0, .7, g2)
        m.prism(q(12.0), 69.0, 79.4, g, STONE)
        m.cornice(q(12.0), 79.4, 1.1, .9, g2)
        for sx in (-1, 1):
            for sz in (-1, 1):
                t = tuple(c + ax * sx * 5.4 + side * sz * 5.4)
                m.lathe(t, [(1.05, 59.0), (1.05, 80.5)], 8, g2)                       # 隅の丸い付け柱と小さな丸屋根
                m.lathe(t, [(1.0, 80.5), (1.0, 82.2)], 8, g)
                m.dome(t, 1.15, 82.2, 1.5, 8, (190, 186, 174), n=3)
        for k in range(4):                                                            # 文字盤 (直径 7.6 m): 川側の塔は 3 面、街側は 1 面
            d = [ax * s, side, -side, -ax * s][k]
            if s > 0 and k > 0 or k == 3:
                continue
            r = np.array([d[1], -d[0]])
            ce = c + d * 6.0
            seg = 24
            for rr, dep, col, kind in ((4.25, .45, g2, PLAIN), (3.8, .7, (236, 232, 216), CLOCK)):
                ring = [(math.cos(TAU * i / seg), math.sin(TAU * i / seg)) for i in range(seg)]
                p = [(ce[0] + d[0] * dep, 74.2, ce[1] + d[1] * dep)] + [(ce[0] + d[0] * dep + r[0] * a * rr, 74.2 + b * rr, ce[1] + d[1] * dep + r[1] * a * rr) for a, b in ring]
                m.add(p, [[0, i + 1, (i + 1) % seg + 1] for i in range(seg)], (d[0], 0, d[1]), col, kind, [(0, 0)] + ring)
                for i in range(seg):
                    a, b = ring[i], ring[(i + 1) % seg]
                    pt = lambda w, o: (ce[0] + d[0] * o + r[0] * w[0] * rr, 74.2 + w[1] * rr, ce[1] + d[1] * o + r[1] * w[0] * rr)
                    m.quad(pt(b, 0), pt(a, 0), pt(a, dep), pt(b, dep), g2)
        ct = tuple(c)
        m.lathe(ct, [(5.6, 80.5), (5.6, 81.3)], 20, g2); m.lathe(ct, [(5.6, 81.3), (0, 81.31)], 20, g2)
        m.lathe(ct, [(3.7, 81.3), (3.7, 88.6)], 16, (150, 146, 136), ARCH, bay_n=8)
        m.columns(ct, 4.8, 12, .48, 81.3, 88.4, g2)
        m.lathe(ct, [(4.2, 88.4), (5.5, 88.5), (5.7, 89.6), (5.0, 89.7), (4.7, 90.5), (0, 90.51)], 20, g2)
        m.lathe(ct, [(2.3, 90.5), (2.3, 94.6)], 12, (150, 146, 136), ARCH, bay_n=8)
        m.columns(ct, 2.75, 8, .28, 90.5, 94.4, g2)
        m.lathe(ct, [(2.6, 94.4), (3.3, 94.6), (3.3, 95.2), (2.9, 95.3)], 16, g2)
        m.dome(ct, 2.9, 95.2, 2.7, 16, (190, 186, 174))
        m.lathe(ct, [(.9, 97.6), (.9, 98.4), (0, 98.41)], 8, g2)
        d = ax * s                                                                    # 鳥: 川側は海、街側は街を見る
        X = np.cross([0, 1, 0], [d[0], 0, d[1]])
        T = np.stack([X, [0, 1, 0], [d[0], 0, d[1]]], 1)
        m.tri_mesh((T @ bv.T).T + np.array([c[0], 98.3, c[1]]), (T @ bn.T).T, bf, patina(bv, bn, bao), COPPER)
    m.write("royal_liver")


def cunard():
    lat, lon = 53.405131, -2.995602
    m = Mesh()
    p, p2 = PORTLAND, (224, 219, 207)
    base = osm("cunard", lat, lon).union(osm("cunard_top", lat, lon)).convex_hull
    # ルネサンスの宮殿風: 粗石の下 2 階、大きな窓の階、深い軒、屋上の手すりと奥の階
    m.prism(base.buffer(.5, join_style=2), -3.0, 2.2, (186, 180, 168), STONE)
    m.prism(base, 2.2, 11.4, (200, 194, 181), ARCH, 4.9, 1, roof=p2)
    m.cornice(base, 11.4, .8, .5, p2)
    b2 = base.buffer(-.4, join_style=2)
    m.prism(b2, 12.2, 27.2, p, WINDOW, 4.9, 3, roof=p2)
    m.cornice(b2, 27.2, .6, .4, p2)
    m.prism(b2, 27.8, 31.8, p, WINDOW, 4.9, 1, roof=p2)
    m.cornice(b2, 31.8, 2.4, 2.1, p2)
    m.balustrade(b2, 34.2, 1.5, p2)
    m.prism(b2.buffer(-4.5, join_style=2), 34.2, 39.2, (190, 186, 176), WINDOW, 4.0, 1, roof=ROOF)
    top = osm("cunard_top", lat, lon)
    m.prism(top, 39.2, 43.0, (176, 172, 164), STONE, roof=ROOF)
    m.write("cunard")


def port_of_liverpool():
    lat, lon = 53.404395, -2.994916
    m = Mesh()
    p, p2 = PORTLAND, (224, 219, 207)
    body = osm("pol", lat, lon)
    dome = (152, 172, 160)
    rot = math.atan2(-(45.6 - 23.7), 8.1 + 35.6)
    m.prism(body, -3.0, 9.5, (198, 192, 180), ARCH, 4.6, 2, roof=p2)
    m.cornice(body, 9.5, .7, .5, p2)
    m.prism(body, 10.2, 25.4, p, WINDOW, 4.0, 4, roof=p2)
    m.cornice(body, 25.4, 1.5, 1.4, p2)
    b2 = body.buffer(-.9, join_style=2)
    m.prism(b2, 26.9, 31.0, p, WINDOW, 4.0, 1, roof=ROOF)
    m.balustrade(b2, 31.0, 1.3, p2)
    c0 = (-4.7, 4.4)
    corners = [(11.0, -42.7), (-36.9, -18.9), (-5.9, 43.3), (42.6, 18.9)]
    for c in corners:                                                              # 四隅の八角の塔と丸屋根
        m.lathe(c, [(4.4, 26.9), (4.4, 31.0)], 8, p, STONE, smooth=False, rot=rot + TAU / 16)
        m.lathe(c, [(4.4, 31.0), (4.9, 31.3), (4.9, 32.2), (4.2, 32.3)], 8, p2, smooth=False, rot=rot + TAU / 16)
        m.lathe(c, [(3.6, 32.2), (3.6, 39.0)], 16, p, ARCH, bay_n=8)
        m.columns(c, 4.0, 8, .33, 32.2, 38.8, p2)
        m.lathe(c, [(3.8, 38.8), (4.6, 39.0), (4.6, 39.9), (4.0, 40.0)], 16, p2)
        m.dome(c, 4.0, 40.0, 5.6, 16, dome, COPPER)
        m.lathe(c, [(.95, 45.0), (.95, 47.2), (1.2, 47.4), (0, 48.8)], 8, p2)
    # 真ん中の大きな丸屋根: 十字の翼、柱を巡らせた胴、緑青の屋根、頂塔 (71 m)
    for a in (0, math.pi / 2):
        r = rect(c0, (38, 15), rot + a)
        m.prism(r, 31.0, 38.5, p, ARCH, 4.0, 1, roof=ROOF)
        m.cornice(r, 38.5, .9, .6, p2)
    m.box(c0, (25, 25), rot, 31.0, 38.0, p, STONE)
    m.lathe(c0, [(12.0, 38.0), (12.0, 41.0), (0, 41.01)], 8, p, STONE, smooth=False, rot=rot + TAU / 16)
    m.lathe(c0, [(8.7, 41.0), (8.7, 50.2)], 32, (184, 179, 167), ARCH, bay_n=16)
    m.columns(c0, 10.0, 16, .55, 41.0, 49.8, p2, rot=TAU / 32)
    m.lathe(c0, [(8.8, 49.8), (10.9, 50.0), (10.9, 51.3), (9.9, 51.4), (9.9, 52.4), (9.2, 52.5)], 32, p2)
    m.dome(c0, 9.2, 52.4, 11.6, 32, dome, COPPER, n=9)
    for i in range(16):                                                            # 屋根の肋
        t = TAU * i / 16
        for k in range(8):
            a0, a1 = k / 9 * math.pi / 2, (k + 1) / 9 * math.pi / 2
            P = lambda a, w, o: ((c0[0] + (9.2 * math.cos(a) + o) * math.cos(t) - w * math.sin(t)), 52.4 + (11.6 + o) * math.sin(a), (c0[1] + (9.2 * math.cos(a) + o) * math.sin(t) + w * math.cos(t)))
            m.quad(P(a0, .22, .25), P(a0, -.22, .25), P(a1, -.18, .25), P(a1, .18, .25), (168, 186, 175), COPPER)
    m.lathe(c0, [(2.2, 63.4), (2.2, 63.9)], 12, p2)
    m.lathe(c0, [(1.3, 63.9), (1.3, 68.0)], 8, p, ARCH, bay_n=8)
    m.columns(c0, 1.75, 8, .2, 63.9, 67.8, p2, seg=5)
    m.lathe(c0, [(1.6, 67.8), (2.1, 68.0), (2.1, 68.5), (1.7, 68.6)], 12, p2)
    m.dome(c0, 1.7, 68.6, 1.6, 12, dome, COPPER, n=4)
    m.lathe(c0, [(.2, 70.0), (.15, 71.6), (0, 72.4)], 5, p2)
    m.write("port_of_liverpool")


# ------------------------------------------------------------------ タイタニック・ベルファスト

def titanic_belfast():
    lat, lon = 54.608130, -5.909927
    m = Mesh()
    pts = [np.array(p) for p in list(osm("titanic", lat, lon).exterior.coords)[:-1]]
    c = np.array([0.4, .5])
    R = np.array([np.linalg.norm(p - c) for p in pts])
    rm = 46.0
    skin, glass = (188, 196, 202), (92, 112, 124)
    # 船首 4 つ: 先ほど高く (38 m)、上ほど外へ反り出す。奥まった所はガラスの吹き抜け
    def ring(t):
        out = []
        for p, r in zip(pts, R):
            u = min(r / rm, 1.0) ** 2
            k = 1.0 - .34 * u * (1 - t) ** 1.35
            h = (27.0 + 11.5 * min(r / rm, 1.0) ** 1.6) if r > 24 else 27.0
            q = c + (p - c) * k
            out.append((q[0], t * h, q[1]))
        return out
    n = len(pts)
    area = sum(pts[i][0] * pts[(i + 1) % n][1] - pts[(i + 1) % n][0] * pts[i][1] for i in range(n))
    order = list(range(n)) if area < 0 else list(range(n))[::-1]
    levels = [0, .14, .3, .46, .62, .78, .9, 1.0]
    rings = [ring(t) for t in levels]
    m.wall([(a, b) for a, _, b in rings[0]], -3.0, 0.0, (90, 92, 94), PLAIN)
    along = 0.0
    for i in range(n):
        a, b = order[i], order[(i + 1) % n]
        L = np.linalg.norm(pts[a] - pts[b])
        inner = max(R[a], R[b]) < 26
        for k in range(len(levels) - 1):
            p, q, r, s = rings[k][a], rings[k][b], rings[k + 1][b], rings[k + 1][a]
            if inner:
                w = max(1, round(L / 2.4))
                m.quad(p, q, r, s, glass, GLASS, [(0, k), (w, k), (w, k + 1), (0, k + 1)], (L / w, 4.0))
            else:       # 銀色の三角の板 (約 3000 枚) はシェーダーが描く。UV = 板の升目
                u0, u1 = along / 2.6, (along + L) / 2.6
                m.quad(p, q, r, s, skin, STEEL, [(u0, p[1] / 2.6), (u1, q[1] / 2.6), (u1, r[1] / 2.6), (u0, s[1] / 2.6)], (2.6, 2.6))
        along += L
    top = rings[-1]
    apex = (c[0], 24.0, c[1])
    for i in range(n):      # 屋根: 船首の甲板が真ん中へ下る
        a, b = order[i], order[(i + 1) % n]
        p = [top[a], top[b], apex]
        nn = np.cross(np.subtract(p[1], p[0]), np.subtract(p[2], p[0]))
        f = [[0, 1, 2]] if nn[1] > 0 else [[0, 2, 1]]
        m.add(p, f, nn * np.sign(nn[1]), (128, 134, 140), PLAIN)
    m.box(tuple(c), (15, 15), .2, 22.0, 29.5, glass, GLASS, bay=2.5, floors=2, roof=(150, 156, 160))
    m.write("titanic_belfast")


ALL = {"liberty": liberty, "royal_liver": royal_liver, "cunard": cunard, "port_of_liverpool": port_of_liverpool, "titanic_belfast": titanic_belfast}
if __name__ == "__main__":
    for k in sys.argv[1:] or ALL:
        ALL[k]()
