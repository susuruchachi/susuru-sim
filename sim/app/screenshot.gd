class_name Screenshot
extends Node
## 今の景色を写真に撮り、その機械の「写真」に入れる。
## ボタンや計器は写さない (設定の「撮影に計器」で写せる)。地図の出典の文字はいつも残す。
##   Windows など: ピクチャ › Susuru Sim    Android: ギャラリーの SusuruSim    iPad: 写真 App    Web: ダウンロード

## 撮り終わった。text: 画面に出すお知らせ
signal finished(text: String)

## 撮影のときも写す 2D 部品の visibility_layer (親の部品にも要る)
const KEEP_LAYER := 1 << 19
const JPG_QUALITY := 0.95
const FALLBACK_DIR := "user://screenshots"

var _busy := false
var _ios_saver: RefCounted
## 写真 App に渡している途中のファイル
var _ios_path := ""


func shoot() -> void:
	if _busy:
		return
	_busy = true
	var vp := get_viewport()
	var mask := vp.canvas_cull_mask
	# 部品を隠す (visible を消す) と、指でつかんでいる舵輪などが離れてしまうので、描く側だけで外す
	if GameSettings.value("shot_ui") <= 0.0:
		vp.canvas_cull_mask = KEEP_LAYER
	await RenderingServer.frame_post_draw
	var img := vp.get_texture().get_image()
	vp.canvas_cull_mask = mask
	if img == null or img.is_empty():
		_done("スクショを撮れませんでした")
		return
	img.convert(Image.FORMAT_RGB8)
	_save(img.save_jpg_to_buffer(JPG_QUALITY), file_name(Time.get_datetime_dict_from_system(), Time.get_ticks_msec() % 1000))


## 日時の入った名前 (続けて撮っても重ならないよう、ミリ秒も入れる)
static func file_name(t: Dictionary, ms: int) -> String:
	return "SusuruSim_%04d%02d%02d_%02d%02d%02d_%03d.jpg" % [t.year, t.month, t.day, t.hour, t.minute, t.second, ms]


## dir に書く。書いたファイルの場所 (書けなければ "")
static func write_to(dir: String, fname: String, jpg: PackedByteArray) -> String:
	if DirAccess.make_dir_recursive_absolute(dir) != OK:
		return ""
	var path := dir.path_join(fname)
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return ""
	var ok := f.store_buffer(jpg)
	f.close()
	return path if ok else ""


func _save(jpg: PackedByteArray, fname: String) -> void:
	if OS.has_feature("web"):
		JavaScriptBridge.download_buffer(jpg, fname, "image/jpeg")
		_done("スクショをダウンロードしました: " + fname)
		return
	match OS.get_name():
		"iOS":
			_save_ios(jpg, fname)
			return
		"Android":
			if _save_android(jpg, fname):
				_done("スクショをギャラリーに保存しました")
				return
	var pics := OS.get_system_dir(OS.SYSTEM_DIR_PICTURES)
	if pics != "" and write_to(pics.path_join("Susuru Sim"), fname, jpg) != "":
		_done("スクショを保存しました: ピクチャ › Susuru Sim › " + fname)
		return
	_save_fallback(jpg, fname)


## 写真の置き場所に入れられないときは、アプリの中に残す
func _save_fallback(jpg: PackedByteArray, fname: String) -> void:
	var path := write_to(FALLBACK_DIR, fname, jpg)
	if path == "":
		_done("スクショを保存できませんでした (空き容量を確かめてください)")
	elif OS.get_name() == "iOS":
		_done("写真に入れられないので、ファイル App の「SusuruSim › screenshots」に保存しました")
	else:
		_done("スクショを保存しました: " + ProjectSettings.globalize_path(path))


## Android 10 以降は、許可なしで MediaStore から「画像」に足せる
func _save_android(jpg: PackedByteArray, fname: String) -> bool:
	var rt = Engine.get_singleton("AndroidRuntime")
	if rt == null:
		return false
	var resolver = rt.getApplicationContext().getContentResolver()
	var Values = JavaClassWrapper.wrap("android.content.ContentValues")
	var Uri = JavaClassWrapper.wrap("android.net.Uri")
	if resolver == null or Values == null or Uri == null:
		return false
	var values = Values.ContentValues()
	values.put("_display_name", fname)
	values.put("mime_type", "image/jpeg")
	values.put("relative_path", "Pictures/SusuruSim")
	var item = resolver.insert(Uri.parse("content://media/external/images/media"), values)
	if JavaClassWrapper.get_exception() != null or item == null:
		return false
	var out = resolver.openOutputStream(item)
	if JavaClassWrapper.get_exception() != null or out == null:
		return false
	out.write(jpg)
	var ok := JavaClassWrapper.get_exception() == null
	out.close()
	return ok and JavaClassWrapper.get_exception() == null


## native/ios_file_picker の部品で写真 App に足す (初めの 1 回だけ、iPad が許可を聞く)
func _save_ios(jpg: PackedByteArray, fname: String) -> void:
	if _ios_saver == null and ClassDB.class_exists("IOSPhotoSaver"):
		_ios_saver = ClassDB.instantiate("IOSPhotoSaver")
		_ios_saver.connect("saved", _on_ios_saved)
	_ios_path = write_to(FALLBACK_DIR, fname, jpg)
	if _ios_path == "" or _ios_saver == null \
			or not _ios_saver.call("save", ProjectSettings.globalize_path(_ios_path)):
		_save_fallback(jpg, fname)


func _on_ios_saved(ok: bool) -> void:
	if ok:
		DirAccess.remove_absolute(_ios_path)
		_done("スクショを写真 App に保存しました")
	else:
		# 許可されなかったときなど。ファイルはもう書いてある
		_done("写真に入れられないので、ファイル App の「SusuruSim › screenshots」に保存しました")


func _done(text: String) -> void:
	_busy = false
	finished.emit(text)
