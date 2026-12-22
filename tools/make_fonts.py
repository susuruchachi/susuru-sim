#!/usr/bin/env python3
"""画面の文字のフォントを作る (Google Fonts の Noto から、要る字だけを抜き出して woff2 にする)。

  pip install fonttools brotli skia-pathops
  python3 tools/make_fonts.py

作るもの
  assets/fonts/NotoSansJP-sim.woff2    いつも使う字: かな、JIS 第1・第2水準と Windows の拡張の漢字、記号、ソースに出てくる字
  assets/fonts/NotoSans-latin.woff2    上に無い欧文 (アクセント付き、ベトナム語、ギリシャ・キリル文字の追加など)
  fontpacks/*.woff2                    ほかの言語。アプリには入れず、その字が出てきたときだけ取りに行く (sim/ui/glyphs.gd)
  fontpacks/OFL.txt                    ライセンス
足りない字があると tests/font_test.gd が失敗する。そのときはこれを実行し直す。
"""
import os
import shutil
import tempfile
import urllib.request
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

from fontTools import subset
from fontTools.ttLib import TTFont
from fontTools.varLib.instancer import OverlapMode, instantiateVariableFont

ROOT = Path(__file__).resolve().parent.parent
FONTS = ROOT / "assets" / "fonts"
PACKS = ROOT / "fontpacks"
BASE_URL = "https://raw.githubusercontent.com/google/fonts/main/ofl/"
WEIGHT = 500

SMALL = ["Arabic", "Hebrew", "Thai", "Devanagari", "Bengali", "Tamil", "Telugu", "Malayalam", "Kannada", "Gujarati",
         "Gurmukhi", "Oriya", "Sinhala", "Khmer", "Myanmar", "Georgian", "Armenian", "Lao", "Ethiopic"]


def source(name: str) -> str:
    axes = "%5Bwght%5D" if name in ("JP", "SC", "KR", "Emoji") else "%5Bwdth,wght%5D"
    if name == "Emoji":
        return "notoemoji/NotoEmoji" + axes + ".ttf"
    if name == "Latin":
        return "notosans/NotoSans" + axes + ".ttf"
    return "notosans%s/NotoSans%s%s.ttf" % (name.lower(), name, axes)


def cmap(path) -> set:
    return set(TTFont(path, lazy=True).getBestCmap())


def charset(codec: str, rows) -> set:
    """2 バイトの文字集合の字を全部"""
    out = set()
    for a in rows:
        for b in range(0xA1, 0xFF):
            try:
                out.update(map(ord, bytes([a, b]).decode(codec)))
            except UnicodeDecodeError:
                pass
    return out


# Windows の日本語の字 (髙 﨑 ① ㍍ など、JIS に無い拡張も入る)
WINDOWS_31J = {ord(c) for a in [*range(0x81, 0xA0), *range(0xE0, 0xFD)] for b in range(0x40, 0xFD)
               for c in bytes([a, b]).decode("cp932", "ignore") if ord(c) >= 0x80 and not 0xE000 <= ord(c) < 0xF900}


def make(src: str, chars: set, out: str) -> str:
    opts = subset.Options()
    opts.layout_features = ["*"]
    font = TTFont(src)
    axes = {a.axisTag: WEIGHT if a.axisTag == "wght" else 100 for a in font["fvar"].axes}
    sub = subset.Subsetter(opts)
    sub.populate(unicodes=chars)
    sub.subset(font)
    # 輪郭の重なりは 1 つにまとめる (MSDF で描くと重なりに白い切れ目が出る)
    font = instantiateVariableFont(font, axes, overlap=OverlapMode.REMOVE_AND_IGNORE_ERRORS)
    font.flavor = "woff2"
    font.save(out)
    return "%-40s %6d 字 %5d KB" % (os.path.relpath(out, ROOT), len(font.getBestCmap()), os.path.getsize(out) // 1024)


def main() -> None:
    tmp = Path(tempfile.mkdtemp())
    names = ["JP", "SC", "KR", "Latin", "Emoji"] + SMALL
    for n in names:
        print("取得", n, flush=True)
        urllib.request.urlretrieve(BASE_URL + source(n), tmp / (n + ".ttf"))
    ttf = {n: str(tmp / (n + ".ttf")) for n in names}

    jp, latin, sc = cmap(ttf["JP"]), cmap(ttf["Latin"]), cmap(ttf["SC"])
    used = set()
    for p in [*ROOT.glob("sim/**/*.gd"), *ROOT.glob("assets/**/*.json"), ROOT / "main.tscn"]:
        used.update(map(ord, p.read_text("utf-8")))
    used = {c for c in used if c >= 0x20}
    # 漢字以外 (かな、記号、欧文) は JP にあるものを全部。縦書き用や組文字は要らない
    jis = charset("euc_jp", range(0xA1, 0xF5)) | WINDOWS_31J
    plain = {c for c in jp if c < 0x2C00 or 0x3000 <= c < 0x3100 or 0xFF00 <= c < 0xFFF0}
    # 結合用のアクセントは JP に入れない: JP は位置を合わせる情報を持たず、ź などのアクセントが隣の字にずれる。
    # 欧文のほうは「字 + アクセント」の組でも出せるよう、JP と重なる字も入れる
    base = {c for c in (jis | plain | used) & jp if not 0x300 <= c < 0x370}
    extra = {c for c in latin if c < 0x590 or 0x1E00 <= c < 0x2C00}
    lost = {c for c in used if c not in base and c not in extra}
    if lost:
        print("注意: どのフォントにも無い字がソースにあります:", "".join(map(chr, sorted(lost))))

    han = lambda s: {c for c in s if 0x3400 <= c < 0xA000 or 0xF900 <= c < 0xFB00 or c >= 0x20000}
    gb = (han(charset("gb2312", range(0xB0, 0xF8))) & sc) - base
    han_jp = han(jp) - base - gb
    han_more = {c for c in sc if 0x4E00 <= c < 0xA000} - base - gb - han_jp
    PACKS.mkdir(exist_ok=True)
    jobs = [
        (ttf["JP"], base, FONTS / "NotoSansJP-sim.woff2"),
        (ttf["Latin"], extra, FONTS / "NotoSans-latin.woff2"),
        (ttf["SC"], gb, PACKS / "han_sc.woff2"),
        (ttf["JP"], han_jp, PACKS / "han_jp.woff2"),
        (ttf["SC"], han_more, PACKS / "han_more.woff2"),
        (ttf["KR"], {c for c in cmap(ttf["KR"]) if 0xAC00 <= c < 0xD7A4 or 0x1100 <= c < 0x1200 or 0x3130 <= c < 0x3190},
         PACKS / "hangul.woff2"),
        (ttf["Emoji"], cmap(ttf["Emoji"]), PACKS / "emoji.woff2"),
    ] + [(ttf[n], cmap(ttf[n]), PACKS / (n.lower() + ".woff2")) for n in SMALL]
    with ProcessPoolExecutor() as ex:
        for line in ex.map(make, *zip(*[(a, b, str(c)) for a, b, c in jobs])):
            print(line, flush=True)
    shutil.copy(FONTS / "OFL.txt", PACKS / "OFL.txt")
    shutil.rmtree(tmp)


if __name__ == "__main__":
    main()
