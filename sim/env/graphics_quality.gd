class_name GraphicsQuality
extends RefCounted
## 画質の段階。海の細かさ・影・空の映り込みの細かさ・アンチエイリアスをまとめて切り替える。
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


static func save(q: int) -> void:
	var cfg := ConfigFile.new()
	cfg.load(SETTINGS_PATH)
	cfg.set_value("graphics", "quality", q)
	cfg.save(SETTINGS_PATH)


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


static func set_power(p: int, q: int, viewport: Viewport) -> void:
	power = posmod(p, POWER_NAMES.size()) as Power
	var cfg := ConfigFile.new()
	cfg.load(SETTINGS_PATH)
	cfg.set_value("graphics", "power", power)
	cfg.save(SETTINGS_PATH)
	apply_resolution(q, viewport)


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


# 太陽の影が届く距離の基準 (遠くから船を見る時は main がカメラの距離に合わせて広げる)
static var shadow_base := 200.0
# 影の区切りの境目をつなぐか (実際の切り替えは main._fit_sun_shadow)
static var shadow_blend := true


static func apply(q: int, viewport: Viewport, ocean: Ocean, sky: SkyTime) -> void:
	var mobile := is_mobile()
	# 海面の格子 (600 m 四方を何分割するか)。波長の短い成分波 (海況「やや波」で約 2 m) を表せる細かさ
	ocean.set_quality(q, [128, 192, 256][q])
	var sun := sky.sun
	shadow_base = [60.0, 120.0, 200.0][q]
	sun.directional_shadow_max_distance = shadow_base
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS if q == 2 else DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	# 区切りの境目をなめらかにつなぐ (細かい影が境目でぷっつり消えないように)
	shadow_blend = q > 0
	sun.directional_shadow_blend_splits = shadow_blend
	RenderingServer.directional_shadow_atlas_set_size([1024, 2048, 4096][q], true)
	sky.environment.sky.radiance_size = [Sky.RADIANCE_SIZE_32, Sky.RADIANCE_SIZE_64, Sky.RADIANCE_SIZE_128][q]
	# 縁のギザギザ消し (MSAA)。Web (WebGL) では重いので使わない
	var msaa: Viewport.MSAA = [Viewport.MSAA_DISABLED, Viewport.MSAA_2X, Viewport.MSAA_4X][q]
	if OS.has_feature("web") or (is_compat() and q < 2):
		msaa = Viewport.MSAA_DISABLED
	elif mobile:
		msaa = Viewport.MSAA_2X if q == 2 else Viewport.MSAA_DISABLED
	viewport.msaa_3d = msaa
	# 物理の回数/秒。「高」の PC だけ 120 回、ほかは 60 回 (古い PC では 120 回だと
	# 物理だけで 1 コマの時間を使い切り、FPS が 13 → 35 と大きく変わった。自船は物理補間でなめらかに見える)
	Engine.physics_ticks_per_second = 120 if (q == 2 and not mobile) else 60
	Engine.max_physics_steps_per_frame = 6 if (q == 2 and not mobile) else 4
	# ブラウザ (WebAssembly) では船体の水の力の計算が PC の約 3 倍遅い (1 回約 5 ms、iPad では約 10 ms) ので、
	# 三角形を 3 組に分けて 1 ステップに 1 組ずつ計算する
	Ship.hydro_every = 3 if (OS.has_feature("web") or "--web" in OS.get_cmdline_user_args()) else 1
	apply_resolution(q, viewport)


## 3D を描く解像度。スマホ・タブレットの画面は画素がとても多く (iPad 約 2360×1640、
## Xperia 5 III 約 2520×1080)、全部の画素で海の計算をすると GPU が追いつかない。
## 3D だけ縦の画素数を段階ごとの値まで下げて描き、画面に引き伸ばす (文字や計器はそのままの細かさ)。
## 画面の大きさが変わったとき (縦横の回転) にも呼ぶ。
static func apply_resolution(q: int, viewport: Viewport) -> void:
	var mobile := is_mobile()
	# FPS に余裕があるときは x から y まで上げる
	var span := short_side_range(q, mobile, power)
	Engine.max_fps = SAVER_FPS if mobile and power == Power.SAVER else 0
	var h := float(DisplayServer.window_get_size().y)
	var w := float(DisplayServer.window_get_size().x)
	# 縦長の画面では短い辺で比べる
	var short_side := maxf(minf(h, w), 1.0)
	var lo := clampf(span.x / short_side, 0.25, 1.0)
	var hi := clampf(span.y / short_side, lo, 1.0)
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
