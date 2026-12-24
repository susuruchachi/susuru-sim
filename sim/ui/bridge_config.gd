class_name BridgeConfig
extends RefCounted
## 船橋の機器の選択 (テレグラフ・舵輪のデザイン、ベル、汽笛の種類と音程)。
## 乗り物ごとに保存する (乗り物の記録の "gear"、ModelPanel)。user://settings.cfg の [bridge] は前回の値 (保存していない船用)。

const PATH := "user://settings.cfg"
const AUTO_SHIFT := -99

const TELEGRAPHS := {
	"olympic": "オリンピック級 (真鍮・丸型)",
	"queenmary": "クイーン・メリー風 (アールデコ)",
	"warship": "軍艦のメーター型",
	"modern": "現代的なボタン式",
	"rotary": "レバー (回転つまみ式)",
	"tilt": "レバー (左右に倒す)",
	"fore": "レバー (前後に倒す)",
}
const WHEELS := {
	"classic": "古典的な舵輪 (木製・文字の彫り込み)",
	"handle": "ハンドル型 (現代の舵輪)",
	"azipod": "アジポッド用の旋回レバー",
}

static var telegraph := "olympic"
static var wheel := "classic"
static var bell := "auto"
static var horn_type := "steam_chime"
## 汽笛の音程 (標準の音から半音いくつ上げるか)。AUTO_SHIFT = 船の長さに合わせる
static var horn_shift := AUTO_SHIFT
## 自分で決めた汽笛の音 (MIDI の音の高さ、和音なら複数)。空 = 種類の標準の音 (+ horn_shift)
static var horn_custom: Array[int] = []
## 機関音の形式 (EngineSounds.TYPES)。auto = 船の長さ・速さ・煙突の煙に合わせる
static var engine_type := "auto"
static var engine_volume := 1.0
## 変わるたびに増える (汽笛の音を作り直す目印)
static var version := 0
## 変わったときに呼ぶ (main がテレグラフ・舵輪のデザインを変え、乗り物の記録に保存する)
static var on_changed := Callable()
static var _loaded := false


static func load_cfg() -> void:
	if _loaded:
		return
	_loaded = true
	var cfg := ConfigFile.new()
	if cfg.load(PATH) != OK:
		return
	telegraph = _pick(cfg.get_value("bridge", "telegraph", telegraph), TELEGRAPHS, telegraph)
	wheel = _pick(cfg.get_value("bridge", "wheel", wheel), WHEELS, wheel)
	bell = _pick(cfg.get_value("bridge", "bell", bell), ShipSounds.BELLS, bell)
	horn_type = _pick(cfg.get_value("bridge", "horn_type", horn_type), ShipSounds.HORN_TYPES, horn_type)
	horn_shift = int(cfg.get_value("bridge", "horn_shift", horn_shift))
	_set_custom(cfg.get_value("bridge", "horn_custom", []))
	engine_type = _pick(cfg.get_value("bridge", "engine_type", engine_type), engine_types(), engine_type)
	engine_volume = clampf(float(cfg.get_value("bridge", "engine_volume", engine_volume)), 0.0, 2.0)


static func save_cfg() -> void:
	var cfg := ConfigFile.new()
	cfg.load(PATH)
	cfg.set_value("bridge", "telegraph", telegraph)
	cfg.set_value("bridge", "wheel", wheel)
	cfg.set_value("bridge", "bell", bell)
	cfg.set_value("bridge", "horn_type", horn_type)
	cfg.set_value("bridge", "horn_shift", horn_shift)
	cfg.set_value("bridge", "horn_custom", horn_custom)
	cfg.set_value("bridge", "engine_type", engine_type)
	cfg.set_value("bridge", "engine_volume", engine_volume)
	cfg.save(PATH)


## 変えたら呼ぶ: 保存して、デザイン・音を作り直す
static func changed() -> void:
	version += 1
	save_cfg()
	if on_changed.is_valid():
		on_changed.call()


## 乗り物の記録に入れる形
static func to_dict() -> Dictionary:
	return {"telegraph": telegraph, "wheel": wheel, "bell": bell, "horn_type": horn_type,
		"horn_shift": horn_shift, "horn_custom": horn_custom.duplicate(),
		"engine_type": engine_type, "engine_volume": engine_volume}


## 乗り物の記録から (無い値は今のまま)
static func from_dict(d: Dictionary) -> void:
	if d.is_empty():
		return
	telegraph = _pick(d.get("telegraph", telegraph), TELEGRAPHS, telegraph)
	wheel = _pick(d.get("wheel", wheel), WHEELS, wheel)
	bell = _pick(d.get("bell", bell), ShipSounds.BELLS, bell)
	horn_type = _pick(d.get("horn_type", horn_type), ShipSounds.HORN_TYPES, horn_type)
	horn_shift = int(d.get("horn_shift", horn_shift))
	_set_custom(d.get("horn_custom", []))
	# 機関音ができる前の記録には無い: 前の乗り物の形式を引き継がず「自動」にする
	engine_type = _pick(d.get("engine_type", "auto"), engine_types(), "auto")
	engine_volume = clampf(float(d.get("engine_volume", 1.0)), 0.0, 2.0)
	changed()


## 機関音の形式の選択肢 (鍵 -> 名前)
static func engine_types() -> Dictionary:
	var out := {"auto": "自動 (船に合わせる)"}
	for k in EngineSounds.TYPES:
		out[k] = EngineSounds.TYPES[k]["label"]
	return out


static func _set_custom(a) -> void:
	horn_custom = []
	if a is Array:
		for m in a:
			horn_custom.append(clampi(int(m), 24, 108))


static func _pick(v, options: Dictionary, fallback: String) -> String:
	return String(v) if options.has(String(v)) else fallback


## テレグラフのベルの実際の種類 (auto: 丸型は電話のようなベル、現代型は電子音、ほかは小さなベル)
static func bell_kind() -> String:
	if bell != "auto":
		return bell
	if telegraph == "olympic" or telegraph == "queenmary":
		return "phone"
	return "electric" if telegraph == "modern" else "classic"


## 汽笛の実際の音 (MIDI、和音なら複数)
static func horn_midi(length_m: float) -> Array[int]:
	if not horn_custom.is_empty():
		return horn_custom.duplicate()
	var sh := ShipSounds.auto_shift(horn_type, length_m) if horn_shift == AUTO_SHIFT else horn_shift
	var out: Array[int] = []
	for m in ShipSounds.horn_notes(horn_type):
		out.append(m + sh)
	return out


static func next_key(options: Dictionary, cur: String, d := 1) -> String:
	var k := options.keys()
	return k[posmod(k.find(cur) + d, k.size())]
