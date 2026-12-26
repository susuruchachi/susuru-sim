class_name GraphicsQuality
extends RefCounted
## 画質。段階 (低・中・高) でまとめて切り替え、項目ごとに細かく変えることもできる (ITEMS)。
## 選んだ段階は user://settings.cfg に保存し、次に起動したときも使う。

const NAMES: Array[String] = ["低", "中", "高"]
const SETTINGS_PATH := "user://settings.cfg"

## 起動したときの段階: 保存した値。無ければ Web は低、それ以外 (PC・スマホ・タブレット) は中
static func initial() -> int:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) == OK and cfg.has_section_key("graphics", "quality"):
		return clampi(int(cfg.get_value("graphics", "quality")), 0, 2)
	return 0 if OS.has_feature("web") else 1


## 画質を自分で選んだ (または自動で下げた) ことがあるか
static func has_saved() -> bool:
	var cfg := ConfigFile.new()
	return cfg.load(SETTINGS_PATH) == OK and cfg.has_section_key("graphics", "quality")


## スマホ・タブレット・Web (軽い設定を使う)。PC で試すときは起動オプション -- --mobile
static func is_mobile() -> bool:
	return OS.has_feature("mobile") or OS.has_feature("web") or "--mobile" in OS.get_cmdline_user_args()


## OpenGL (Compatibility) で描いているか (Web の既定。Windows は Vulkan が使えない古い GPU のとき)
static func is_compat() -> bool:
	return RenderingServer.get_current_rendering_method() == "gl_compatibility"


## 電池の使い方 (スマホ・タブレットだけ)。
## 標準: 60 コマ/秒。3D の解像度の上限を画面より少し下げ、GPU が全力で回り続けないようにする
## 長持ち: 30 コマ/秒、3D の解像度は画質の段階の下限のまま
## 画質優先: 60 コマ/秒を保てるかぎり、3D の解像度を画面そのままの細かさまで上げる
enum Power { NORMAL, SAVER, FINE }
const POWER_NAMES: Array[String] = ["標準", "長持ち (30 コマ/秒)", "画質優先"]
const SAVER_FPS := 30
static var power := Power.NORMAL


static func load_power() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) == OK:
		power = clampi(int(cfg.get_value("graphics", "power", 0)), 0, 2) as Power


static func set_power(p: int, viewport: Viewport) -> void:
	power = posmod(p, POWER_NAMES.size()) as Power
	var cfg := ConfigFile.new()
	cfg.load(SETTINGS_PATH)
	cfg.set_value("graphics", "power", power)
	cfg.save(SETTINGS_PATH)
	apply_resolution(viewport)


## 3D の解像度の範囲 (画面の短い辺の画素数): x = 下限、y = 上限
static func short_side_range(q: int, mobile: bool, p: Power) -> Vector2:
	if not mobile:
		return Vector2([720.0, 1080.0, 1.0e9][q], [1080.0, 1.0e9, 1.0e9][q])
	var lo: float = [540.0, 810.0, 1080.0][q]
	match p:
		Power.SAVER:
			return Vector2(lo, lo)
		Power.FINE:
			return Vector2(lo, [1080.0, 1.0e9, 1.0e9][q])
	return Vector2(lo, [810.0, 1200.0, 1400.0][q])


## 細かい設定。段階 (低・中・高) を選ぶと全部がその段階の値になり、項目ごとに変えたものだけ detail に入る
## 項目: [鍵, 名前, 説明, 選べる値]
const ITEMS: Array = [
	["res", "3D の解像度", "GPU の重さに一番効く。自動 = 速さに余裕があれば細かくする", ["自動", "50%", "67%", "80%", "100%"]],
	["msaa", "ギザギザ消し", "船の縁や手すりの線をなめらかに (MSAA)", ["切", "2×", "4×"]],
	["shadow", "影", "太陽の影の細かさと届く距離", ["切", "低", "中", "高"]],
	["ocean", "海面", "波の網目と、さざ波・泡の細かさ", ["低", "中", "高"]],
	["reflect", "映り込み", "海や船体に映る空の細かさ", ["低", "中", "高"]],
	["spray", "しぶき", "船首の波しぶきの量 (CPU も使う)", ["少", "中", "多"]],
	["terrain", "地形", "山や海岸の細かさ (通信量・メモリも増える)", ["低", "中", "高"]],
	["city", "街・建物", "見える距離と建物の細かさ (メモリも増える)", ["低", "中", "高"]],
	["marks", "ブイ・灯台", "形まで描く距離", ["近", "中", "遠"]],
	["particles", "雨・煙", "雨粒と煙突の煙の量", ["少", "中", "多"]],
	["lights", "船の明かり", "夜の船の照明の数と影", ["少", "中", "多"]],
	["physics", "物理の計算", "1 秒あたりの回数 (CPU の重さ)", ["60 回", "120 回"]],
]
const RES_SCALES: Array[float] = [0.0, 0.5, 0.67, 0.8, 1.0]
const CUSTOM_NAME := "カスタム"
## 今の段階と、段階の値から変えた項目 (鍵 -> 選んだ番号)
static var preset := 1
static var detail := {}


static func item(key: String) -> Array:
	for it in ITEMS:
		if it[0] == key:
			return it
	return []


## この機械で変えられる項目か
static func has_item(key: String) -> bool:
	match key:
		"msaa":
			return not OS.has_feature("web")   # WebGL では重いので使わない
		"physics":
			return not is_mobile()
	return true


## 段階 q での値
static func default_value(key: String, q: int) -> int:
	match key:
		"res":
			return 0
		"msaa":
			if OS.has_feature("web") or (is_compat() and q < 2):
				return 0
			if is_mobile():
				return 1 if q == 2 else 0
			return q
		"shadow":
			return q + 1
		"physics":
			# 「高」の PC だけ 120 回、ほかは 60 回 (古い PC では 120 回だと物理だけで 1 コマの時間を
			# 使い切り、FPS が 13 → 35 と大きく変わった。自船は物理補間でなめらかに見える)
			return 1 if q == 2 and not is_mobile() else 0
	return q


static func value(key: String) -> int:
	return detail[key] if detail.has(key) and has_item(key) else default_value(key, preset)


## 保存してある段階と細かい設定を読む
static func load_all() -> void:
	preset = initial()
	detail = {}
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return
	for it in ITEMS:
		if cfg.has_section_key("graphics_detail", it[0]):
			detail[it[0]] = clampi(int(cfg.get_value("graphics_detail", it[0])), 0, it[3].size() - 1)


## 段階を選ぶ (細かく変えた分は消える)
static func set_preset(q: int) -> void:
	preset = clampi(q, 0, NAMES.size() - 1)
	detail = {}
	_save_all()


static func set_item(key: String, v: int) -> void:
	if v == default_value(key, preset):
		detail.erase(key)
	else:
		detail[key] = v
	_save_all()


static func _save_all() -> void:
	var cfg := ConfigFile.new()
	cfg.load(SETTINGS_PATH)
	cfg.set_value("graphics", "quality", preset)
	if cfg.has_section("graphics_detail"):
		cfg.erase_section("graphics_detail")
	for k in detail:
		cfg.set_value("graphics_detail", k, detail[k])
	cfg.save(SETTINGS_PATH)


static func preset_name() -> String:
	return NAMES[preset] if detail.is_empty() else CUSTOM_NAME


# 太陽の影が届く距離の基準 (遠くから船を見る時は main がカメラの距離に合わせて広げる)
static var shadow_base := 200.0
# 影の区切りの境目をつなぐか (実際の切り替えは main._fit_sun_shadow)
static var shadow_blend := true


## 影・映り込み・ギザギザ消し・物理の回数・解像度を今の設定に合わせる (海や地形は main が各自へ渡す)
static func apply(viewport: Viewport, sky: SkyTime) -> void:
	var sh := value("shadow") - 1
	sky.set_shadows(sh >= 0)
	sh = maxi(sh, 0)
	var sun := sky.sun
	shadow_base = [60.0, 120.0, 200.0][sh]
	sun.directional_shadow_max_distance = shadow_base
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS if sh == 2 else DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	# 区切りの境目をなめらかにつなぐ (細かい影が境目でぷっつり消えないように)
	shadow_blend = sh > 0
	sun.directional_shadow_blend_splits = shadow_blend
	RenderingServer.directional_shadow_atlas_set_size([1024, 2048, 4096][sh], true)
	var rad: Sky.RadianceSize = [Sky.RADIANCE_SIZE_32, Sky.RADIANCE_SIZE_64, Sky.RADIANCE_SIZE_128][value("reflect")]
	if sky.environment.sky.radiance_size != rad:
		sky.environment.sky.radiance_size = rad
	viewport.msaa_3d = [Viewport.MSAA_DISABLED, Viewport.MSAA_2X, Viewport.MSAA_4X][value("msaa")]
	var fast := value("physics") == 1
	Engine.physics_ticks_per_second = 120 if fast else 60
	Engine.max_physics_steps_per_frame = 6 if fast else 4
	# ブラウザ (WebAssembly) では船体の水の力の計算が PC の約 3 倍遅い (1 回約 5 ms、iPad では約 10 ms) ので、
	# 三角形を 3 組に分けて 1 ステップに 1 組ずつ計算する。スマホ・タブレットのアプリも、熱と電池のため 2 組に分ける
	Ship.hydro_every = 3 if (OS.has_feature("web") or "--web" in OS.get_cmdline_user_args()) else (2 if is_mobile() else 1)
	apply_resolution(viewport)


## 3D を描く解像度。スマホ・タブレットの画面は画素がとても多く (iPad 約 2360×1640、
## Xperia 5 III 約 2520×1080)、全部の画素で海の計算をすると GPU が追いつかない。
## 3D だけ縦の画素数を段階ごとの値まで下げて描き、画面に引き伸ばす (文字や計器はそのままの細かさ)。
## 画面の大きさが変わったとき (縦横の回転) にも呼ぶ。
static func apply_resolution(viewport: Viewport) -> void:
	var mobile := is_mobile()
	# FPS に余裕があるときは x から y まで上げる
	var span := short_side_range(preset, mobile, power)
	var cap := GameSettings.fps_cap()
	if mobile and power == Power.SAVER:
		cap = SAVER_FPS if cap == 0 else mini(cap, SAVER_FPS)
	Engine.max_fps = cap
	var h := float(DisplayServer.window_get_size().y)
	var w := float(DisplayServer.window_get_size().x)
	# 縦長の画面では短い辺で比べる
	var short_side := maxf(minf(h, w), 1.0)
	var lo := clampf(span.x / short_side, 0.25, 1.0)
	var hi := clampf(span.y / short_side, lo, 1.0)
	var fixed := RES_SCALES[value("res")]
	if fixed > 0.0:
		lo = fixed
		hi = fixed
	viewport.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
	if dyn == null or not is_instance_valid(dyn):
		viewport.scaling_3d_scale = lo
		return
	var first := dyn.viewport == null
	dyn.viewport = viewport
	dyn.set_range(lo, hi)
	# 初めは下限から (余裕があれば数秒ごとに上がる)
	viewport.scaling_3d_scale = lo if first else clampf(viewport.scaling_3d_scale, lo, hi)


## FPS に合わせて解像度を動かすもの (main が作る)
static var dyn: DynamicResolution


## 3D を描いている解像度 (表示用)
static func render_size(viewport: Viewport) -> Vector2i:
	var s := Vector2(DisplayServer.window_get_size()) * viewport.scaling_3d_scale
	return Vector2i(s.round())
