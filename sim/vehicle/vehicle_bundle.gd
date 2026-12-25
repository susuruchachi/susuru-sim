class_name VehicleBundle
extends RefCounted
## 保存した乗り物を全部まとめた 1 つの .zip (控え・別のデバイスへの引っ越し・人に渡す用)。
##   susuru-vehicles.json    目印 {format, owner, count}
##   vehicles/<id>.json      乗り物の記録 (このデバイスだけの場所 path / copy は除く)
##   models/<sha256>.<拡張子>  モデルの本体 (同じモデルを何台で使っても 1 つ)
## 1 台ずつの書き出し (glb + vehicle.json、ModelPanel._export) とは別の形。
## 大きいモデルで画面が止まらないよう、begin 以降の呼び出しは 1 台ずつ別スレッドから呼べる。

const MANIFEST := "susuru-vehicles.json"
const FORMAT := 1

## 読み込んだ結果 (画面に出す用)
var added := 0
var updated := 0
var kept := 0  # このデバイスの方が同じか新しい
var failed := 0
var no_model := PackedStringArray()  # モデルの本体が無い乗り物の名前
var ids := {}  # 書き換えた記録の id

var _zp: ZIPPacker
var _zr: ZIPReader
var _models := {}  # 書き出し: もう入れたモデル
var _prefix := ""
var _same_owner := false
var _tmp := ""


## アカウントの見分け。id そのものは人に渡るファイルに書かない
static func owner_tag(user_id: String) -> String:
	return "" if user_id == "" else ("susuru:" + user_id).sha256_text()


# ---------------------------------------------------------------- 書き出し

func begin_write(path: String, user_id := "", count := 0) -> bool:
	_tmp = path + ".part"
	_zp = ZIPPacker.new()
	if _zp.open(path) != OK:
		return false
	return _put(MANIFEST, JSON.stringify({"format": FORMAT, "owner": owner_tag(user_id), "count": count}).to_utf8_buffer())


## 1 台入れる。モデルの本体が無い・読めないときも設定だけは入れて、no_model に名前を残す
func write_vehicle(rec: Dictionary) -> bool:
	var r := rec.duplicate(true)
	var m: Dictionary = r.get("model", {})
	var src := VehicleLibrary.model_path(m)
	var ext := String(m.get("ext", "")).to_lower()
	if src != "" and (ext == "obj" or ext == "gltf"):
		# 色や形の続きを別のファイルに持つ形式: 一緒に .zip にして、1 ファイルで完結するモデルにする
		var parts := companions(src, ext)
		if not parts.is_empty() and _pack_parts(src, parts):
			src = _tmp
			ext = "zip"
			m["name"] = String(m.get("name", "model")).get_basename() + ".zip"
	m.erase("path")
	m.erase("copy")
	var ok := true
	if src == "":
		no_model.append(String(r.get("name", "")))
	else:
		# 元の場所のファイルは保存のあとで変わっていることがあるので、いまの中身で数え直す
		var sha := FileAccess.get_sha256(src)
		m["sha256"] = sha
		m["ext"] = ext
		var name := "models/%s.%s" % [sha, ext]
		if not _models.has(name):
			var data := FileAccess.get_file_as_bytes(src)
			if data.is_empty():
				no_model.append(String(r.get("name", "")))
			else:
				ok = _put(name, data, ext == "zip")
				_models[name] = true
	if FileAccess.file_exists(_tmp):
		DirAccess.remove_absolute(_tmp)
	r["model"] = m
	return _put("vehicles/%s.json" % r["id"], JSON.stringify(r, "\t").to_utf8_buffer()) and ok


func end_write() -> bool:
	return _zp.close() == OK


func _put(name: String, data: PackedByteArray, stored := false) -> bool:
	# もう縮んでいる .zip は縮め直さない (時間がかかるだけ)
	_zp.compression_level = ZIPPacker.COMPRESSION_NONE if stored else ZIPPacker.COMPRESSION_DEFAULT
	return _zp.start_file(name) == OK and _zp.write_file(data) == OK and _zp.close_file() == OK


## モデルが参照している別のファイル (モデルのフォルダから見た場所)。
## フォルダの外を指すもの (..、絶対パス) は .zip に入れられないので除く
static func companions(path: String, ext: String) -> PackedStringArray:
	var refs := PackedStringArray()
	if ext == "obj":
		for line in FileAccess.get_file_as_string(path).split("\n", false):
			if line.begins_with("mtllib "):
				refs.append(line.substr(7).strip_edges())
	elif ext == "gltf":
		var j = JSON.parse_string(FileAccess.get_file_as_string(path))
		if j is Dictionary:
			for key in ["buffers", "images"]:
				for b in j.get(key, []):
					var u := String(b.get("uri", ""))
					if u != "" and not u.begins_with("data:"):
						refs.append(u.uri_decode())
	var out := PackedStringArray()
	for f in refs:
		if not f.contains("..") and not f.is_absolute_path() and not f in out \
				and FileAccess.file_exists(path.get_base_dir().path_join(f)):
			out.append(f)
	return out


func _pack_parts(src: String, parts: PackedStringArray) -> bool:
	var z := ZIPPacker.new()
	if z.open(_tmp) != OK:
		return false
	var ok := true
	for f in PackedStringArray([src.get_file()]) + parts:
		ok = z.start_file(f) == OK and z.write_file(FileAccess.get_file_as_bytes(src.get_base_dir().path_join(f))) == OK \
			and z.close_file() == OK and ok
	return z.close() == OK and ok


# ---------------------------------------------------------------- 読み込み

## まとめた .zip なら true (1 台ずつの .zip やモデルの .zip は false)
static func is_bundle(path: String) -> bool:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null or f.get_length() < 4 or f.get_buffer(4) != PackedByteArray([0x50, 0x4B, 3, 4]):
		return false
	f.close()
	var z := ZIPReader.new()
	if z.open(path) != OK:
		return false
	var found := _find_prefix(z.get_files()) != "-"
	z.close()
	return found


## 展開してからフォルダごと .zip にし直したものは、頭に「フォルダ名/」が付く。目印が無ければ "-"
static func _find_prefix(files: PackedStringArray) -> String:
	for f in files:
		if f.get_file() == MANIFEST and not f.begins_with("__MACOSX"):
			return f.trim_suffix(MANIFEST)
	return "-"


## 開いて、入っている乗り物の (.zip の中の) 名前を返す。開けない・新しすぎるときは空
func begin_read(path: String, user_id := "") -> PackedStringArray:
	var out := PackedStringArray()
	_zr = ZIPReader.new()
	if _zr.open(path) != OK:
		return out
	var files := _zr.get_files()
	_prefix = _find_prefix(files)
	var man = JSON.parse_string(_zr.read_file(_prefix + MANIFEST).get_string_from_utf8()) if _prefix != "-" else null
	if not man is Dictionary or int(man.get("format", 0)) > FORMAT:
		return out
	_same_owner = user_id != "" and String(man.get("owner", "")) == owner_tag(user_id)
	for f in files:
		if f.begins_with(_prefix + "vehicles/") and f.get_extension() == "json":
			out.append(f)
	return out


## 1 台読む。このデバイスの記録の方が新しければ、そのまま残す (書きかけの設定を古い控えで消さない)
func read_vehicle(entry: String) -> void:
	var r = JSON.parse_string(_zr.read_file(entry).get_string_from_utf8())
	if not r is Dictionary or not _is_hex(String(r.get("id", "")), 24) or not r.get("model", {}) is Dictionary \
			or not r.get("ship", {}) is Dictionary or r.get("deleted", false):
		failed += 1
		return
	var m: Dictionary = r.get("model", {})
	m.erase("path")
	m.erase("copy")
	var copy := _take_model(m)
	if copy != "":
		m["copy"] = copy
	r["model"] = m
	var cur := _find_local(r["id"])
	if cur.is_empty():
		if not _same_owner:
			# 別の人の (かもしれない) 乗り物: 同じ id のままだと、同期の表で元の人の行とぶつかって送れなくなる
			r["origin"] = r["id"]
			r["id"] = VehicleLibrary.new_id()
	else:
		r["id"] = cur["id"]
		if cur.has("origin"):
			r["origin"] = cur["origin"]
		if cur.get("deleted", false):
			# 消した乗り物を控えから戻す: 「消した」より新しい記録にしないと、同期でまた消える
			r["rev"] = maxi(int(r.get("rev", 0)), int(cur.get("rev", 0)))
			_count(VehicleLibrary.save_record(r), r, true)
			return
		if not VehicleSync._newer(r, cur):
			kept += 1
			var cm: Dictionary = cur.get("model", {})
			if copy != "" and cm.get("sha256", "") == m["sha256"] and VehicleLibrary.model_path(cm) == "":
				cm["copy"] = copy  # 設定はあるのにモデルの本体だけ無かった
				VehicleLibrary.write_raw(cur)
				ids[cur["id"]] = true
			return
	_count(VehicleLibrary.write_raw(r), r, cur.is_empty())


func end_read() -> void:
	_zr.close()


func _count(ok: bool, r: Dictionary, is_new: bool) -> void:
	if not ok:
		failed += 1
		return
	ids[r["id"]] = true
	if is_new:
		added += 1
	else:
		updated += 1
	if not r["model"].has("copy") and VehicleLibrary.model_path(r["model"]) == "":
		no_model.append(String(r.get("name", "")))


## モデルの本体をライブラリに置く。置いた場所、無い・壊れているときは ""
func _take_model(m: Dictionary) -> String:
	var sha := String(m.get("sha256", ""))
	var ext := String(m.get("ext", ""))
	if not _is_hex(sha, 64) or not ext in ModelLoader.NATIVE + ModelLoader.VIA_BLENDER:
		return ""
	var dst := VehicleLibrary.model_copy_path(m)
	if FileAccess.file_exists(dst):
		return dst
	var entry := "%smodels/%s.%s" % [_prefix, sha, ext]
	if not _zr.file_exists(entry):
		return ""
	var data := _zr.read_file(entry)
	var h := HashingContext.new()
	h.start(HashingContext.HASH_SHA256)
	if data.is_empty() or h.update(data) != OK or h.finish().hex_encode() != sha:
		return ""
	DirAccess.make_dir_recursive_absolute(dst.get_base_dir())
	var f := FileAccess.open(dst, FileAccess.WRITE)
	if f == null:
		return ""
	var ok := f.store_buffer(data)
	f.close()
	if not ok:  # 空き容量が足りない: 半端なファイルを残さない
		DirAccess.remove_absolute(dst)
		return ""
	return dst


## この id の記録。前に別の id で読み込んだもの (origin) も同じ乗り物とみなす
static func _find_local(id: String) -> Dictionary:
	var r := VehicleLibrary.load_record(id)
	if not r.is_empty():
		return r
	for x in VehicleLibrary.list(true):
		if x.get("origin", "") == id:
			return x
	return {}


static func _is_hex(s: String, n: int) -> bool:
	return s.length() == n and s.is_valid_hex_number()


func summary() -> String:
	var t := PackedStringArray()
	if added > 0:
		t.append("%d 台を足しました" % added)
	if updated > 0:
		t.append("%d 台を新しい内容にしました" % updated)
	if kept > 0:
		t.append("%d 台はこのデバイスの方が同じか新しいので、そのままにしました" % kept)
	if failed > 0:
		t.append("%d 台は読めませんでした" % failed)
	return "、".join(t) + "。" + missing_note()


func missing_note() -> String:
	return "" if no_model.is_empty() else "\nモデルの本体が無く、設定だけのもの: " + "、".join(no_model)
