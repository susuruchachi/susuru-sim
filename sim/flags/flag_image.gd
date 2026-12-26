class_name FlagImage
extends RefCounted
## 好きな画像を旗にする。縮めて WebP にし、文字 (base64) で旗のワイヤーの記録 ("img") に入れるので、
## 保存・同期・ZIP・姉妹船への写しは、配置のほかの物と同じに扱われる。

const MAX_SIDE := 384
## 記録に入れる大きさの上限 [文字]
const MAX_CHARS := 120000

static var _cache := {}   # base64 のハッシュ → {tex, aspect}


## 画像ファイルの中身を読む。読めなければ null
static func decode(b: PackedByteArray) -> Image:
	if b.size() < 12:
		return null
	var img := Image.new()
	var err := ERR_FILE_UNRECOGNIZED
	if b[0] == 0x89 and b[1] == 0x50:
		err = img.load_png_from_buffer(b)
	elif b[0] == 0xFF and b[1] == 0xD8:
		err = img.load_jpg_from_buffer(b)
	elif b.slice(0, 4).get_string_from_ascii() == "RIFF" and b.slice(8, 12).get_string_from_ascii() == "WEBP":
		err = img.load_webp_from_buffer(b)
	elif b[0] == 0x42 and b[1] == 0x4D:
		err = img.load_bmp_from_buffer(b)
	return img if err == OK and not img.is_empty() else null


## 記録に入れる文字にする。まわりの透明な所は切り落とす (旗の端がワイヤーに付くように)。だめなら ""
static func pack(img: Image) -> String:
	if img.is_compressed():
		img.decompress()
	img.clear_mipmaps()
	img.convert(Image.FORMAT_RGBA8)
	# 大きな写真は先に縮めてから調べる
	_fit(img, MAX_SIDE * 2)
	var used := img.get_used_rect()
	if used.size.x < 2 or used.size.y < 2:
		return ""
	img = img.get_region(used)
	var side := MAX_SIDE
	while side >= 96:
		_fit(img, side)
		var s := Marshalls.raw_to_base64(img.save_webp_to_buffer(true, 0.88))
		if s.length() <= MAX_CHARS:
			return s
		side = side * 3 / 4
	return ""


static func _fit(img: Image, side: int) -> void:
	var k := float(side) / maxf(img.get_width(), img.get_height())
	if k < 1.0:
		img.resize(maxi(roundi(img.get_width() * k), 2), maxi(roundi(img.get_height() * k), 2), Image.INTERPOLATE_LANCZOS)


## 記録の文字から絵を作る: {tex, aspect}。だめなら空
static func load_tex(s: String) -> Dictionary:
	var key := s.hash()
	if not _cache.has(key):
		var img := decode(Marshalls.base64_to_raw(s))
		if img == null:
			return {}
		img.convert(Image.FORMAT_RGBA8)
		img.fix_alpha_edges()
		img.generate_mipmaps()
		if _cache.size() > 24:
			_cache.clear()
		_cache[key] = {"tex": ImageTexture.create_from_image(img), "aspect": clampf(float(img.get_width()) / img.get_height(), 0.2, 8.0)}
	return _cache[key]
