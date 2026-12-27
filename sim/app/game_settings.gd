class_name GameSettings
extends RefCounted
## 画質以外の設定 (コマ数の上限・画面の大きさ・視野・音量・見回す速さ)。user://settings.cfg の [game] に保存する。

## 項目: [鍵, 名前, 説明, 選べる値, 値の名前, 初めの番号]
const ITEMS: Array = [
	["fps", "コマ数の上限", "下げると電池と熱を抑えられる (コマ/秒)", [0, 30, 45, 60, 120], ["なし", "30", "45", "60", "120"], 0],
	["vsync", "垂直同期", "切ると反応は速いが、画面に横の切れ目が出ることがある", [0, 1], ["切", "入"], 1],
	["ui", "文字とボタン", "計器とボタンの大きさ (小さな画面では広がりきらない)", [0.85, 1.0, 1.15, 1.3], ["小", "標準", "大", "特大"], 1],
	["fov", "視野の広さ", "広いほど遠近が強く、狭いほど望遠", [50.0, 60.0, 75.0, 90.0], ["50°", "60°", "75°", "90°"], 2],
	["volume", "音量", "汽笛・雨・風・機関などすべて", [0.0, 0.25, 0.5, 0.75, 1.0], ["0", "25", "50", "75", "100%"], 4],
	["look", "見回す速さ", "ドラッグで視点が回る速さ", [0.6, 1.0, 1.6], ["遅い", "標準", "速い"], 1],
	["steady", "船上の視点の揺れ", "船橋など船の上からの視点が、船の揺れでどれだけ傾くか", [0.0, 0.75, 1.0], ["船と一緒", "やわらげる", "水平"], 1],
	["roll", "追尾の傾き", "飛行機・宇宙船を後ろから追う視点が、機体の横の傾きにも付いていくか", [0, 1], ["水平のまま", "機体と一緒"], 1],
	["damage", "船の損傷", "衝突・座礁・被弾で船体に穴があき、浸水して沈むか", [0, 1], ["なし", "あり"], 1],
	["names", "宇宙で星の名前", "宇宙にいる間、惑星や衛星の名前と距離を画面に出すか", [0, 1], ["出さない", "出す"], 1],
	["shot_ui", "撮影に計器", "「撮影」のスクショに、計器とボタンも写すか", [0, 1], ["写さない", "写す"], 0],
	["clip", "撮影に動画", "「撮影」のとき、直前の動画も残す (音なし、計器も写る)", [0.0, 5.0, 10.0], ["なし", "5秒", "10秒"], 2],
	["cache", "地図の保存量", "超えると、長く使っていない地図から消す (要るときにまた取る)", [0.5, 1.0, 3.0, 8.0], ["0.5", "1", "3", "8 GB"], 1],
]
static var _v := {}


static func item(key: String) -> Array:
	for it in ITEMS:
		if it[0] == key:
			return it
	return []


## この機械で変えられる項目か (垂直同期はスマホ・Web では切れない)
static func has_item(key: String) -> bool:
	return (key != "vsync" or OS.has_feature("pc")) and (key != "cache" or not OS.has_feature("web"))


## 選んでいる番号
static func index(key: String) -> int:
	return _v.get(key, item(key)[5])


static func value(key: String) -> float:
	return float(item(key)[3][index(key)])


static func load_all() -> void:
	_v = {}
	var cfg := ConfigFile.new()
	if cfg.load(GraphicsQuality.SETTINGS_PATH) != OK:
		return
	for it in ITEMS:
		if cfg.has_section_key("game", it[0]):
			_v[it[0]] = clampi(int(cfg.get_value("game", it[0])), 0, it[3].size() - 1)


static func set_index(key: String, i: int) -> void:
	_v[key] = i
	var cfg := ConfigFile.new()
	cfg.load(GraphicsQuality.SETTINGS_PATH)
	cfg.set_value("game", key, i)
	cfg.save(GraphicsQuality.SETTINGS_PATH)


static func fps_cap() -> int:
	return int(value("fps"))


static func damage_on() -> bool:
	return value("damage") > 0.5


static func fov() -> float:
	return value("fov")


## 地図の保存量の上限 [バイト]。Web は保存したものを全部メモリに読み込むので小さく固定
static func cache_limit() -> int:
	return int((0.3 if OS.has_feature("web") else value("cache")) * 1e9)


## 全体の音の出口に、大きすぎる所だけ抑える仕掛けを 1 つ付ける (音が重なっても割れないように)
static func _limit_master() -> void:
	for i in AudioServer.get_bus_effect_count(0):
		if AudioServer.get_bus_effect(0, i) is AudioEffectHardLimiter:
			return
	var lim := AudioEffectHardLimiter.new()
	lim.ceiling_db = -1.0
	AudioServer.add_bus_effect(0, lim)


static func apply() -> void:
	UiScale.user = value("ui")
	OrbitCamera.sensitivity = value("look")
	OrbitCamera.steady = value("steady")
	OrbitCamera.chase_roll = value("roll") > 0.5
	OrbitCamera.steady_max = deg_to_rad(60.0 if OrbitCamera.steady > 0.99 else 12.0)
	_limit_master()
	var vol := value("volume")
	AudioServer.set_bus_mute(0, vol <= 0.0)
	AudioServer.set_bus_volume_db(0, linear_to_db(maxf(vol, 0.001)))
	if has_item("vsync") and DisplayServer.get_name() != "headless":
		var m := DisplayServer.VSYNC_ENABLED if value("vsync") > 0.0 else DisplayServer.VSYNC_DISABLED
		if DisplayServer.window_get_vsync_mode() != m:
			DisplayServer.window_set_vsync_mode(m)
