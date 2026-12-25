#!/usr/bin/env python3
"""世界の空港と滑走路 (OurAirports、パブリックドメイン) を assets/airports.json にまとめる。
  curl -LO https://davidmegginson.github.io/ourairports-data/airports.csv   (runways.csv も)
  python3 tools/make_airports.py <csv のあるフォルダ> assets/airports.json
両端の緯度経度がある、長さ 400 m 以上の滑走路だけ。
rw: 滑走路 1 本 = int32 × 8 (緯度1 経度1 緯度2 経度2 [1e-6 度]、高さ1 高さ2 [0.2 m] を 16 bit ずつ、
    幅 [dm] + 舗装 << 16 + 灯火 << 17、空港の番号、着陸の始まりのずれ 1・2 [m] を 16 bit ずつ) を zlib → base64。
ap: 空港 1 つ = 1 行「ICAO\tIATA\t名前\t大きさ(0〜2)\t滑走路名1,滑走路名2/…」。緯度の順に並べる"""
import base64, csv, json, re, struct, sys, zlib

FT = 0.3048
src, out = sys.argv[1], sys.argv[2]
rd = lambda n: csv.DictReader(open(f"{src}/{n}.csv", encoding="utf8"))
SIZE = {"large_airport": 2, "medium_airport": 1, "small_airport": 0}
JP = re.compile(r"[\u3040-\u30ff\u4e00-\u9fff]+(?:空港|飛行場|基地)$")
airports = {}
for a in rd("airports"):
    if a["type"] in SIZE:
        name = a["name"]
        if a["iso_country"] == "JP":
            for k in a["keywords"].split(","):
                if JP.match(k.strip()):
                    name = k.strip()
                    break
        airports[a["ident"]] = {"a": a, "name": name, "rw": []}


def num(s, d=0.0):
    try:
        return float(s)
    except ValueError:
        return d


for r in rd("runways"):
    ap = airports.get(r["airport_ident"])
    if ap is None or r["closed"] == "1" or num(r["length_ft"]) * FT < 400:
        continue
    try:
        ll = [float(r[k]) for k in ("le_latitude_deg", "le_longitude_deg", "he_latitude_deg", "he_longitude_deg")]
    except ValueError:
        continue
    if max(abs(ll[0]), abs(ll[2])) > 84 or r["surface"].upper().startswith("WAT"):
        continue
    el = num(ap["a"]["elevation_ft"])
    e1 = num(r["le_elevation_ft"], None) if r["le_elevation_ft"] else None
    e2 = num(r["he_elevation_ft"], None) if r["he_elevation_ft"] else None
    e1 = e1 if e1 is not None else (e2 if e2 is not None else el)
    e2 = e2 if e2 is not None else e1
    # 片方だけ書きまちがい (長さの 3% を超える坂、または空港の高さと 100 m 以上ちがう) は空港の高さにする
    if abs(e1 - e2) > 0.03 * num(r["length_ft"]) or abs(e1 - el) > 330 or abs(e2 - el) > 330:
        e1 = e2 = el
    s = r["surface"].upper()
    paved = int(bool(re.search(r"ASP|CON|PEM|BIT|TAR|PAV|MAC|^A$|^C$|^H", s)))
    w = max(num(r["width_ft"]) * FT, 18.0 if paved else 25.0)
    ap["rw"].append((ll, e1 * FT, e2 * FT, min(w, 100.0), paved, int(r["lighted"] == "1"),
        num(r["le_displaced_threshold_ft"]) * FT, num(r["he_displaced_threshold_ft"]) * FT,
        r["le_ident"][:4], r["he_ident"][:4]))

rows, lines = bytearray(), []
order = sorted((a for a in airports.values() if a["rw"]), key=lambda a: a["rw"][0][0][0])
n = 0
for i, ap in enumerate(order):
    a = ap["a"]
    ap["rw"].sort(key=lambda r: -abs(r[0][0] - r[0][2]) - abs(r[0][1] - r[0][3]))
    for ll, e1, e2, w, pv, lit, d1, d2, _, _ in ap["rw"]:
        rows += struct.pack("<4i2h2i2h", *[round(v * 1e6) for v in ll], round(e1 * 5), round(e2 * 5),
            round(w * 10) | pv << 16 | lit << 17, i, round(min(d1, 2000)), round(min(d2, 2000)))
        n += 1
    clean = lambda t: re.sub(r"[\t\n]", " ", t)
    lines.append("\t".join([a["icao_code"] or a["ident"], a["iata_code"], clean(ap["name"]), str(SIZE[a["type"]]),
        "/".join(f"{r[8]},{r[9]}" for r in ap["rw"])]))
z = lambda b: base64.b64encode(zlib.compress(bytes(b), 9)).decode()
t = "\n".join(lines).encode()
json.dump({"n": n, "rw_size": len(rows), "rw": z(rows), "ap_size": len(t), "ap": z(t)}, open(out, "w"))
print(n, "runways", len(order), "airports")
