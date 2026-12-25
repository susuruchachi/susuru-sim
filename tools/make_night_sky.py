#!/usr/bin/env python3
"""夜空のデータ (assets/sky/) を作る。

  pip install numpy pillow openexr
  python3 tools/make_night_sky.py <作業フォルダ>

作るもの
  stars.json       肉眼で見える約 9100 個の星 (Yale Bright Star Catalogue 5th ed.、パブリックドメイン)。
                   1 個 8 バイト: 向き (J2000 赤道座標の x, y, z を int16)、等級 ((m+2)*25)、色 ((B-V+0.5)*85)
  milkyway.png     天の川の明るさ (NASA/Goddard SVS "Deep Star Maps 2020"、元データ ESA/Gaia/DPAC)。
                   J2000 赤道座標の正距円筒図 (左端が赤経 0h、右へ赤経が増える、上が天の北極)。明るさの平方根
  city_light.png   街明かり (NASA Earth Observatory、Suomi NPP VIIRS 2012)。0.1 度格子、左上が西経 180 度・北緯 90 度
"""
import base64
import gzip
import json
import math
import struct
import sys
import urllib.request
from pathlib import Path

import numpy as np
from PIL import Image

OUT = Path(__file__).resolve().parent.parent / "assets" / "sky"
SRC = {
    "bsc5.gz": "https://cdsarc.cds.unistra.fr/ftp/cats/V/50/catalog.gz",
    "mw.exr": "https://svs.gsfc.nasa.gov/vis/a000000/a004800/a004851/milkyway_2020_4k.exr",
    "cl.png": "https://gibs.earthdata.nasa.gov/wms/epsg4326/best/wms.cgi?SERVICE=WMS&REQUEST=GetMap&VERSION=1.1.1"
              "&LAYERS=VIIRS_CityLights_2012&STYLES=&FORMAT=image/png&SRS=EPSG:4326&BBOX=-180,-90,180,90&WIDTH=3600&HEIGHT=1800",
}


def stars(path: Path) -> None:
    rows = []
    for ln in gzip.open(path, "rt", encoding="latin-1"):
        if not ln[75:83].strip() or not ln[102:107].strip():
            continue  # 新星など、位置の無い項目
        ra = math.radians(15 * (int(ln[75:77]) + int(ln[77:79]) / 60 + float(ln[79:83]) / 3600))
        de = math.radians(int(ln[84:86]) + int(ln[86:88]) / 60 + int(ln[88:90]) / 3600) * (-1 if ln[83] == "-" else 1)
        bv = ln[109:114].strip()
        rows.append((float(ln[102:107]), ra, de, float(bv) if bv else 0.5))
    rows.sort()
    out = bytearray()
    for m, ra, de, bv in rows:
        d = (math.cos(de) * math.cos(ra), math.cos(de) * math.sin(ra), math.sin(de))
        out += struct.pack("<hhhBB", *(round(c * 32767) for c in d),
                           min(255, max(0, round((m + 2) * 25))), min(255, max(0, round((bv + 0.5) * 85))))
    (OUT / "stars.json").write_text(json.dumps({"stars": base64.b64encode(out).decode()}))
    print("stars", len(rows))


def milky_way(path: Path) -> None:
    import OpenEXR
    a = OpenEXR.File(str(path)).channels()["RGB"].pixels.astype(np.float32) @ np.float32([0.3, 0.55, 0.15])
    a = np.minimum(a, 0.4).reshape(512, 4, 1024, 4).mean((1, 3))
    # 元の図は中央が赤経 0h で左へ赤経が増える
    a = np.roll(a[:, ::-1], -512, 1)
    # 1 個ずつの星のつぶつぶをならす
    for _ in range(2):
        a = (np.roll(a, 1, 1) + 2 * a + np.roll(a, -1, 1)) / 4
        p = np.pad(a, ((1, 1), (0, 0)), "edge")
        a = (p[:-2] + 2 * p[1:-1] + p[2:]) / 4
    a = np.clip((a - np.percentile(a, 10)) / (np.percentile(a, 99.9) - np.percentile(a, 10)), 0, 1)
    Image.fromarray((np.sqrt(a) * 255).round().astype(np.uint8)).save(OUT / "milkyway.png")


def city_light(path: Path) -> None:
    a = np.asarray(Image.open(path).convert("RGB")).astype(np.float32)
    # 地面・氷は青い。黄色〜白の所だけが明かり
    t = np.clip((a[..., 0] / np.maximum(a[..., 2], 1) - 0.6) / 0.5, 0, 1)
    v = a[..., 0] * t
    v[v < 24] = 0
    Image.fromarray((np.round(v / 8) * 8).clip(0, 255).astype(np.uint8)).save(OUT / "city_light.png")


if __name__ == "__main__":
    work = Path(sys.argv[1])
    OUT.mkdir(parents=True, exist_ok=True)
    for name, url in SRC.items():
        if not (work / name).exists():
            urllib.request.urlretrieve(url, work / name)
    stars(work / "bsc5.gz")
    milky_way(work / "mw.exr")
    city_light(work / "cl.png")
