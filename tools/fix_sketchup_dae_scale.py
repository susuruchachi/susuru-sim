"""(アプリでは車両設定の「SketchUp の .skp で大きさを直す」で同じことができる。これはクラウドなどで zip ごと直す用)
SketchUp 2016 などが書き出した .dae で、均等に縮小した部品 (錨チェーンなど) が大きすぎる問題を直す。

SketchUp は均等な縮小を、変換行列の w (16 番目の値) に「割る数」としてしまう。
古い SketchUp の COLLADA 書き出しはこの w を捨てるので、.dae では部品が元の大きさのまま、
位置も縮小前の値になる (例: Kaiserin Auguste Victoria の錨チェーンが約 4 倍で船首から 20 m はみ出す)。
.dae にはもう正しい縮尺が残っていないので、元の .skp から w を読み (OpenSKP を使う)、
同じ行列を持つ .dae の <matrix> に縮尺を掛け直す。

使い方:  pip install openskp
         python tools/fix_sketchup_dae_scale.py 元の.skp 書き出した.zip(または .dae) 直した.zip
"""
import io
import re
import sys
import zipfile

import openskp
import openskp._core as core


def skp_scaled_matrices(skp_path):
    """w が 1 でない置き方の (3x3 + 移動 の 12 個の値, 縮尺) の一覧"""
    found = {}
    orig = core._fold_scale

    def spy(mat):
        if mat and len(mat) >= 13 and mat[12] != 1.0:
            found[tuple(mat[:12])] = mat[12]
        return orig(mat)

    core._fold_scale = spy
    try:
        f = openskp.SkpFile.open(skp_path)
        f.parse()
        f.build_scene()
    finally:
        core._fold_scale = orig
    return found


def _close(a, b):
    # .dae は 7 桁ほどで書かれるので、少しの差は同じとみなす
    return all(abs(x - y) <= 1e-4 + 1e-6 * abs(y) for x, y in zip(a, b))


def fix_dae_text(text, scaled):
    # 移動 x を 1 インチ単位に丸めた値で引けるようにする (OpenSKP の並び: m[0..8] = 3x3 (行ごと), m[9..11] = 移動)
    table = {}
    for m, s in scaled.items():
        table.setdefault(round(m[9]), []).append((m, s))
    count = 0

    def repl(mo):
        nonlocal count
        f = [float(x) for x in mo.group(1).split()]
        if len(f) != 16:
            return mo.group(0)
        rot = [f[0], f[1], f[2], f[4], f[5], f[6], f[8], f[9], f[10]]
        tr = [f[3], f[7], f[11]]
        vals = rot + tr
        s = None
        for k in (round(tr[0]) - 1, round(tr[0]), round(tr[0]) + 1):
            for m, sc in table.get(k, []):
                if _close(vals, m):
                    s = sc
                    break
            if s is not None:
                break
        if s is None:
            return mo.group(0)
        count += 1
        g = [v * s for v in f[:12]] + f[12:]
        return "<matrix>" + " ".join("%.9g" % v for v in g) + "</matrix>"

    out = re.sub(r"<matrix>([^<]*)</matrix>", repl, text)
    return out, count


def main():
    skp, src, dst = sys.argv[1:4]
    scaled = skp_scaled_matrices(skp)
    print("縮小された置き方 (.skp):", len(scaled), sorted({round(s, 4) for s in scaled.values()}))
    total = 0
    if src.lower().endswith(".dae"):
        text, total = fix_dae_text(open(src, encoding="utf-8").read(), scaled)
        open(dst, "w", encoding="utf-8").write(text)
    else:
        with zipfile.ZipFile(src) as zi, zipfile.ZipFile(dst, "w", zipfile.ZIP_DEFLATED) as zo:
            for info in zi.infolist():
                data = zi.read(info.filename)
                if info.filename.lower().endswith(".dae"):
                    text, n = fix_dae_text(data.decode("utf-8"), scaled)
                    total += n
                    data = text.encode("utf-8")
                zo.writestr(info, data)
    print("直した <matrix>:", total)


if __name__ == "__main__":
    main()
