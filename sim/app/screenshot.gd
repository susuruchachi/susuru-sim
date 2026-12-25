class_name Screenshot
extends Node
## 今の景色を写真に撮り、その機械の「写真」に入れる。直前の数秒の動画 (ClipRecorder) も一緒に残す。
## ボタンや計器は写さない (設定の「撮影に計器」で写せる)。地図の出典の文字はいつも残す。
##   Windows など: ピクチャ › Susuru Sim    Android: ギャラリーの SusuruSim    iPad: 写真 App    Web: ダウンロード

## 写した (合図を出すとき)
signal taken
## 保存が終わった。text: 画面に出すお知らせ
signal finished(text: String)

## 撮影のときも写す 2D 部品の visibility_layer (親の部品にも要る)
const KEEP_LAYER := 1 << 19
const JPG_QUALITY := 0.95
const FALLBACK_DIR := "user://screenshots"

## 直前の動画を録っているもの (無ければ写真だけ)
var recorder: ClipRecorder
var _busy := false
## 写真 App に渡している途中のもの (終わるまで手放さない)
var _ios_savers: Array[RefCounted] = []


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
	_busy = false
	if img == null or img.is_empty():
		finished.emit("スクショを撮れませんでした")
		return
	taken.emit()
	img.convert(Image.FORMAT_RGB8)
	var fname := file_name(Time.get_datetime_dict_from_system(), Time.get_ticks_msec() % 1000)
	_save(img.save_jpg_to_buffer(JPG_QUALITY), fname)
	var clip := recorder.take() if recorder else PackedByteArray()
	if clip.is_empty():
		return
	if OS.has_feature("web"):
		# 続けて 2 つダウンロードすると、あとの方を捨てるブラウザがある
		await get_tree().create_timer(1.5).timeout
	_save(clip, fname.get_basename() + ".mp4")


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


## 写真 (.jpg) か動画 (.mp4) を、その機械の置き場所に入れる
func _save(data: PackedByteArray, fname: String) -> void:
	var video := fname.ends_with(".mp4")
	var what := "直前の動画" if video else "スクショ"
	if OS.has_feature("web"):
		JavaScriptBridge.download_buffer(data, fname, "video/mp4" if video else "image/jpeg")
		finished.emit("%sをダウンロードしました: %s" % [what, fname])
		return
	match OS.get_name():
		"iOS":
			_save_ios(data, fname, what)
			return
		"Android":
			if _save_android(data, fname, video):
				finished.emit(what + "をギャラリーに保存しました")
				return
	var pics := OS.get_system_dir(OS.SYSTEM_DIR_PICTURES)
	if pics != "" and write_to(pics.path_join("Susuru Sim"), fname, data) != "":
		finished.emit("%sを保存しました: ピクチャ › Susuru Sim › %s" % [what, fname])
		return
	# 写真の置き場所に入れられないときは、アプリの中に残す
	var path := write_to(FALLBACK_DIR, fname, data)
	if path == "":
		finished.emit(what + "を保存できませんでした (空き容量を確かめてください)")
	else:
		finished.emit("%sを保存しました: %s" % [what, ProjectSettings.globalize_path(path)])


## Android 10 以降は、許可なしで MediaStore から「画像」「動画」に足せる
func _save_android(data: PackedByteArray, fname: String, video: bool) -> bool:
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
	values.put("mime_type", "video/mp4" if video else "image/jpeg")
	values.put("relative_path", "Movies/SusuruSim" if video else "Pictures/SusuruSim")
	var item = resolver.insert(Uri.parse("content://media/external/%s/media" % ("video" if video else "images")), values)
	if JavaClassWrapper.get_exception() != null or item == null:
		return false
	var out = resolver.openOutputStream(item)
	if JavaClassWrapper.get_exception() != null or out == null:
		return false
	out.write(data)
	var ok := JavaClassWrapper.get_exception() == null
	out.close()
	return ok and JavaClassWrapper.get_exception() == null


## native/ios_file_picker の部品で写真 App に足す (初めの 1 回だけ、iPad が許可を聞く)
func _save_ios(data: PackedByteArray, fname: String, what: String) -> void:
	var path := write_to(FALLBACK_DIR, fname, data)
	if path == "":
		finished.emit(what + "を保存できませんでした (空き容量を確かめてください)")
		return
	var end := func(ok: bool) -> void:
		if ok:
			DirAccess.remove_absolute(path)
			finished.emit(what + "を写真 App に保存しました")
		else:
			# 許可されなかったときなど。ファイルはもう書いてある
			finished.emit(what + "を写真に入れられないので、ファイル App の「SusuruSim › screenshots」に保存しました")
	if not ClassDB.class_exists("IOSPhotoSaver"):
		end.call(false)
		return
	var saver: RefCounted = ClassDB.instantiate("IOSPhotoSaver")
	_ios_savers.append(saver)
	saver.connect("saved", func(ok: bool):
		_ios_savers.erase(saver)
		end.call(ok))
	if not saver.call("save", ProjectSettings.globalize_path(path)):
		_ios_savers.erase(saver)
		end.call(false)
