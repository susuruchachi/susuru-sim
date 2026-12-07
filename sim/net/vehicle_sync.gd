class_name VehicleSync
extends Node
## 保存した乗り物を Supabase と同期する。記録ごとに updated (と rev) が新しい方を残す。
## モデルの本体は Storage の models/<ユーザー>/<sha256>.<拡張子> に 1 つ (無料枠は 1 ファイル 50 MB まで)。
## テーブルと権限の作り方は supabase/setup.sql。

signal status_changed(text: String)
signal library_changed

const UPLOADED := "user://vehicles/uploaded.cfg"
const MAX_UPLOAD := 50 * 1024 * 1024

var client: SupabaseClient
var busy := false
var _again := false


func _ready() -> void:
	client = SupabaseClient.new()
	add_child(client)


func _say(t: String) -> void:
	status_changed.emit(t)


static func _newer(a: Dictionary, b: Dictionary) -> bool:
	return [int(a.get("updated", 0)), int(a.get("rev", 0))] > [int(b.get("updated", 0)), int(b.get("rev", 0))]


func sync() -> void:
	if busy:
		_again = true
		return
	if not client.configured() or not client.logged_in():
		return
	busy = true
	await _sync_once()
	busy = false
	if _again:
		_again = false
		sync()


func _sync_once() -> void:
	_say("同期中…")
	if not await client.ensure_session():
		_say("ログインし直してください" if not client.logged_in() else "Supabase に繋がりません (あとで同期します)")
		return
	var r := await client.request("GET", "/rest/v1/vehicles?select=id,rev,updated")
	if r["code"] != 200 or not (r["json"] is Array):
		_say("同期できませんでした (%d)。supabase/setup.sql を実行したか確かめてください" % r["code"])
		return
	var remote := {}
	for row in r["json"]:
		remote[row["id"]] = row
	var local := {}
	for rec in VehicleLibrary.list(true):
		local[rec["id"]] = rec
	# 送る
	var up := []
	for id in local:
		var rec: Dictionary = local[id]
		if not remote.has(id) or _newer(rec, remote[id]):
			if not rec.get("deleted", false) and not await _upload_model(rec.get("model", {})):
				_say("モデル %s を送れませんでした (50 MB より大きいか、通信の失敗)。設定だけ同期します" % rec.get("model", {}).get("name", ""))
			up.append({"id": id, "name": rec.get("name", ""), "kind": rec.get("kind", ""), "rev": rec.get("rev", 0),
				"updated": rec.get("updated", 0), "deleted": rec.get("deleted", false), "data": rec})
	if not up.is_empty():
		var w := await client.request("POST", "/rest/v1/vehicles", JSON.stringify(up).to_utf8_buffer(),
			{"Prefer": "resolution=merge-duplicates,return=minimal"})
		if w["code"] >= 300:
			_say("送れませんでした (%d)" % w["code"])
			return
	# 受け取る
	var want := []
	for id in remote:
		if not local.has(id) or _newer(remote[id], local[id]):
			want.append(id)
	var changed := false
	if not want.is_empty():
		var g := await client.request("GET", "/rest/v1/vehicles?select=data&id=in.(%s)" % ",".join(want))
		if g["code"] == 200 and g["json"] is Array:
			for row in g["json"]:
				if row.get("data") is Dictionary:
					VehicleLibrary.write_raw(row["data"])
					changed = true
	if changed:
		library_changed.emit()
	_say("同期しました（送信 %d・受信 %d）" % [up.size(), want.size()])


func _model_object(m: Dictionary) -> String:
	return "%s/%s.%s" % [client.user_id, m.get("sha256", ""), m.get("ext", "")]


func _upload_model(m: Dictionary) -> bool:
	var sha := String(m.get("sha256", ""))
	if sha == "":
		return true
	var cf := ConfigFile.new()
	cf.load(UPLOADED)
	if cf.get_value(client.user_id, sha, false):
		return true
	var p := String(m.get("copy", ""))
	if p == "" or not FileAccess.file_exists(p):
		return false  # 画像を別に持つ OBJ など: このデバイスにしか無い
	var bytes := FileAccess.get_file_as_bytes(p)
	if bytes.size() > MAX_UPLOAD:
		return false
	_say("モデル %s を送っています (%.1f MB)…" % [m.get("name", ""), bytes.size() / 1048576.0])
	var r := await client.request("POST", "/storage/v1/object/models/" + _model_object(m), bytes,
		{"Content-Type": "application/octet-stream", "x-upsert": "true"})
	if r["code"] >= 300:
		return false
	cf.set_value(client.user_id, sha, true)
	cf.save(UPLOADED)
	return true


## このデバイスに無いモデルを Storage から受け取る。置いた場所、失敗なら ""
func download_model(m: Dictionary) -> String:
	if not client.configured() or not await client.ensure_session() or String(m.get("sha256", "")) == "":
		return ""
	_say("モデル %s を受け取っています…" % m.get("name", ""))
	var r := await client.request("GET", "/storage/v1/object/authenticated/models/" + _model_object(m))
	if r["code"] != 200:
		_say("モデルを受け取れませんでした (%d)" % r["code"])
		return ""
	var dst := VehicleLibrary.model_copy_path(m)
	DirAccess.make_dir_recursive_absolute(dst.get_base_dir())
	var f := FileAccess.open(dst, FileAccess.WRITE)
	f.store_buffer(r["body"])
	f.close()
	_say("")
	return dst
