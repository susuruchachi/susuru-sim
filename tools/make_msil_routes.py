"""sim/data/msil_routes.json を作る: 海しる (海上保安庁) の港則法航路と海交法航路 (面) の真ん中の線。

使い方: python3 tools/make_msil_routes.py [鍵]
  鍵は海しるの開発者ポータル (https://portal.msil.go.jp/) の subscription key (無ければお試しの鍵)。
  shapely が要る。出力は SeaRoutes が読む (アプリは海しるに繋がなくても使える)。

航路の面の真ん中の線: 縁を細かく区切った点のボロノイ図の辺のうち面の内側にあるもの (中心軸) をつなぎ、
一番長い道を取って 20 m で間引く。
出典: 海しる (海上保安庁)
"""
import heapq
import json
import math
import os
import sys
import urllib.request

from shapely.geometry import LineString, MultiPoint, Point, shape
from shapely.ops import voronoi_diagram

KEY = sys.argv[1] if len(sys.argv) > 1 else "0e83ad5d93214e04abf37c970c32b641"
URL = ("https://api.msil.go.jp/{api}/traffic-route/v2/MapServer/3/query?f=geojson&where=1%3D1&returnGeometry=true"
       "&outFields=*&geometry=122,20,154,46.5&geometryType=esriGeometryEnvelope&inSR=4326&outSR=4326"
       "&spatialRel=esriSpatialRelIntersects&resultOffset={off}&subscription-key={key}")
OUT = os.path.join(os.path.dirname(__file__), "..", "sim", "data", "msil_routes.json")
# sea_routes.json に法令の XML から作った一方通行つきの線があるもの
SKIP = {"浦賀水道航路", "中ノ瀬航路"}


def fetch(api):
    out, off = [], 0
    while True:
        req = urllib.request.Request(URL.format(api=api, off=off, key=KEY), headers={"User-Agent": "susuru-sim tools"})
        fs = json.load(urllib.request.urlopen(req, timeout=60)).get("features", [])
        out += fs
        if len(fs) < 1000:
            return out
        off += 1000


def centerline(poly_ll):
    """lon/lat の面 → 真ん中の線 (lon/lat の点の列)"""
    c = poly_ll.centroid
    kx = 111320.0 * math.cos(math.radians(c.y))
    ky = 110540.0
    to_m = lambda x, y: ((x - c.x) * kx, (y - c.y) * ky)
    from shapely.ops import transform
    import warnings
    warnings.simplefilter("ignore", DeprecationWarning)
    poly = transform(lambda x, y, z=None: to_m(x, y), poly_ll).buffer(0)
    if poly.geom_type == "MultiPolygon":
        poly = max(poly.geoms, key=lambda g: g.area)
    step = max(5.0, min(40.0, math.sqrt(poly.area) / 30.0))
    ring = poly.exterior
    pts = [ring.interpolate(d) for d in [i * step for i in range(int(ring.length / step))]]
    vor = voronoi_diagram(MultiPoint(pts), edges=True)
    inner = poly.buffer(-step * 0.5)
    graph = {}
    for e in getattr(vor, "geoms", [vor]):
        for seg in (getattr(e, "geoms", [e])):
            cs = list(seg.coords)
            for a, b in zip(cs, cs[1:]):
                if not inner.contains(LineString([a, b])):
                    continue
                ka, kb = (round(a[0], 2), round(a[1], 2)), (round(b[0], 2), round(b[1], 2))
                w = math.dist(a, b)
                graph.setdefault(ka, []).append((kb, w))
                graph.setdefault(kb, []).append((ka, w))
    if not graph:
        return None

    def far(s):
        dist, prev, h = {s: 0.0}, {}, [(0.0, s)]
        while h:
            d, u = heapq.heappop(h)
            if d > dist[u]:
                continue
            for v, w in graph[u]:
                if d + w < dist.get(v, 1e18):
                    dist[v], prev[v] = d + w, u
                    heapq.heappush(h, (d + w, v))
        t = max(dist, key=dist.get)
        return t, prev

    # 一番大きい塊の中で一番長い道 (2 回の最短路探し)
    start = max(graph, key=lambda k: len(graph[k]))
    a, _ = far(start)
    b, prev = far(a)
    path = [b]
    while path[-1] != a:
        path.append(prev[path[-1]])
    line = LineString(path).simplify(20.0)
    # 中心軸がうまく取れない (塊が切れた・幅広で短い面): 長い向きに直角に切った真ん中をつなぐ
    rect = poly.minimum_rotated_rectangle
    rc = list(rect.exterior.coords)
    e1, e2 = (rc[0], rc[1]), (rc[1], rc[2])
    long_e, short_e = (e1, e2) if math.dist(*e1) >= math.dist(*e2) else (e2, e1)
    if line.length < 0.6 * math.dist(*long_e):
        ux, uy = long_e[1][0] - long_e[0][0], long_e[1][1] - long_e[0][1]
        L = math.hypot(ux, uy)
        ux, uy = ux / L, uy / L
        W = math.dist(*short_e) * 2 + 100
        o = poly.centroid
        mids = []
        for i in range(int(L / 50) + 1):
            t = -L / 2 + i * 50.0
            cx, cy = o.x + ux * t, o.y + uy * t
            cut = LineString([(cx - uy * W, cy + ux * W), (cx + uy * W, cy - ux * W)]).intersection(poly)
            if not cut.is_empty:
                g = max(getattr(cut, "geoms", [cut]), key=lambda q: q.length)
                if g.length > 0:
                    mids.append(g.interpolate(0.5, normalized=True).coords[0])
        if len(mids) >= 2:
            line = LineString(mids).simplify(20.0)
    # 端を面の縁まで伸ばす (中心軸は角で縁から離れて終わる)
    cs = list(line.coords)
    if len(cs) >= 2:
        def ext(p, q):
            dx, dy = p[0] - q[0], p[1] - q[1]
            l = math.hypot(dx, dy) or 1.0
            far_p = (p[0] + dx / l * 5000, p[1] + dy / l * 5000)
            hit = LineString([p, far_p]).intersection(poly.exterior)
            if hit.is_empty:
                return p
            hs = [hit] if hit.geom_type == "Point" else [g for g in getattr(hit, "geoms", []) if g.geom_type == "Point"]
            if not hs:
                return p
            h = min(hs, key=lambda g: g.distance(Point(p)))
            return (p[0] + (h.x - p[0]) * 0.95, p[1] + (h.y - p[1]) * 0.95)
        cs[0] = ext(cs[0], cs[1])
        cs[-1] = ext(cs[-1], cs[-2])
    out = []
    for x, y in cs:
        out += [round(c.x + x / kx, 6), round(c.y + y / ky, 6)]
    return out


def main():
    lanes = []
    for api, law in [("act-on-port-regulations", "港則法"), ("maritime-traffic-safety-act", "海交法")]:
        for f in fetch(api):
            p = f["properties"]
            name = p.get("航路名", "")
            if name in SKIP:
                continue
            port = p.get("港名") or ""
            full = name if (law == "海交法" or name == port) else "%s %s" % (port, name)
            g = shape(f["geometry"])
            for poly in getattr(g, "geoms", [g]):
                pts = centerline(poly)
                if pts and len(pts) >= 4:
                    lanes.append({"n": full + " (" + law + ")", "t": "fairway", "o": False, "p": pts})
                else:
                    print("skip", full)
    with open(OUT, "w", encoding="utf-8") as fo:
        json.dump({"source": "海しる (海上保安庁)", "lanes": lanes}, fo, ensure_ascii=False, separators=(",", ":"))
    print(len(lanes), "lanes ->", OUT)


if __name__ == "__main__":
    main()
