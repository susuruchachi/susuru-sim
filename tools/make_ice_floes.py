#!/usr/bin/env python3
"""流氷の氷盤の並び (くり返し模様) を作る: assets/ice/floes.png と assets/ice/floes.json

1024 m 四方の模様に大小の氷盤をボロノイ図で敷き詰める。縁はなめらかなゆがみでくずす。
- png (1 画素 = 1 m): R = 氷盤の縁までの距離 (0.125 m 刻み)、G + (B の下 2 bit)*256 = 氷盤の番号、
  B の残り = その氷盤の種が隣の区画にあるときのずれ (x の +1 が 3、z の +1 が 1、ずれなしが 4)
- json: 氷盤ごとの種の位置、縁を GAP だけ内側へ寄せた形、乱数の順位 (近い氷盤どうしは似た値 = 密な所と開いた所ができる)、
  すき間の幅ごとの氷の面積の割合
使い方: pip install numpy scipy pillow && python3 tools/make_ice_floes.py
"""
import json, os
import numpy as np
from PIL import Image
from scipy.ndimage import gaussian_filter
from scipy.spatial import cKDTree

P = 1024
GAPS = [0.5, 1.0, 1.5, 2.0, 3.0, 4.0]
GAP = 1.0
rng = np.random.default_rng(7)


def noise(sigma, amp):
    n = gaussian_filter(rng.standard_normal((P, P)), sigma, mode="wrap")
    return n / n.std() * amp


def sample(f, q):
    q = np.mod(q, P)
    i = np.floor(q).astype(int)
    t = q - i
    i %= P
    j = (i + 1) % P
    x, y = i[..., 0], i[..., 1]
    X, Y = j[..., 0], j[..., 1]
    u, v = t[..., 0], t[..., 1]
    return (f[y, x] * (1 - u) + f[y, X] * u) * (1 - v) + (f[Y, x] * (1 - u) + f[Y, X] * u) * v


def simplify(q, tol):
    """閉じた形の点を、ずれが tol [m] までに収まる範囲で減らす (Douglas-Peucker)。残りの長い辺は 9 m ごとに分ける"""
    def dp(a):
        if len(a) < 3:
            return a[:-1]
        d = a[-1] - a[0]
        e = np.abs(d[0] * (a[:, 1] - a[0, 1]) - d[1] * (a[:, 0] - a[0, 0])) / max(np.hypot(*d), 1e-6)
        k = int(e.argmax())
        return a[:1] if e[k] < tol else np.concatenate([dp(a[:k + 1]), dp(a[k:])])
    q = np.roll(q, -int(np.hypot(q[:, 0], q[:, 1]).argmax()), 0)
    h = len(q) // 2
    c = np.concatenate([q, q[:1]])
    p = np.concatenate([dp(c[:h + 1]), dp(c[h:])])
    out = []
    for a, b in zip(p, np.roll(p, -1, 0)):
        n = max(int(np.hypot(*(b - a)) / 9.0), 1)
        out += [a + (b - a) * k / n for k in range(n)]
    return np.array(out)


def main():
    # 種: 場所ごとに間隔を変える (大きな氷盤と、砕けて小さくなった所)
    size = np.exp(noise(45, 0.55)) * 27
    seeds = []
    for q in rng.random((60000, 2)) * P:
        r = size[int(q[1]), int(q[0])]
        if seeds:
            d = np.abs(np.array(seeds) - q)
            d = np.minimum(d, P - d)
            if (np.hypot(d[:, 0], d[:, 1]) < r).any():
                continue
        seeds.append(q)
        if len(seeds) >= 1000:
            break
    seeds = np.array(seeds)
    n = len(seeds)
    # 縁のゆがみ
    wx = noise(9, 1.6) + noise(2.5, 0.35)
    wy = noise(9, 1.6) + noise(2.5, 0.35)
    warp = lambda q: q + np.stack([sample(wx, q), sample(wy, q)], -1)

    tiled = np.concatenate([seeds + [i * P, j * P] for i in (-1, 0, 1) for j in (-1, 0, 1)])
    ids = np.tile(np.arange(n), 9)
    tree = cKDTree(tiled)

    def edge(q):
        """ゆがめた座標での、氷盤の番号 (並べた 9 枚の中の) と縁までの距離"""
        w = warp(q)
        d, k = tree.query(w, k=12, workers=-1)
        a = tiled[k[..., 0]]
        b = tiled[k[..., 1:]]
        ab = b - a[..., None, :]
        l = np.linalg.norm(ab, axis=-1)
        dist = ((d[..., 1:] ** 2 - d[..., :1] ** 2) / (2 * l)).min(-1)
        return k[..., 0], dist

    yy, xx = np.mgrid[0:P, 0:P]
    k, dist = edge(np.stack([xx + 0.5, yy + 0.5], -1).astype(float))
    cid = ids[k]
    img = np.zeros((P, P, 3), np.uint8)
    img[..., 0] = np.clip(np.rint(dist * 8), 0, 255)
    img[..., 1] = cid & 255
    # 種のある区画が、この画素の区画からどれだけずれているか (9 枚の並び i, j)
    img[..., 2] = (cid >> 8) + 4 * (k // n)
    os.makedirs("assets/ice", exist_ok=True)
    Image.fromarray(img).save("assets/ice/floes.png", optimize=True)

    # 形: 中心から放射状に、縁までの距離が GAP になる所を探す
    base = 4 * n     # 9 枚の真ん中
    polys = []
    centers = []
    for i in range(n):
        c = seeds[i].copy()
        for _ in range(8):   # ゆがめる前の中心
            c = seeds[i] - (warp(c) - c)
        m = 180
        th = np.arange(m) / m * 2 * np.pi
        dr = np.stack([np.cos(th), np.sin(th)], -1)
        rr = np.arange(0.5, 140, 0.5)
        kk, dd = edge(c + dr[:, None, :] * rr[None, :, None])
        ok = (kk == base + i) & (dd >= GAP)
        last = np.where(ok.all(1), len(rr), np.argmin(ok, 1))
        r = np.maximum(last * 0.5, 0.5)
        polys.append(np.round(simplify(dr * r[:, None], 0.7), 1).ravel().tolist())
        centers.append(np.round(c, 2).tolist())
    # 順位: なめらかなむら + でたらめ
    v = sample(noise(60, 1.0), seeds) + rng.standard_normal(n) * 0.8
    rank = np.empty(n)
    rank[np.argsort(v)] = (np.arange(n) + 0.5) / n
    area = [float((dist > g).mean()) for g in GAPS]
    json.dump({"period": P, "gap": GAP, "gaps": GAPS, "area": np.round(area, 4).tolist(), "center": centers,
        "rank": np.round(rank, 4).tolist(), "poly": polys}, open("assets/ice/floes.json", "w"), separators=(",", ":"))
    print(n, area, np.bincount(cid.ravel()).min(), np.bincount(cid.ravel()).max(), sum(len(p) for p in polys) / 2 / n)


if __name__ == "__main__":
    main()
