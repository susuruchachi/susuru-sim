class_name ModelImages
extends GLTFDocumentExtension
## .glb / .gltf の中の画像を、画面カードへ送る前に小さくする。
## 8304×5384 の画像 1 枚で 240 MB 使い (読み込みの途中はその数倍)、iPad ではメモリ不足で OS にアプリを止められるため。
## 縮小版 (ミップマップ) もここで作る。あとから作ると、画像を一度読み戻して送り直すことになる。

const MAX_SIDE := 4096

static var _on := false


## 読み込みの前に呼ぶ (2 回目からは何もしない)
static func use() -> void:
	if not _on:
		_on = true
		GLTFDocument.register_gltf_document_extension(ModelImages.new(), true)


## 長い辺が MAX_SIDE を超える画像を縮める。縮めたら true
static func fit(img: Image, max_side := MAX_SIDE) -> bool:
	if img.is_compressed() or maxi(img.get_width(), img.get_height()) <= max_side:
		return false
	img.clear_mipmaps()
	# 半分ずつ縮めてから仕上げる (一度に縮めると細い線や文字が欠ける)
	while maxi(img.get_width(), img.get_height()) >= max_side * 2:
		img.shrink_x2()
	var k := float(max_side) / maxi(img.get_width(), img.get_height())
	if k < 1.0:
		img.resize(maxi(1, roundi(img.get_width() * k)), maxi(1, roundi(img.get_height() * k)), Image.INTERPOLATE_BILINEAR)
	return true


## png / jpg / webp だけ自分で開く。ret_image を空のまま返すと、Godot がふつうに開く
func _parse_image_data(_state: GLTFState, b: PackedByteArray, _mime: String, ret_image: Image) -> Error:
	if b.size() < 16:
		return OK
	var err := OK
	if b[0] == 0x89 and b[1] == 0x50:
		err = ret_image.load_png_from_buffer(b)
	elif b[0] == 0xFF and b[1] == 0xD8:
		err = ret_image.load_jpg_from_buffer(b)
	elif b[0] == 0x52 and b[1] == 0x49 and b[8] == 0x57:
		err = ret_image.load_webp_from_buffer(b)
	if err == OK and not ret_image.is_empty():
		fit(ret_image, ModelLoader.side_tex if ModelLoader.on_side() else MAX_SIDE)
		ret_image.generate_mipmaps()
	return OK
