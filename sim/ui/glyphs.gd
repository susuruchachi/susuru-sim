class_name Glyphs
extends Node
## 画面の文字が「□」に化けないようにする。
## いつも使う字 (かな、JIS 第1・第2水準の漢字、欧文、ギリシャ・キリル文字、記号) は組み込みのフォントにある。
## それ以外 (ハングル、中国の漢字、アラビア文字、絵文字など) は、その字が初めて出てきたときに
## フォントを公開ページから取ってきて足す (user://tiles/ に残るので 2 回目からは通信しない)。
## OS のフォントは使わない (main.gd の _enter_tree の説明を参照)。
##
## 地図の名前や利用者が付けた名前など、ソースに無い文字を出すところでは can_show() を通す。
## フォントは tools/make_fonts.py で作る。足りない字は tests/font_test.gd が見つける。

const LATIN := "res://assets/fonts/NotoSans-latin.woff2"
const URL := "https://susuruchachi.github.io/susuru-sim/fonts/"
## 保存先 (フォントを作り直したら番号を上げる)
const CACHE := "fonts1/"
const RETRY_MS := 60000

## [最初の字, 最後の字, フォント (順に試す)]
const PACKS := [
	[0x0530, 0x058F, ["armenian"]], [0x0590, 0x05FF, ["hebrew"]], [0x0600, 0x06FF, ["arabic"]], [0x0750, 0x077F, ["arabic"]],
	[0x08A0, 0x08FF, ["arabic"]], [0x0900, 0x097F, ["devanagari"]], [0x0980, 0x09FF, ["bengali"]], [0x0A00, 0x0A7F, ["gurmukhi"]],
	[0x0A80, 0x0AFF, ["gujarati"]], [0x0B00, 0x0B7F, ["oriya"]], [0x0B80, 0x0BFF, ["tamil"]], [0x0C00, 0x0C7F, ["telugu"]],
	[0x0C80, 0x0CFF, ["kannada"]], [0x0D00, 0x0D7F, ["malayalam"]], [0x0D80, 0x0DFF, ["sinhala"]], [0x0E00, 0x0E7F, ["thai"]],
	[0x0E80, 0x0EFF, ["lao"]], [0x1000, 0x109F, ["myanmar"]], [0x10A0, 0x10FF, ["georgian"]], [0x1100, 0x11FF, ["hangul"]],
	[0x1200, 0x139F, ["ethiopic"]], [0x1780, 0x17FF, ["khmer"]], [0x2190, 0x2BFF, ["emoji"]], [0x3130, 0x318F, ["hangul"]],
	[0x3400, 0x9FFF, ["han_sc", "han_jp", "han_more"]], [0xAC00, 0xD7A3, ["hangul"]], [0xF900, 0xFAFF, ["han_jp"]],
	[0xFB50, 0xFDFF, ["arabic"]], [0xFE70, 0xFEFE, ["arabic"]], [0x1F000, 0x1FAFF, ["emoji"]], [0x20000, 0x2FFFF, ["han_jp"]],
]

static var _font: FontFile
static var _node: Glyphs
## 組み込みのフォントの RID
static var _builtin: Array[RID] = []
## 文字列 → 出せるか (フォントを足したら捨てる)
static var _cache := {}
## フォント名 → true (足した) / 次に試してよい時刻 [ms] (取得中・失敗)
static var _packs := {}

var _fetcher: TileFetcher


## 画面のフォントを整える (起動時に 1 回)
static func setup(f: FontFile) -> void:
	_font = f
	_use_msdf(f)
	var latin := load(LATIN) as FontFile
	if latin:
		_use_msdf(latin)
		f.fallbacks = [latin]
	_builtin = f.get_rids().duplicate()


static func _use_msdf(f: FontFile) -> void:
	if not f.multichannel_signed_distance_field:
		f.multichannel_signed_distance_field = true
		f.msdf_pixel_range = 8
		f.msdf_size = 48
	f.allow_system_fallback = false


func _ready() -> void:
	_node = self
	_fetcher = TileFetcher.new()
	_fetcher.max_parallel = 2
	_fetcher.offline = DisplayServer.get_name() == "headless"
	add_child(_fetcher)
	# 入力欄: 打った字も見る
	get_viewport().gui_focus_changed.connect(func(c: Control):
		if c is LineEdit and not c.text_changed.is_connected(can_show):
			c.text_changed.connect(can_show))


func _exit_tree() -> void:
	if _node == self:
		_node = null


## text の字が全部いま出せるか。足りなければフォントを取りに行く (届くと画面の字は自動で直る)
static func can_show(text: String) -> bool:
	if _cache.has(text):
		return _cache[text]
	if _font == null:
		return true
	var ok := true
	var waiting := false
	for i in text.length():
		var c := text.unicode_at(i)
		if _invisible(c) or _font.has_char(c):
			continue
		ok = false
		waiting = _request(c) or waiting
	# 取りに行った・あとで取り直す字があるときは覚えない (失敗したら次に聞かれたときにまた試す)
	if ok or not waiting:
		if _cache.size() > 4000:
			_cache.clear()
		_cache[text] = ok
	return ok


## 候補のうち、組み込みの字だけで出せる最初のもの。どれも出せなければ最初の空でないもの
static func pick(names: Array) -> String:
	var first := ""
	for n: String in names:
		if n == "":
			continue
		if first == "":
			first = n
		if _is_builtin(n):
			return n
	return first


static func _is_builtin(text: String) -> bool:
	if _font == null:
		return true
	for i in text.length():
		var c := text.unicode_at(i)
		if not _invisible(c) and not _in_builtin(c):
			return false
	return true


## 組み込みのフォントだけを見る (あとから足したフォントは数えない)
static func _in_builtin(c: int) -> bool:
	for r in _builtin:
		if TextServerManager.get_primary_interface().font_has_char(r, c):
			return true
	return false


## 形の無い字 (改行、書字方向の印、異体字の指定など)
static func _invisible(c: int) -> bool:
	return c < 0x20 or (c >= 0x7F and c < 0xA0) or c == 0xAD or (c >= 0x200B and c <= 0x200F) or (c >= 0x2028 and c <= 0x202E) \
		or (c >= 0x2060 and c <= 0x206F) or (c >= 0xFE00 and c <= 0xFE0F) or c == 0xFEFF or (c >= 0xE0000 and c <= 0xE0FFF)


static func _packs_for(c: int) -> Array:
	for p in PACKS:
		if c >= p[0] and c <= p[1]:
			return p[2]
	return []


## c のフォントを取りに行く。取得中か、あとで取り直すなら true。もう試すものが無ければ false
static func _request(c: int) -> bool:
	for name: String in _packs_for(c):
		var st = _packs.get(name, 0)
		if st is bool:
			continue
		if _node != null and Time.get_ticks_msec() >= st:
			_packs[name] = Time.get_ticks_msec() + RETRY_MS
			_node._fetcher.fetch([URL + name + ".woff2"], [CACHE + name + ".woff2"], func(body: PackedByteArray, _i: int): _add_pack(name, body))
		return true
	return false


static func _add_pack(name: String, body: PackedByteArray) -> void:
	if body.slice(0, 4).get_string_from_ascii() != "wOF2":
		if not body.is_empty():
			DirAccess.remove_absolute(TileFetcher.CACHE_DIR.path_join(CACHE + name + ".woff2"))
		return
	var f := FontFile.new()
	f.data = body
	_use_msdf(f)
	_packs[name] = true
	_cache.clear()
	_font.fallbacks = _font.fallbacks + [f]
