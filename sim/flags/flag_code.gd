class_name FlagCode
extends RefCounted
## 国際信号旗の一覧と意味 (国際信号書 INTERCO)。旗の絵は tools/make_signal_flags.py が作る。
## 旗 1 枚は 1 文字で表す: A〜Z、0〜9 (数字旗)、= 回答旗、! @ # 第 1〜3 代表旗。
## 信号は "UW1" のような文字の並びで、空白で区切ると別の組 (別のワイヤーか、間をあけて揚げる)。

const ORDER := "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789=!@#"
const SUBS := "!@#"
const MAX_GROUPS := 4
const MAX_LEN := 10
const NAMES := {"=": "回答旗", "!": "第1代表旗", "@": "第2代表旗", "#": "第3代表旗"}

## 意味から選ぶ一覧: [分類, [[信号, 意味], …]]
const MEANINGS := [
	["出入港", [
		["P", "まもなく出港する。全員帰船せよ (出港旗)"],
		["H", "水先人が乗っている"],
		["G", "水先人がほしい"],
		["Z", "引き船 (タグボート) がほしい"],
		["Q", "本船は健康。検疫の許可を求める (入国時)"],
		["B", "危険物を積み降ろし中・運送中"],
		["QX", "錨を下ろす許可を求める"],
		["QU", "ここは錨を下ろせない"],
		["RJ", "機関をいつでも使えるようにしておけ"]]],
	["あいさつ", [
		["UW", "ご安航を祈る"],
		["UW1", "ご協力に感謝します。ご安航を祈る"],
		["UW2", "ようこそ"],
		["UW3", "おかえりなさい"],
		["C", "はい (肯定)"],
		["N", "いいえ (否定)"],
		["K", "貴船と通信したい"],
		["UT", "どこへ行くのか"],
		["ZL", "信号は受けたが、意味が分からない"],
		["=", "信号が分かった (回答旗)"]]],
	["動き", [
		["E", "右へ針路を変えている"],
		["I", "左へ針路を変えている"],
		["S", "機関を後進にかけている"],
		["M", "本船は止まっている (行き足なし)"],
		["D", "近寄るな。動きにくい"],
		["RU", "近寄るな。操縦が思うようにできない"],
		["RU1", "運動性能の試験中"],
		["SM", "速力試験中"],
		["OQ", "磁気コンパスなどを調整中"],
		["RY", "そばを通るときは速度を落とせ"],
		["X", "いまの動作をやめて、こちらの信号に注意せよ"],
		["L", "すぐに止まれ"]]],
	["作業・訓練", [
		["A", "潜水夫を下ろしている。ゆっくり離れて通れ"],
		["T", "近寄るな。2隻で網を引いている"],
		["UY", "訓練中。近寄るな"],
		["NE2", "潜水艦が訓練中。十分に注意して進め"],
		["IR", "水中の調査作業中。近寄るな"],
		["KJ", "水中の物を引いている"],
		["SQ3", "止まれ。これから乗り込む"],
		["PP", "十分に離れよ"]]],
	["遭難・助け", [
		["NC", "遭難した。すぐに助けがほしい"],
		["V", "助けがほしい"],
		["W", "医療の助けがほしい"],
		["AN", "医者がほしい"],
		["O", "人が海に落ちた"],
		["F", "動けない。通信してほしい"],
		["Y", "錨を引きずっている (走錨)"],
		["J", "火災中で危険物がある。離れよ"],
		["IT", "火災を起こしている"],
		["JW", "浸水している"],
		["JG", "座礁して危険な状態だ"],
		["DX", "沈みかけている"],
		["AE", "船を捨てなければならない"],
		["U", "貴船は危険に向かっている"],
		["CJ", "助けは要るか"],
		["CP", "助けに向かっている"]]],
]

static var _mean := {}
static var _tex: ImageTexture


## 信号の意味。知らない並びは ""
static func meaning(code: String) -> String:
	if _mean.is_empty():
		for g in MEANINGS:
			for m in g[1]:
				_mean[m[0]] = m[1]
		_mean["R"] = "1枚だけのときの意味は決まっていない"
	return _mean.get(code, "")


## 使える文字だけにする (小文字・全角は直す)
static func clean(text: String) -> String:
	var out := PackedStringArray()
	for w in text.to_upper().replace("　", " ").split(" ", false):
		var s := ""
		for ch in w:
			var c := ch.unicode_at(0)
			if c >= 0xFF01 and c <= 0xFF5E:   # 全角の英数字
				ch = String.chr(c - 0xFEE0).to_upper()
			if ORDER.contains(ch) and not SUBS.contains(ch) and s.length() < MAX_LEN:
				s += ch
		if s != "" and out.size() < MAX_GROUPS:
			out.append(s)
	return " ".join(out)


## 1 組の文字を、実際に揚げる旗の並びに直す。旗は 1 組ずつしか積んでいないので、同じ文字の 2 枚目は代表旗にする:
## 第 n 代表旗は「すぐ前にある種類 (文字旗か数字旗) の、上から n 枚目」と同じという意味
static func hoist(group: String) -> String:
	var out := ""
	var seen := {"a": "", "0": ""}
	for ch in group:
		var kind := "0" if ch.is_valid_int() else ("a" if ch >= "A" and ch <= "Z" else "")
		var use := ch
		if kind != "":
			var at: int = seen[kind].find(ch)
			var last := group.substr(0, seen["a"].length() + seen["0"].length()).right(1)
			var same: bool = last != "" and last.is_valid_int() == (kind == "0")
			if at >= 0 and at < 3 and same and not out.contains(SUBS[at]):
				use = SUBS[at]
			seen[kind] += ch
		out += use
	return out


const TEX := Vector2(2048, 720)


## 旗の絵の場所 (0〜1)。1 枠 256x144、まわり 8 は空き
static func uv(ch: String) -> Rect2:
	var i := maxi(ORDER.find(ch), 0)
	var w := 160.0 if i < 26 else 240.0
	return Rect2(Vector2(float(i % 8) * 256.0 + 9.0, float(i / 8) * 144.0 + 9.0) / TEX, Vector2(w - 2.0, 126.0) / TEX)


## 横 ÷ 縦
static func aspect(ch: String) -> float:
	return 1.25 if ORDER.find(ch) < 26 else 2.0


static func texture() -> ImageTexture:
	if _tex == null:
		var img := (preload("res://assets/flags/signals.png") as Texture2D).get_image()
		if img.is_compressed():
			img.decompress()
		img.generate_mipmaps()
		_tex = ImageTexture.create_from_image(img)
	return _tex


## 旗の並びを 2D に描く (設定の画面用)。h = 旗の高さ。描いた幅を返す
static func draw(ci: CanvasItem, code: String, at: Vector2, h: float, max_w := INF) -> float:
	var x := at.x
	var need := 0.0
	for g in code.split(" ", false):
		for ch in hoist(g):
			need += aspect(ch) * h + 3.0
		need += 6.0
	var k := minf(1.0, max_w / maxf(need, 1.0))
	for g in code.split(" ", false):
		for ch in hoist(g):
			var r := uv(ch)
			var sz := Vector2(aspect(ch) * h, h) * k
			ci.draw_texture_rect_region(texture(), Rect2(Vector2(x, at.y + (h - sz.y) * 0.5), sz), Rect2(r.position * TEX, r.size * TEX))
			x += sz.x + 3.0 * k
		x += 6.0 * k
	return x - at.x
