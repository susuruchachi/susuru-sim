#!/usr/bin/env python3
"""3D の星図の星 (assets/sky/near_stars.json) を作る。

  python3 tools/make_near_stars.py [取ってきた CSV を置く所]

もと: ヒッパルコス星表 (ESA 1997、ESA Gaia Archive の TAP から)。6 等より明るい星と 50 光年より近い星のうち、
距離 (年周視差) の誤差が 2 割より小さいもの。
stars: 1 個 14 バイト: 太陽からの位置 [光年] (J2000 赤道座標の x, y, z を float32)、絶対等級 ((M+10)*8)、色 ((B-V+0.5)*85)
names: [何番目の星, 名前]
"""
import base64
import csv
import io
import json
import math
import struct
import sys
import urllib.parse
import urllib.request
from pathlib import Path

OUT = Path(__file__).resolve().parent.parent / "assets" / "sky" / "near_stars.json"
QUERY = "select hip,ra,de,plx,e_plx,vmag,b_v from public.hipparcos where (vmag<6.0 and plx>0.8) or plx>65"
NAMES = {
    32349: "シリウス", 30438: "カノープス", 71683: "アルファ・ケンタウリ", 70890: "プロキシマ・ケンタウリ", 69673: "アークトゥルス",
    91262: "ベガ", 24608: "カペラ", 24436: "リゲル", 37279: "プロキオン", 27989: "ベテルギウス", 7588: "アケルナル", 68702: "ハダル",
    97649: "アルタイル", 21421: "アルデバラン", 65474: "スピカ", 80763: "アンタレス", 37826: "ポルックス", 113368: "フォーマルハウト",
    102098: "デネブ", 62434: "ミモザ", 60718: "アクルックス", 49669: "レグルス", 36850: "カストル", 11767: "北極星", 87937: "バーナード星",
    54035: "ラランド 21185", 92403: "ロス 154", 16537: "エリダヌス座イプシロン星", 57548: "ロス 128", 8102: "くじら座タウ星",
    104214: "はくちょう座 61 番星", 108870: "インディアン座イプシロン星", 113020: "グリーゼ 876", 114046: "ラカーユ 9352",
    15510: "エリダヌス座 82 番星", 677: "アルフェラッツ", 14576: "アルゴル", 17702: "アルキオーネ (プレアデス)", 25336: "ベラトリックス",
    26311: "アルニラム", 27366: "サイフ", 57632: "デネボラ", 54061: "ドゥーベ", 62956: "アリオト", 65378: "ミザール", 67301: "アルカイド",
    72607: "コカブ", 76267: "アルフェッカ", 95947: "アルビレオ", 86032: "ラスアルハゲ", 87833: "エルタニン", 9884: "ハマル",
    3419: "デネブ・カイトス", 746: "カフ", 107315: "エニフ", 113963: "マルカブ", 100751: "ピーコック", 109268: "アルナイル",
    33579: "アダーラ", 85927: "シャウラ", 88601: "へびつかい座 70 番星", 7513: "アンドロメダ座ウプシロン星",
}


def rows(cache):
    f = cache / "hip.csv" if cache else None
    if f and f.exists():
        text = f.read_text()
    else:
        q = urllib.parse.urlencode({"REQUEST": "doQuery", "LANG": "ADQL", "FORMAT": "csv", "QUERY": QUERY})
        text = urllib.request.urlopen("https://gea.esac.esa.int/tap-server/tap/sync?" + q, timeout=180).read().decode()
        if f:
            f.write_text(text)
    return csv.DictReader(io.StringIO(text))


def main():
    stars = []
    for r in rows(Path(sys.argv[1]) if len(sys.argv) > 1 else None):
        plx, hip = float(r["plx"]), int(r["hip"])
        if plx <= 0 or not r["vmag"] or (float(r["e_plx"]) / plx > 0.2 and hip not in NAMES):
            continue
        pc = 1000.0 / plx
        ra, de, ly = math.radians(float(r["ra"])), math.radians(float(r["de"])), pc * 3.261564
        mag = float(r["vmag"]) - 5.0 * math.log10(pc / 10.0)
        p = (ly * math.cos(de) * math.cos(ra), ly * math.cos(de) * math.sin(ra), ly * math.sin(de))
        stars.append((mag, hip, p, float(r["b_v"] or 0.6)))
    stars.sort()
    out = bytearray()
    names = []
    for i, (mag, hip, p, bv) in enumerate(stars):
        out += struct.pack("<fffBB", *p, min(255, max(0, round((mag + 10) * 8))), min(255, max(0, round((bv + 0.5) * 85))))
        if hip in NAMES:
            names.append([i, NAMES[hip]])
            print(NAMES[hip], "%.1f 光年 %.1f 等" % (math.dist(p, (0, 0, 0)), mag))
    OUT.write_text(json.dumps({"stars": base64.b64encode(out).decode(), "names": names}, ensure_ascii=False))
    print(len(stars), "個", len(names), "/", len(NAMES), OUT.stat().st_size, "bytes")


main()
