"""NASA の ISS のモデル (3D Resources, ISS_stationary.glb。著作権なし) を、アプリ用に組み直す。
    python3 tools/make_iss.py ISS_stationary.glb /tmp/iss_mid.glb && node tools/make_iss.mjs /tmp/iss_mid.glb assets/iss/iss.glb
元の座標: +Z = 進む向き、+Y = 天頂。アプリの座標 (-Z = 前、+Y = 上、+X = 右舷) へ回し、
太陽を追って回る所 (左右の外側のトラスと、太陽電池の翼 4 組) を別の節に分ける。材料ごとに 1 つの網にまとめる。
"""
import io, json, struct, sys
import numpy as np
from PIL import Image

SIDE = 1024
b = open(sys.argv[1], "rb").read()
n = struct.unpack("<I", b[12:16])[0]
j = json.loads(b[20:20 + n])
raw = b[28 + n:]
KIND = {5121: np.uint8, 5123: np.uint16, 5125: np.uint32, 5126: np.float32}


def acc(i):
    a = j["accessors"][i]
    v = j["bufferViews"][a["bufferView"]]
    c = {"SCALAR": 1, "VEC2": 2, "VEC3": 3}[a["type"]]
    return np.frombuffer(raw, KIND[a["componentType"]], a["count"] * c, v.get("byteOffset", 0) + a.get("byteOffset", 0)).reshape(-1, c)


def mat(x):
    if "matrix" in x:
        return np.array(x["matrix"]).reshape(4, 4).T
    X, Y, Z, W = x.get("rotation", [0, 0, 0, 1])
    r = np.array([[1 - 2 * (Y * Y + Z * Z), 2 * (X * Y - Z * W), 2 * (X * Z + Y * W)], [2 * (X * Y + Z * W), 1 - 2 * (X * X + Z * Z), 2 * (Y * Z - X * W)],
                  [2 * (X * Z - Y * W), 2 * (Y * Z + X * W), 1 - 2 * (X * X + Y * Y)]])
    m = np.eye(4)
    m[:3, :3] = r * np.array(x.get("scale", [1, 1, 1]))
    m[:3, 3] = x.get("translation", [0, 0, 0])
    return m


# 画像: 同じものをまとめて縮める
images, same, tex = [], {}, []
for i, t in enumerate(j["textures"]):
    v = j["bufferViews"][j["images"][t["source"]]["bufferView"]]
    d = raw[v.get("byteOffset", 0):v.get("byteOffset", 0) + v["byteLength"]]
    if d not in same:
        im = Image.open(io.BytesIO(d)).convert("RGB")
        if max(im.size) > SIDE:
            im = im.resize([max(1, s * SIDE // max(im.size)) for s in im.size], Image.LANCZOS)
        o = io.BytesIO()
        im.save(o, "JPEG", quality=80)
        same[d] = len(images)
        images.append(o.getvalue())
    tex.append(same[d])
mats, same, mid = [], {}, []
for m in j["materials"]:
    m = json.loads(json.dumps(m))
    m.pop("emissiveFactor", None)
    for t in [m.get("normalTexture"), m["pbrMetallicRoughness"].get("baseColorTexture")]:
        if t:
            t["index"] = tex[t["index"]]
    k = json.dumps({a: c for a, c in m.items() if a != "name"}, sort_keys=True)
    if k not in same:
        same[k] = len(mats)
        mats.append(m)
    mid.append(same[k])

mats.append({"name": "gray", "pbrMetallicRoughness": {"baseColorFactor": [0.6, 0.6, 0.6, 1], "metallicFactor": 0.2, "roughnessFactor": 0.6}})
WINGS = {"23 S4 Truss_0": "WingS4", "32 S6 Truss_0": "WingS6", "20 P4 Truss_0": "WingP4", "08 P6 Truss_0": "WingP6"}
SARJ = {"23 S4 Truss": "SarjS", "24 S5 Truss": "SarjS", "32 S6 Truss": "SarjS", "20 P4 Truss": "SarjP", "21 P5 Truss": "SarjP", "08 P6 Truss": "SarjP"}
TURN = np.diag([-1.0, 1.0, -1.0])
groups = {}


def walk(i, up):
    x = j["nodes"][i]
    m = up @ mat(x)
    if "mesh" in x:
        name = x["name"]
        g = WINGS.get(name[:-1]) or SARJ.get(name) or "Core"
        r = TURN @ m[:3, :3]
        nr = np.linalg.inv(r).T
        for p in j["meshes"][x["mesh"]]["primitives"]:
            a = p["attributes"]
            v = acc(a["POSITION"]) @ r.T + TURN @ m[:3, 3]
            q = acc(a["NORMAL"]) @ nr.T
            q /= np.maximum(np.linalg.norm(q, axis=1, keepdims=True), 1e-9)
            f = acc(p["indices"]).reshape(-1, 3).astype(np.uint32)
            if np.linalg.det(r) < 0:
                f = f[:, ::-1]
            groups.setdefault(g, {}).setdefault(mid[p["material"]] if "material" in p else len(mats) - 1, []).append((v, q, acc(a["TEXCOORD_0"]), f))
    for c in x.get("children", []):
        walk(c, m)


for i in j["scenes"][0]["nodes"]:
    walk(i, np.eye(4))

out = {"asset": {"version": "2.0", "generator": "make_iss.py", "copyright": "NASA"}, "scene": 0, "scenes": [{"nodes": [0]}], "nodes": [], "meshes": [], "materials": mats,
       "textures": [{"source": i} for i in range(len(images))], "images": [], "accessors": [], "bufferViews": [], "buffers": []}
data = bytearray()


def view(d):
    while len(data) % 4:
        data.append(0)
    out["bufferViews"].append({"buffer": 0, "byteOffset": len(data), "byteLength": len(d)})
    data.extend(d)
    return len(out["bufferViews"]) - 1


def put(a, kind, ct, box=False):
    o = {"bufferView": view(a.tobytes()), "componentType": ct, "count": len(a), "type": kind}
    if box:
        o["min"], o["max"] = a.min(0).tolist(), a.max(0).tolist()
    out["accessors"].append(o)
    return len(out["accessors"]) - 1


for d in images:
    out["images"].append({"mimeType": "image/jpeg", "bufferView": view(d)})
# 外側のトラスの回る軸 (左右の向き) はここを通る
AXIS = TURN @ np.array([0.0, 5.0, 4.8])
at = {"Core": np.zeros(3), "SarjS": AXIS, "SarjP": AXIS}
extra = {}
for g in groups:
    if g.startswith("Wing"):
        v = np.concatenate([p[0] for l in groups[g].values() for p in l])
        at[g] = (v.min(0) + v.max(0)) / 2
        # 翼は薄くて長い板: いちばん長い向き = 柱、いちばん薄い向き = 面の向き
        w, e = np.linalg.eigh(np.cov((v - at[g]).T))
        mast, face = e[:, 2], e[:, 0]
        mast, face = mast * np.sign(mast[1]), face * np.sign(face[2])
        extra[g] = {"mast": mast.round(5).tolist(), "face": face.round(5).tolist()}
        print(g, at[g].round(2), "柱", mast.round(3), "面", face.round(3))
order = ["Core", "SarjS", "SarjP", "WingS4", "WingS6", "WingP4", "WingP6"]
out["nodes"].append({"name": "ISS", "children": [1, 2, 3]})
for g in order:
    prims = []
    for m, l in groups[g].items():
        k, f = 0, []
        for p in l:
            f.append(p[3] + k)
            k += len(p[0])
        v = np.concatenate([p[0] for p in l]) - at[g]
        prims.append({"material": m, "attributes": {"POSITION": put(v.astype(np.float32), "VEC3", 5126, True), "NORMAL": put(np.concatenate([p[1] for p in l]).astype(np.float32), "VEC3", 5126),
                      "TEXCOORD_0": put(np.concatenate([p[2] for p in l]).astype(np.float32), "VEC2", 5126)}, "indices": put(np.concatenate(f).reshape(-1), "SCALAR", 5125)})
    out["meshes"].append({"name": g, "primitives": prims})
    up = AXIS if g.startswith("Wing") else np.zeros(3)
    out["nodes"].append({"name": g, "mesh": len(out["meshes"]) - 1, "translation": (at[g] - up).tolist()})
out["nodes"][2]["children"] = [4, 5]
out["nodes"][3]["children"] = [6, 7]
while len(data) % 4:
    data.append(0)
out["buffers"] = [{"byteLength": len(data)}]
h = json.dumps(out).encode()
h += b" " * (-len(h) % 4)
open(sys.argv[2], "wb").write(struct.pack("<4sIIII", b"glTF", 2, 28 + len(h) + len(data), len(h), 0x4E4F534A) + h + struct.pack("<II", len(data), 0x004E4942) + bytes(data))
print("材料", len(mats), "画像", len(images), "網", sum(len(m["primitives"]) for m in out["meshes"]))
