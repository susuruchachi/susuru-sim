#!/usr/bin/env python3
"""海氷の密接度 (海面のうち氷が覆う割合) の月ごとの平年値を assets/ice/sea_ice.json にする。

元のデータ: NOAA OISST v2 High Resolution の海氷 1991-2020 年平年値 (NOAA PSL)
  https://downloads.psl.noaa.gov/Datasets/noaa.oisst.v2.highres/icec.mon.ltm.1991-2020.nc
  https://downloads.psl.noaa.gov/Datasets/noaa.oisst.v2.highres/lsmask.oisst.nc (海と陸)
使い方: pip install h5py scipy numpy && python3 tools/make_sea_ice.py icec.mon.ltm.1991-2020.nc lsmask.oisst.nc

0.25° の格子を 0.5° にまとめ、氷のある緯度だけを 0〜20 (5% 刻み) の 1 バイトで並べて deflate で縮める。
陸の格子は一番近い海の値で埋める (フィヨルドや湾の奥でも氷が分かるように)。
"""
import base64, json, os, sys, zlib
import h5py
import numpy as np
from scipy.io import netcdf_file

NORTH = (40.0, 90.0)
SOUTH = (-80.0, -48.0)
VALID = "valid_yr_count"


def load(path):
    f = h5py.File(path)
    a = f["icec"][:]
    n = f[VALID][:].astype(float) if VALID in f else np.full(a.shape, 30.0)
    # 氷のない年は値なしで平均に入っていないので、氷のあった年の割合を掛ける
    n = np.where((n < 0) | (n > 30), 0, n)
    return np.where(a < 0, 0.0, a) * n / 30.0


def load_land(path):
    f = netcdf_file(path, mmap=False)
    m = np.squeeze(f.variables["lsmask"][:]) == 0
    return m[::-1] if f.variables["lat"][0] > 0 else m


def fill(a, land, rounds=12):
    a = a.copy()
    known = ~land
    for _ in range(rounds):
        s = np.zeros_like(a)
        c = np.zeros(land.shape)
        for dy, dx in ((0, 1), (0, -1), (1, 0), (-1, 0)):
            k = np.roll(known, (dy, dx), (0, 1))
            if dy:
                k[0 if dy > 0 else -1] = False
            s += np.roll(a, (dy, dx), (1, 2)) * k
            c += k
        new = ~known & (c > 0)
        a[:, new] = (s / np.maximum(c, 1))[:, new]
        known |= new
    return a


def main():
    a = fill(load(sys.argv[1]), load_land(sys.argv[2]))
    a = a.reshape(12, 360, 2, 720, 2).mean(axis=(2, 4))
    rows = lambda r: slice(int((r[0] + 90) * 2), int((r[1] + 90) * 2))
    out = {"source": "NOAA OISST v2 High Resolution, sea ice monthly long term mean 1991-2020 (NOAA PSL)", "step": 0.5}
    for name, r in (("north", NORTH), ("south", SOUTH)):
        b = np.clip(np.rint(a[:, rows(r)] * 20), 0, 20).astype(np.uint8)
        # Godot の PackedByteArray.decompress(DEFLATE) は zlib の形
        out[name] = {"lat0": r[0], "rows": b.shape[1], "z": base64.b64encode(zlib.compress(b.tobytes(), 9)).decode()}
    os.makedirs("assets/ice", exist_ok=True)
    with open("assets/ice/sea_ice.json", "w") as f:
        json.dump(out, f)


if __name__ == "__main__":
    main()
