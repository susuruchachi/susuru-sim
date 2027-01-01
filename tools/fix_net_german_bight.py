#!/usr/bin/env python3
"""世界の航路網 (sim/data/sea_routes.json の net) のドイツ湾を、本当の水路に合わせて直す。

元の網 (searoute の marnet) はエルベ川・ヴェーザー川の河口を、干潟 (ノイヴェルク島の南など) の上をまっすぐ横切る
線で結んでいた。EMODnet の水深で深い所を通る道 (A*) を探し、その線に置き換える。ヤーデ湾 (ヴィルヘルムスハーフェン) も足す。

make_sea_routes.py で sea_routes.json を作り直したら、そのあとに 1 回走らせる (直した後にもう一度走らせても変わらない)。
  python3 tools/fix_net_german_bight.py   (numpy, Pillow。水深 20 MB を取ってくる)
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
LA0, LA1, LO0, LO1 = 53.3, 54.5, 6.8, 10.1
URL = ("https://ows.emodnet-bathymetry.eu/wcs?service=WCS&version=2.0.1&request=GetCoverage&coverageId=emodnet__mean_2022"
       f"&format=image/tiff&subset=Lat({LA0},{LA1})&subset=Long({LO0},{LO1})")
OLD = [8.25, 53.9]          # 干潟の縁にあった分かれ道
SEA = [7.95, 54.0]          # 新しい分かれ道 (ヘルゴラントの南の深い海)
ELBE_END = [9.751, 53.555]  # ここから先 (ハンブルク港の中) は元の線
HAMBURG = [9.927, 53.545]
# 道の途中で必ず通る所 [lon, lat]。None をはさんだ所からは水深の値が無いので、まっすぐつなぐ
WAYS = {
    "elbe": [SEA, [8.2, 53.995], [8.7, 53.9], [9.15, 53.885], [9.5, 53.69], [9.55, 53.625], None,
             [9.576, 53.6125], [9.5931, 53.6051], [9.6081, 53.5978], [9.6213, 53.5927], [9.6399, 53.5872],   # リューエザント島の北の本流
             [9.6541, 53.5825], [9.704, 53.5653], ELBE_END, HAMBURG],
    "weser": [SEA, [7.9, 53.888], [7.98, 53.848], [8.08, 53.822], [8.537, 53.559]],
    "jade": [SEA, [7.83, 53.868], [8.17, 53.55]],
}


def depth():
    if len(sys.argv) > 1:
        b = open(sys.argv[1], "rb").read()
    else:
        b = urllib.request.urlopen(URL, timeout=180).read()
    a = np.array(Image.open(io.BytesIO(b)), dtype=float)
    a[~np.isfinite(a) | (a < -12000)] = 0
    return a


def astar(a, p, q):
    h, w = a.shape
    kx = (LO1 - LO0) / w * 111320 * math.cos(math.radians(53.8))
    ky = (LA1 - LA0) / h * 110570
    cell = lambda c: (int((LA1 - c[1]) / (LA1 - LA0) * h), int((c[0] - LO0) / (LO1 - LO0) * w))
    s, t = cell(p), cell(q)
    g = {s: 0.0}
    came = {}
    op = [(0.0, s)]
    done = set()
    while op:
        _, c = heapq.heappop(op)
        if c == t:
            break
        if c in done:
            continue
        done.add(c)
        for dy in (-1, 0, 1):
            for dx in (-1, 0, 1):
                n = (c[0] + dy, c[1] + dx)
                if n == c or not (0 <= n[0] < h and 0 <= n[1] < w):
                    continue
                d = -a[n]
                # 深さ 15 m より浅いほど高く (水路の真ん中へ寄る)。干潟は 60 倍
                k = 1.0 if d >= 15 else 1.0 + (15 - d) * 0.35 if d >= 5 else 60.0
                ng = g[c] + math.hypot(dx * kx, dy * ky) * k
                if ng < g.get(n, 1e18):
                    g[n] = ng
                    came[n] = c
                    heapq.heappush(op, (ng + math.hypot((n[1] - t[1]) * kx, (n[0] - t[0]) * ky), n))
    path = [t]
    while path[-1] != s:
        path.append(came[path[-1]])
    return [[LO0 + (x + 0.5) / w * (LO1 - LO0), LA1 - (y + 0.5) / h * (LA1 - LA0)] for y, x in reversed(path)]


def pull(a, p):
    """格子の階段をまっすぐに: 間の点より 1 m を超えて浅くならない限り、先の点へ飛ばす"""
    h, w = a.shape
    at = lambda c: -a[int((LA1 - c[1]) / (LA1 - LA0) * h), int((c[0] - LO0) / (LO1 - LO0) * w)]
    dp = [min(at(c), 15.0) for c in p]
    out = [p[0]]
    i = 0
    while i < len(p) - 1:
        j = min(len(p) - 1, i + 150)
        while j > i + 1:
            need = min(dp[i + 1:j]) - 1.0
            n = (j - i) * 2
            if all(at([p[i][k] + (p[j][k] - p[i][k]) * t / n for k in (0, 1)]) >= need for t in range(1, n)):
                break
            j -= 1
        out.append(p[j])
        i = j
    return out


def main():
    j = json.load(open(OUT, encoding="utf-8"))
    if not any(p[:2] == OLD or p[-2:] == OLD for p in j["net"]):
        print("もう直してある")
        return
    a = depth()
    net = []
    for p in j["net"]:
        if p[:2] == OLD and p[-2:] in (HAMBURG, [8.537, 53.559]):
            continue
        if p[:2] == OLD:
            p = SEA + p[2:]
        if p[-2:] == OLD:
            p = p[:-2] + SEA
        if p == [7.9, 55.4] + SEA:
            p = [7.9, 55.4, 8.05, 54.25] + SEA      # ヘルゴラントの東を通る
        net.append(p)
    for n, w in WAYS.items():
        pts = [w[0]]
        deep = w[:w.index(None)] if None in w else w
        for k in range(len(deep) - 1):
            pts += pull(a, astar(a, deep[k], deep[k + 1]))[1:-1] + [deep[k + 1]]
        pts += w[len(deep) + 1:]
        net.append([round(v, 4) if 0 < i < len(pts) - 1 else v for i, q in enumerate(pts) for v in q])
        print(n, len(pts), "点")
    j["net"] = net
    with open(OUT, "w", encoding="utf-8") as f:
        json.dump(j, f, ensure_ascii=False, separators=(",", ":"))


if __name__ == "__main__":
    main()
