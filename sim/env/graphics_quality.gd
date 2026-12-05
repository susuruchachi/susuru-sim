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


static func save(q: int) -> void:
	var cfg := ConfigFile.new()
	cfg.load(SETTINGS_PATH)
	cfg.set_value("graphics", "quality", q)
	cfg.save(SETTINGS_PATH)


static func apply(q: int, viewport: Viewport, ocean: Ocean, sky: SkyTime) -> void:
	var mobile := OS.has_feature("mobile") or OS.has_feature("web")
	# 海面の格子 (600 m 四方を何分割するか)。波長の短い成分波 (海況「やや波」で約 2 m) を表せる細かさ
	ocean.set_quality(q, [128, 192, 256][q])
	var sun := sky.sun
	sun.directional_shadow_max_distance = [60.0, 120.0, 200.0][q]
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS if q == 2 else DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	RenderingServer.directional_shadow_atlas_set_size([1024, 2048, 4096][q], true)
	sky.environment.sky.radiance_size = [Sky.RADIANCE_SIZE_32, Sky.RADIANCE_SIZE_64, Sky.RADIANCE_SIZE_128][q]
	# 縁のギザギザ消し (MSAA)。Web (WebGL) では重いので使わない
	var msaa: Viewport.MSAA = [Viewport.MSAA_DISABLED, Viewport.MSAA_2X, Viewport.MSAA_4X][q]
	if OS.has_feature("web"):
		msaa = Viewport.MSAA_DISABLED
	elif mobile:
		msaa = Viewport.MSAA_2X if q == 2 else Viewport.MSAA_DISABLED
	viewport.msaa_3d = msaa
