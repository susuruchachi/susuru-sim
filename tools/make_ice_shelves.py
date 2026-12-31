#!/usr/bin/env python3
"""南極の棚氷の範囲 (sim/terrain/ice_shelves.json) を作る。

船の当たり (Terrain) と同じ OpenStreetMap の海岸線 (OpenFreeMap の段 6 のタイル) で、海でない所のうち、
Natural Earth の棚氷 (古く、縁が 10〜30 km ずれる) の中か、そのそば 40 km で岩盤が海面より下・氷の表面が低い所を棚氷とする。

使い方: make_ice_shelves.py <作業フォルダ> <出力.json>
作業フォルダに of/x_y.pbf (OpenFreeMap 段 6)、h6/x_y.png・h4/x_y.png (Terrarium 段 6・4)、
sh.json (Natural Earth ne_10m_antarctic_ice_shelves_polys.geojson) を置いておく (y = 45〜63、段 4 は 11〜15)。
"""
import gzip, json, math, os, sys
import numpy as np
from PIL import Image, ImageDraw

Image.MAX_IMAGE_PIXELS = None
W, Y0, H = 64 * 256, 45 * 256, 19 * 256      # 1 画素 = 南緯 78 度で約 0.5 km
NAMES = {'Ross': 'ロス棚氷', 'Ronne': 'ロンネ棚氷', 'Filchner': 'フィルヒナー棚氷', 'Larsen': 'ラーセン棚氷', 'Amery': 'アメリー棚氷',
         'Riiser-Larsen': 'リーセル・ラルセン棚氷', 'Getz': 'ゲッツ棚氷', 'Shackleton': 'シャクルトン棚氷', 'Abbott': 'アボット棚氷',
         'Sulzberger': 'サルツバーガー棚氷', 'West': '西棚氷'}


def varint(b, i):
    r = s = 0
    while True:
        c = b[i]; i += 1
        r |= (c & 127) << s; s += 7
        if c < 128:
            return r, i


def fields(b):
    i = 0
    while i < len(b):
        k, i = varint(b, i)
        if k & 7 == 0:
            v, i = varint(b, i)
        elif k & 7 == 2:
            n, i = varint(b, i); v = b[i:i + n]; i += n
        else:
            n = 4 if k & 7 == 5 else 8; v = b[i:i + n]; i += n
        yield k >> 3, v


def packed(b):
    i, o = 0, []
    while i < len(b):
        v, i = varint(b, i); o.append(v)
    return o


def ocean(path):
    """タイルの海 (class = ocean) を 256x256 の 0/1 に"""
    im = Image.new('L', (256, 256))
    b = open(path, 'rb').read() if os.path.exists(path) else b''
    if b[:2] == b'\x1f\x8b':
        b = gzip.decompress(b)
    d = ImageDraw.Draw(im)
    for n, layer in fields(b):
        if n != 3:
            continue
        L = list(fields(layer))
        if dict((k, v) for k, v in L if k == 1)[1] != b'water':
            continue
        keys = [v for k, v in L if k == 3]
        vals = [next((x for t, x in fields(v) if t == 1), None) for k, v in L if k == 4]
        ext = next((v for k, v in L if k == 5), 4096)
        for k, f in L:
            if k != 2:
                continue
            F = dict(fields(f))
            tg = packed(F.get(2, b''))
            if not any(keys[tg[i]] == b'class' and vals[tg[i + 1]] == b'ocean' for i in range(0, len(tg), 2)):
                continue
            g = packed(F[4]); x = y = i = 0; ring = []
            while i < len(g):
                c, m = g[i] & 7, g[i] >> 3; i += 1
                if c == 7:
                    a = sum(p[0] * q[1] - q[0] * p[1] for p, q in zip(ring, ring[1:] + ring[:1]))
                    if len(ring) > 2:
                        d.polygon([(px * 256 / ext - .5, py * 256 / ext - .5) for px, py in ring], fill=1 if a > 0 else 0)
                    ring = []
                    continue
                for _ in range(m):
                    x += (g[i] >> 1) ^ -(g[i] & 1); y += (g[i + 1] >> 1) ^ -(g[i + 1] & 1); i += 2
                    if c == 1:
                        ring = []
                    ring.append((x, y))
    return np.array(im, bool)


def height(path, size):
    if not os.path.exists(path) or os.path.getsize(path) == 0:
        return np.zeros((size, size), np.float32)
    a = np.asarray(Image.open(path).convert('RGB'), np.float32)
    h = a[..., 0] * 256 + a[..., 1] + a[..., 2] / 256 - 32768
    return np.kron(h, np.ones((size // 256, size // 256), np.float32)) if size > 256 else h


def merc(lon, lat):
    return (lon + 180) / 360 * W, (1 - math.asinh(math.tan(math.radians(lat))) / math.pi) / 2 * W - Y0


def lonlat(x, y):
    return x / W * 360 - 180, math.degrees(math.atan(math.sinh(math.pi * (1 - 2 * (y + Y0) / W))))


def simplify(p, e):
    keep = {0, len(p) - 1}; st = [(0, len(p) - 1)]
    while st:
        a, b = st.pop()
        if b - a < 2:
            continue
        q = np.array(p[a + 1:b], float) - p[a]; v = np.array(p[b], float) - p[a]; L = v @ v
        t = np.clip(q @ v / L, 0, 1) if L else np.zeros(len(q))
        d = np.hypot(*(q - t[:, None] * v).T); i = int(d.argmax())
        if d[i] > e:
            keep.add(a + 1 + i); st += [(a, a + 1 + i), (a + 1 + i, b)]
    return [p[i] for i in sorted(keep)]


def crosses(p):
    """輪の辺どうしが交わるか、同じ点を 2 度通るか"""
    a = np.array(p, float); b = np.roll(a, -1, 0); n = len(a)
    if len(set(p)) < n:
        return True
    side = lambda o, d, q: d[0] * (q[:, 1] - o[1]) - d[1] * (q[:, 0] - o[0])
    for i in range(n - 2):
        s = slice(i + 2, n if i else n - 1)
        if s.start >= s.stop:
            continue
        c, e = a[s], b[s]; d = b[i] - a[i]; v = e - c
        t1 = side(a[i], d, c) * side(a[i], d, e)
        w = lambda q: v[:, 0] * (q[1] - c[:, 1]) - v[:, 1] * (q[0] - c[:, 0])
        if ((t1 <= 0) & (w(a[i]) * w(b[i]) <= 0) & (np.abs(d[0] * v[:, 1] - d[1] * v[:, 0]) > 0)).any():
            return True
    return False


def loops(m):
    """0/1 の絵の縁を、画素の角をたどった輪にする (中を右に見て回る)"""
    a = np.pad(m, 1).astype(np.int8)
    nxt = {}
    for dy, dx, sx, sy, ex, ey in [(-1, 0, 0, 0, 1, 0), (0, 1, 1, 0, 1, 1), (1, 0, 1, 1, 0, 1), (0, -1, 0, 1, 0, 0)]:
        ys, xs = np.nonzero((a == 1) & (np.roll(a, (-dy, -dx), (0, 1)) == 0))
        for x, y in zip((xs - 1).tolist(), (ys - 1).tolist()):
            nxt.setdefault((x + sx, y + sy), []).append((x + ex, y + ey))
    while nxt:
        s = next(iter(nxt)); p = [s]; c = s; d = None
        while True:
            o = nxt[c]
            k = 0
            if len(o) > 1 and d:     # 角だけで接する所: 右へ曲がって、輪を分ける
                k = max(range(len(o)), key=lambda i: d[0] * (o[i][1] - c[1]) - d[1] * (o[i][0] - c[0]))
            n = o.pop(k)
            if not o:
                del nxt[c]
            d = (n[0] - c[0], n[1] - c[1]); c = n
            if c == s:
                break
            p.append(c)
        yield p


def main(src, dst):
    land = np.zeros((H, W), bool); bed = np.zeros((H, W), np.float32); top = np.zeros((H, W), np.float32)
    for x in range(64):
        for y in range(45, 64):
            s = np.s_[(y - 45) * 256:(y - 44) * 256, x * 256:(x + 1) * 256]
            land[s] = ~ocean(f'{src}/of/{x}_{y}.pbf')
            bed[s] = height(f'{src}/h6/{x}_{y}.png', 256)
    for x in range(16):
        for y in range(11, 16):
            h = height(f'{src}/h4/{x}_{y}.png', 1024)
            a = y * 1024 - Y0
            top[max(a, 0):a + 1024, x * 1024:(x + 1) * 1024] = h[max(-a, 0):]
    im = Image.new('L', (W, H)); d = ImageDraw.Draw(im); tags = []
    for f in json.load(open(f'{src}/sh.json'))['features']:
        g = f['geometry']; nm = NAMES.get((f['properties'].get('name') or '').replace(' Ice Shelf', ''))
        for p in g['coordinates'] if g['type'] == 'MultiPolygon' else [g['coordinates']]:
            q = [merc(*c) for c in p[0]]
            d.polygon(q, fill=1)
            for h in p[1:]:
                d.polygon([merc(*c) for c in h], fill=0)
            if nm:
                t = Image.new('L', (W // 16, H // 16)); ImageDraw.Draw(t).polygon([(a / 16, b / 16) for a, b in q], fill=1)
                tags.append((nm, np.array(t, bool)))
    ne = np.array(im, bool)
    near = ne[::8, ::8].copy()        # 1/8 の絵 (1 画素 約 4 km) を 10 回広げる
    for _ in range(10):
        n = near.copy()
        n[1:] |= near[:-1]; n[:-1] |= near[1:]
        near = n | np.roll(near, 1, 1) | np.roll(near, -1, 1)
    near = np.kron(near, np.ones((8, 8), bool))
    shelf = land & (ne | (near & (bed < -30) & (top < 150)))
    while True:                       # 角だけで接する画素は埋めて、縁の輪が同じ点を 2 度通らないようにする
        a, b, c, e = shelf[:-1, :-1], shelf[:-1, 1:], shelf[1:, :-1], shelf[1:, 1:]
        k = (a & e & ~b & ~c) | (b & c & ~a & ~e)
        if not k.any():
            break
        a |= k; b |= k
        c |= k; e |= k
    out = []; n = 0
    for p in loops(shelf):
        area = sum(a[0] * b[1] - b[0] * a[1] for a, b in zip(p, p[1:] + p[:1])) / 2
        if area < 60:                 # 負 = 中の穴 (島)。小さすぎる物も描かない
            continue
        far = max(range(len(p)), key=lambda i: abs(p[i][0] - p[0][0]) + abs(p[i][1] - p[0][1]))
        for e in (1.0, 0.7, 0.5, 0.0):    # 減らしすぎて線が交わったら、減らし方を弱める
            q = simplify(p[:far + 1], e)[:-1] + simplify(p[far:] + p[:1], e)[:-1]
            if not crosses(q):
                break
        if len(q) < 3:
            continue
        t = Image.new('L', (W // 16, H // 16)); ImageDraw.Draw(t).polygon([(a / 16, b / 16) for a, b in q], fill=1)
        t = np.array(t, bool)
        best = max(((int((t & m).sum()), nm) for nm, m in tags), default=(0, ''))
        pts = []
        for x, y in q:
            lo, la = lonlat(x, y); pts += [round(lo, 3), round(la, 3)]
        n += len(q)
        out.append({'name': best[1] if best[0] > 3 else '棚氷', 'pts': pts})
    json.dump({'source': '© OpenStreetMap contributors (ODbL) via OpenFreeMap; names and extent from Natural Earth', 'shelves': out},
              open(dst, 'w'), ensure_ascii=False, separators=(',', ':'))
    print(len(out), '個', n, '点', sorted({e['name'] for e in out}))


main(*sys.argv[1:3])
