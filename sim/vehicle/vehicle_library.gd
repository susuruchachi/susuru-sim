class_name VehicleLibrary
extends RefCounted
## 作った乗り物 (船・飛行機・…) を名前つきで保存する場所。
## 1 台 = user://vehicles/<id>.json。モデルの本体は user://vehicles/models/<sha256>.<拡張子> に 1 つだけ置く
## (同じモデルを何台で使っても 1 つ)。記録はデバイス間の同期・マルチプレイでそのまま送れる形 (JSON) にしてある:
##   id      どのデバイスでも重ならない名前 (作ったデバイスで決める)
##   rev     保存するたびに 1 増える。updated (UNIX 秒) と合わせて、同期のときに新しい方を選ぶ
##   model   sha256 でモデルの中身を指す。別のデバイスでは同じ中身のファイルを探す / 受け取る
##   kind    "ship" / "plane" / "spacecraft" / "car"。設定 (ship など) と部品 (parts) は種類ごと

const DIR := "user://vehicles"
const MODEL_DIR := "user://vehicles/models"
const FORMAT := 1
## 中身が 1 ファイルで完結するもの (画像を別に持たない) は、ライブラリにコピーして持っておく
const SELF_CONTAINED := ["glb", "zip", "stl", "ply", "dae"]
const KINDS := {"ship": "船", "plane": "飛行機", "spacecraft": "宇宙船", "car": "車"}

static var dir_override := ""


static func _dir() -> String:
	return dir_override if dir_override != "" else DIR


static func _model_dir() -> String:
	return _dir() + "/models"


static func new_id() -> String:
	var c := Crypto.new()
	return c.generate_random_bytes(12).hex_encode()


static func new_record(kind := "ship") -> Dictionary:
	return {"format": FORMAT, "id": new_id(), "name": "", "kind": kind, "rev": 0, "updated": 0,
		"model": {}, "ship": {}, "parts": []}


## 保存した乗り物の一覧 (新しい順)
static func list(include_deleted := false) -> Array:
	var out := []
	var d := DirAccess.open(_dir())
	if d == null:
		return out
	for f in d.get_files():
		if f.get_extension() == "json":
			var r := load_record(f.get_basename())
			if not r.is_empty() and (include_deleted or not r.get("deleted", false)):
				out.append(r)
	out.sort_custom(func(a, b): return a.get("updated", 0) > b.get("updated", 0))
	return out


static func load_record(id: String) -> Dictionary:
	var t := FileAccess.get_file_as_string(_dir() + "/" + id + ".json")
	if t == "":
		return {}
	var v = JSON.parse_string(t)
	return v if v is Dictionary and v.get("id", "") == id else {}


## 保存する (rev と updated を進める)。一時ファイルに書いてから入れ替えるので、途中で落ちても前の記録は残る。
static func save_record(r: Dictionary) -> bool:
	DirAccess.make_dir_recursive_absolute(_dir())
	r["format"] = FORMAT
	var m: Dictionary = r.get("model", {})
	if String(m.get("ext", "")) == "" and String(m.get("sha256", "")) != "":
		# 開いている間に同期がコピーと拡張子を付けていたら (VehicleSync._adopt_picked)、古い場所で上書きしない
		var disk: Dictionary = load_record(String(r.get("id", ""))).get("model", {})
		if disk.get("sha256", "") == m["sha256"] and String(disk.get("ext", "")) != "":
			r["model"] = disk
	r["rev"] = int(r.get("rev", 0)) + 1
	r["updated"] = int(Time.get_unix_time_from_system())
	return write_raw(r)


## そのまま書く (同期で受け取った記録など。rev / updated は変えない)
static func write_raw(r: Dictionary) -> bool:
	DirAccess.make_dir_recursive_absolute(_dir())
	var path := _dir() + "/" + String(r["id"]) + ".json"
	var tmp := path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(r, "\t"))
	f.close()
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	return DirAccess.rename_absolute(tmp, path) == OK


## 消す。同期のために「消した」という記録 (deleted) だけ残す
static func delete_record(id: String) -> void:
	var r := load_record(id)
	if not r.is_empty():
		r["deleted"] = true
		r["model"] = {}
		r["ship"] = {}
		save_record(r)
	_gc_models()


## 同期で受け取ったモデルを置く場所
static func model_copy_path(m: Dictionary) -> String:
	return "%s/%s.%s" % [_model_dir(), m.get("sha256", ""), m.get("ext", "")]


## モデルの中身を記録用に覚える。path か bytes のどちらか。1 ファイルで完結するものはコピーを持つ。
static func store_model(name: String, path: String, bytes: PackedByteArray) -> Dictionary:
	var ext := name.get_extension().to_lower()
	var hash := ""
	if not bytes.is_empty():
		var h := HashingContext.new()
		h.start(HashingContext.HASH_SHA256)
		h.update(bytes)
		hash = h.finish().hex_encode()
	elif path != "":
		hash = FileAccess.get_sha256(path)
	var m := {"name": name, "ext": ext, "sha256": hash, "path": path}
	if hash == "":
		return m
	var copy := "%s/%s.%s" % [_model_dir(), hash, ext]
	if FileAccess.file_exists(copy):
		m["copy"] = copy
	elif ext in SELF_CONTAINED or path == "":
		DirAccess.make_dir_recursive_absolute(_model_dir())
		var ok := false
		if not bytes.is_empty():
			var f := FileAccess.open(copy, FileAccess.WRITE)
			if f:
				f.store_buffer(bytes)
				f.close()
				ok = true
		else:
			ok = DirAccess.copy_absolute(path, copy) == OK
		if ok:
			m["copy"] = copy
	return m


## 記録のモデルを開ける場所 (ライブラリのコピー > 元の場所)。無ければ ""。
static func model_path(m: Dictionary) -> String:
	for k in ["copy", "path"]:
		var p := String(m.get(k, ""))
		if p != "" and FileAccess.file_exists(p):
			return p
	return ""


## どの記録からも使われなくなったモデルのコピーを消す
static func _gc_models() -> void:
	var used := {}
	for r in list():
		used[String(r.get("model", {}).get("sha256", ""))] = true
		var b = r.get("before_swap")  # 差し替える前のモデル (戻せるように残す)
		if b is Dictionary:
			used[String(b.get("model", {}).get("sha256", ""))] = true
	var d := DirAccess.open(_model_dir())
	if d == null:
		return
	for f in d.get_files():
		if not used.has(f.get_basename()):
			DirAccess.remove_absolute(_model_dir() + "/" + f)
