class_name BridgeConfig
extends RefCounted
## 船橋の機器の選択 (テレグラフ・舵輪のデザイン、ベル、汽笛の種類と音程)。user://settings.cfg の [bridge] に保存。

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


static func save_cfg() -> void:
	var cfg := ConfigFile.new()
	cfg.load(PATH)
	cfg.set_value("bridge", "telegraph", telegraph)
	cfg.set_value("bridge", "wheel", wheel)
	cfg.set_value("bridge", "bell", bell)
	cfg.set_value("bridge", "horn_type", horn_type)
	cfg.set_value("bridge", "horn_shift", horn_shift)
	cfg.save(PATH)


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
	var sh := ShipSounds.auto_shift(horn_type, length_m) if horn_shift == AUTO_SHIFT else horn_shift
	var out: Array[int] = []
	for m in ShipSounds.horn_notes(horn_type):
		out.append(m + sh)
	return out


static func next_key(options: Dictionary, cur: String, d := 1) -> String:
	var k := options.keys()
	return k[posmod(k.find(cur) + d, k.size())]
