#!/usr/bin/env python3
"""太陽系の天体の画像・地形・軌道のデータを作る (assets/solar)。

  python3 tools/make_solar.py [maps] [heights] [orbits]        要: numpy, pillow, rasterio

画像 (正距円筒図、中央が経度 0):
  NASA Solar System Treks (trek.nasa.gov)、USGS Astrogeology (planetarymaps.usgs.gov)、NASA/JPL/SSI/LPI (Mimas: PIA18437)
  太陽・金星の雲・木星・土星・土星の環・天王星・海王星: Solar System Scope (CC BY 4.0)
拡張子 .map は JPEG、.hgt は PNG (Godot に取り込ませず、使うときに別スレッドで読む)
地形: USGS の数値地形。r = 上の桁、g = 下の桁 の PNG (m = (r * 256 + g) * step + base、step と base は bodies.json)
軌道: JPL Horizons の、2026-12-27 0 時 (TDB) の接触軌道要素 (J2000 の赤道座標)
"""
import concurrent.futures as cf, io, json, math, os, subprocess, sys, urllib.parse
import numpy as np
from PIL import Image

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "assets", "solar")
TREK = "https://trek.nasa.gov/tiles/%s/1.0.0/default/default028mm/%d/%d/%d.%s"
USGS = "https://planetarymaps.usgs.gov/mosaic/%s.tif"
SSS = "https://www.solarsystemscope.com/textures/download/2k_%s"

TREK_MAPS = {
    "moon": ("Moon/EQ/LRO_WAC_Mosaic_Global_303ppd_v02", "jpg", (1.0, 0.97, 0.92)),
    "mars": ("Mars/EQ/Mars_Viking_MDIM21_ClrMosaic_global_232m", "jpg", None),
    "mercury": ("Mercury/EQ/Mercury_MESSENGER_ClrMosaic_global_665m_v3", "png", None),
    "venus": ("Venus/EQ/Venus_Magellan_C3-MDIR_Colorized_Global_Mosaic_4641m", "png", None),
    "io": ("Io/EQ/Io_GalileoSSI_Voyager_Global_Mosaic_ClrMerge_1km", "png", None),
    "europa": ("Europa/EQ/20150218_europa_global_map_20000x10000", "png", None),
    "ganymede": ("Ganymede/EQ/Ganymede_Voyager_GalileoSSI_Global_ClrMosaic_1435m", "png", None),
    "enceladus": ("Enceladus/EQ/Enceladus_Cassini_mosaic_global_110m", "png", (0.97, 0.99, 1.0)),
    "titan": ("Titan/EQ/Titan_ISS_P19658_Mosaic_Global_4km", "png", (1.0, 0.75, 0.45)),
    "ceres": ("Ceres/EQ/Ceres_Dawn_FC_DLR_global_59ppd_Feb2016", "jpg", (1.0, 0.98, 0.95)),
    "vesta": ("Vesta/EQ/Vesta_Dawn_FC_HAMO_Mosaic_Global_74ppd", "jpg", (1.0, 0.96, 0.9)),
    "ryugu": ("Ryugu/EQ/ryugu_global_v_band", "jpg", (1.0, 1.0, 1.0)),
}
USGS_MAPS = {
    "callisto": ("Callisto_Voyager_GalileoSSI_global_mosaic_1km", (1.0, 0.93, 0.84)),
    "tethys": ("Tethys_Cassini_mosaic_global_293m", (1.0, 0.99, 0.96)),
    "dione": ("Dione_Cassini_Voyager_mosaic_global_154m", (1.0, 0.99, 0.97)),
    "rhea": ("Rhea_Cassini_Voyager_mosaic_global_417m", (1.0, 0.98, 0.94)),
    "iapetus": ("Iapetus_Cassini_Voyager_mosaic_global_783m", (1.0, 0.94, 0.85)),
    "triton": ("Triton_Voyager2_ClrMosaic_GlobalFill_600m", None),
    "pluto": ("Pluto_NewHorizons_Global_Mosaic_300m_Jul2017_8bit", (1.0, 0.9, 0.78)),
    "charon": ("Charon_NewHorizons_Global_Mosaic_300m_Jul2017_8bit", (1.0, 0.97, 0.94)),
    "phobos": ("Phobos_Viking_Mosaic_40ppd_DLRcontrol", (1.0, 0.95, 0.88)),
}
HEIGHTS = {  # 名前: (USGS のファイル, 幅)
    "moon": ("Lunar_LRO_LOLA_Global_LDEM_118m_Mar2014", 1440),
    "mars": ("Mars_MGS_MOLA_DEM_mosaic_global_463m", 1440),
    "mercury": ("Mercury_Messenger_USGS_DEM_Global_665m_v2", 1024),
    "venus": ("Venus_Magellan_Topography_Global_4641m_v02", 1024),
    "ceres": ("Ceres_Dawn_FC_HAMO_DTM_DLR_Global_60ppd_Oct2016", 1024),
    "vesta": ("Vesta_Dawn_HAMO_DTM_DLR_Global_48ppd", 1024),
    "pluto": ("Pluto_NewHorizons_Global_DEM_300m_Jul2017_16bit", 1024),
    "charon": ("Charon_NewHorizons_Global_DEM_300m_Jul2017_16bit", 512),
    "phobos": ("Phobos_ME_HRSC_DEM_Global_2ppd", 512),
}
# 名前: (Horizons の番号, 中心)
ORBITS = {
    "moon": ("301", "500@399"), "phobos": ("401", "500@499"), "deimos": ("402", "500@499"),
    "io": ("501", "500@599"), "europa": ("502", "500@599"), "ganymede": ("503", "500@599"), "callisto": ("504", "500@599"), "amalthea": ("505", "500@599"),
    "mimas": ("601", "500@699"), "enceladus": ("602", "500@699"), "tethys": ("603", "500@699"), "dione": ("604", "500@699"), "rhea": ("605", "500@699"),
    "titan": ("606", "500@699"), "hyperion": ("607", "500@699"), "iapetus": ("608", "500@699"), "phoebe": ("609", "500@699"),
    "ariel": ("701", "500@799"), "umbriel": ("702", "500@799"), "titania": ("703", "500@799"), "oberon": ("704", "500@799"), "miranda": ("705", "500@799"),
    "triton": ("801", "500@899"), "proteus": ("808", "500@899"), "charon": ("901", "500@999"),
    "ceres": ("1;", "500@10"), "pallas": ("2;", "500@10"), "juno": ("3;", "500@10"), "vesta": ("4;", "500@10"), "hygiea": ("10;", "500@10"),
    "eros": ("433;", "500@10"), "itokawa": ("25143;", "500@10"), "ryugu": ("162173;", "500@10"), "bennu": ("101955;", "500@10"),
    "eris": ("136199;", "500@10"), "haumea": ("136108;", "500@10"), "makemake": ("136472;", "500@10"),
    "halley": ("90000030;", "500@10"), "67p": ("90000702;", "500@10"),
}


def get(url):
    for _ in range(3):
        r = subprocess.run(["curl", "-sSfL", "-m", "90", url], capture_output=True)
        if r.returncode == 0:
            return r.stdout
    print("  取れない:", url, r.stderr.decode()[:120])
    return None


def rows(name, w, bands=1):
    """幅 w に間引いて読む (1 行ずつの範囲読み出しなので、数 GB のファイルでも速い)"""
    import rasterio
    from rasterio.windows import Window
    url = "/vsicurl/" + USGS % name
    h = w // 2
    env = dict(GDAL_DISABLE_READDIR_ON_OPEN="EMPTY_DIR", CPL_VSIL_CURL_CHUNK_SIZE="65536")
    with rasterio.Env(**env), rasterio.open(url) as d:
        H, W, nd, sc = d.height, d.width, d.nodata, (d.scales[0], d.offsets[0])
    per = 2
    def part(ks):
        out = []
        with rasterio.Env(**env), rasterio.open(url) as d:
            for k in ks:
                a = []
                for s in range(per):
                    y = min(int((k + (s + 0.5) / per) * H / h), H - 1)
                    a.append(d.read(window=Window(0, y, W, 1)).astype(np.float64)[:, 0, :])
                a = np.stack(a)                       # 行, 色, 横
                a = np.where(a == nd, np.nan, a) if nd is not None and nd != 0 else a
                edge = (np.arange(w + 1) * W / w).astype(int)
                out.append((k, np.stack([np.nanmean(a[:, :, edge[i]:max(edge[i + 1], edge[i] + 1)], axis=(0, 2)) for i in range(w)], axis=1)))
        return out
    res = np.zeros((d.count, h, w))
    n = 24
    with cf.ThreadPoolExecutor(n) as ex:
        for l in ex.map(part, [range(i, h, n) for i in range(n)]):
            for k, v in l:
                res[:, k] = v
    return res, sc


def fill(a):
    """欠けた所を、同じ緯度の平均で埋める"""
    a = a.copy()
    all_ = np.nanmean(a)
    for y in range(a.shape[0]):
        m = np.isnan(a[y])
        if m.any():
            a[y][m] = np.nanmean(a[y]) if not m.all() else (a[y - 1].mean() if y else all_)
    return a


def heal(k, a):
    """写真の無い所 (探査機が見ていない極など) を、南北を裏返した同じ天体の模様で埋める。色の強すぎるものは、目で見た色に寄せる"""
    from PIL import ImageFilter
    bad = a.max(axis=2) < (14 if k not in ("callisto", "moon", "vesta", "ceres", "ryugu") else 3)
    if k in ("mercury", "ganymede", "callisto"):
        h = a.shape[0]
        bad[: int(h * 0.035)] = True
        bad[int(h * 0.965):] = True
    if k in ("pluto", "charon"):
        bad[int(a.shape[0] * (0.69 if k == "charon" else 0.66)):] = True
    if k == "triton":
        bad[: int(a.shape[0] * 0.47)] = True
    big = Image.fromarray((bad * 255).astype(np.uint8)).filter(ImageFilter.MinFilter(5)).filter(ImageFilter.MaxFilter(15)).filter(ImageFilter.GaussianBlur(9))
    m = np.asarray(big).astype(float)[:, :, None] / 255
    if m.max() > 0.3:
        good = a[~bad].mean(axis=0)
        f = a[::-1, ::-1].copy()
        f[bad[::-1, ::-1]] = good
        lo = np.stack([np.asarray(Image.fromarray(f[:, :, i].astype(np.uint8)).filter(ImageFilter.GaussianBlur(40))).astype(float) for i in range(3)], axis=2)
        f = np.clip(good + (f - lo) * 0.9, 0, 255)
        a = a * (1 - m) + f * m
    sat, tint = {"mercury": (0.25, (1.05, 1.0, 0.95)), "mimas": (0.3, (1, 1, 1)), "mars": (1.0, (1.18, 1.06, 0.78)), "neptune": (0.6, (1.1, 1.12, 1.0)),
                 "ganymede": (0.7, (1.02, 0.98, 0.95)), "io": (0.9, (1.08, 1.04, 0.9)), "triton": (0.45, (1.05, 0.98, 0.97)), "venus": (1.0, (0.95, 1.0, 1.0))}.get(k, (1.0, (1, 1, 1)))
    g = a.mean(axis=2, keepdims=True)
    return (g + (a - g) * sat) * np.array(tint)


def save_map(k, a, tint=None, w=2048):
    if a.ndim == 2:
        a = np.stack([a] * 3, axis=2)
    a = heal(k, a)
    if tint:
        a = a * np.array(tint)
    im = Image.fromarray(np.clip(a, 0, 255).astype(np.uint8))
    if im.width != w:
        im = im.resize((w, w // 2), Image.LANCZOS)
    im.save(os.path.join(OUT, k + ".map"), "JPEG", quality=84)
    print(k, im.size, os.path.getsize(os.path.join(OUT, k + ".map")) // 1024, "KB")


def maps(only):
    def trek(k):
        layer, ext, tint = TREK_MAPS[k]
        z = 0 if k == "ryugu" else 2
        im = Image.new("RGB", (512 << z, 256 << z))
        for y in range(1 << z):
            for x in range(2 << z):
                b = get(TREK % (layer, z, y, x, ext))
                if b:
                    im.paste(Image.open(io.BytesIO(b)).convert("RGB"), (x * 256, y * 256))
        save_map(k, np.asarray(im).astype(float), tint, 1024 if k == "ryugu" else 2048)

    def usgs(k):
        a, _ = rows(USGS_MAPS[k][0], 2048 if k not in ("phobos",) else 1024)
        a = np.moveaxis(a, 0, 2)
        g = a.max(axis=2)
        g = np.where(g < 1, np.nan, g)
        if a.shape[2] == 1:
            save_map(k, fill(g), USGS_MAPS[k][1], a.shape[1])
        else:
            save_map(k, np.stack([fill(np.where(np.isnan(g), np.nan, a[:, :, i])) for i in range(3)], axis=2), None, a.shape[1])

    def sss(k):
        b = get(SSS % (k + ".jpg"))
        save_map(k.replace("venus_atmosphere", "venus_clouds"), np.asarray(Image.open(io.BytesIO(b)).convert("RGB")).astype(float))
    jobs = [(trek, k) for k in TREK_MAPS] + [(usgs, k) for k in USGS_MAPS] + [(sss, k) for k in ("sun", "venus_atmosphere", "jupiter", "saturn", "uranus", "neptune")]
    with cf.ThreadPoolExecutor(6) as ex:
        list(ex.map(lambda j: j[0](j[1]) if not only or j[1] in only else None, jobs))
    if not only or "ring" in only:
        Image.open(io.BytesIO(get(SSS % "saturn_ring_alpha.png"))).convert("RGBA").resize((2048, 4)).save(os.path.join(OUT, "saturn_ring.png"), "PNG")
    if not only or "mimas" in only:
        b = get("https://assets.science.nasa.gov/content/dam/science/psd/photojournal/pia/pia18/pia18437/PIA18437.jpg")
        save_map("mimas", np.asarray(Image.open(io.BytesIO(b)).convert("RGB").resize((2048, 1024), Image.LANCZOS)).astype(float))


def heights(only):
    p = os.path.join(OUT, "heights.json")
    meta = json.load(open(p)) if os.path.exists(p) else {}
    for k, (f, w) in HEIGHTS.items():
        if only and k not in only:
            continue
        a, (sc, off) = rows(f, w)
        a = fill(np.where(np.abs(a[0]) > 1e6, np.nan, a[0])) * sc
        if k == "phobos":
            print("phobos", a.min(), a.max(), a.mean())
        if k != "mars":
            a -= np.average(a, weights=np.repeat(np.cos((np.arange(w // 2) + 0.5) / (w // 2) * math.pi - math.pi / 2)[:, None], w, 1)) if k not in ("moon", "mercury", "venus") else 0
        lo, hi = float(a.min()), float(a.max())
        step = max((hi - lo) / 65000, 0.01)
        q = np.round((a - lo) / step).astype(int)
        Image.fromarray(np.stack([q >> 8, q & 255, q * 0], axis=2).astype(np.uint8)).save(os.path.join(OUT, k + ".hgt"), "PNG", optimize=True)
        meta[k] = [round(step, 6), round(lo, 2)]
        print(k, "%.0f..%.0f m" % (lo, hi), os.path.getsize(os.path.join(OUT, k + ".hgt")) // 1024, "KB")
    json.dump(meta, open(p, "w"))


def orbits():
    out = {}

    def one(k):
        c, at = ORBITS[k]
        q = dict(format="text", COMMAND="'%s'" % c, OBJ_DATA="'NO'", MAKE_EPHEM="'YES'", EPHEM_TYPE="'ELEMENTS'", CENTER="'%s'" % at, START_TIME="'2026-12-27'",
                 STOP_TIME="'2026-12-28'", STEP_SIZE="'2d'", OUT_UNITS="'KM-S'", REF_PLANE="'FRAME'", CSV_FORMAT="'YES'")
        t = get("https://ssd.jpl.nasa.gov/api/horizons.api?" + urllib.parse.urlencode(q)).decode()
        if "$$SOE" not in t:
            print(k, "失敗", t[:300])
            return
        v = [x.strip() for x in t.split("$$SOE")[1].split("$$EOE")[0].split(",")]
        # e, a [m], 傾き, 昇交点, 近点引数, 平均近点角 [度], 平均運動 [度/s]
        out[k] = [float(v[2]), float(v[11]) * 1000, float(v[4]), float(v[5]), float(v[6]), float(v[9]), float(v[8])]
    with cf.ThreadPoolExecutor(3) as ex:
        list(ex.map(one, ORBITS))
    json.dump({"epoch": 2461401.5, "orbits": {k: out[k] for k in ORBITS if k in out}}, open(os.path.join(OUT, "orbits.json"), "w"), indent=0)
    print(len(out), "/", len(ORBITS))


if __name__ == "__main__":
    os.makedirs(OUT, exist_ok=True)
    a = sys.argv[1:] or ["maps", "heights", "orbits"]
    only = [x for x in a if x not in ("maps", "heights", "orbits")]
    if "orbits" in a:
        orbits()
    if "heights" in a:
        heights(only)
    if "maps" in a:
        maps(only)
