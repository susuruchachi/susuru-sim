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
	if SupabaseClient.read_only():
		return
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
		_say("ログインし直してください" if not client.logged_in() else "Supabase に繋がりません (%s)" % client.last_error)
		return
	var r := await client.request("GET", "/rest/v1/vehicles?select=id,rev,updated")
	if r["code"] != 200 or not (r["json"] is Array):
		if r["code"] == 0:
			_say("Supabase に繋がりませんでした (%s)" % client.last_error)
		else:
			_say("同期できませんでした (%d) %s" % [r["code"], _err(r)])
		return
	var remote := {}
	for row in r["json"]:
		remote[row["id"]] = row
	var local := {}
	for rec in VehicleLibrary.list(true):
		local[rec["id"]] = rec
	# 受け取る
	var want := []
	for id in remote:
		if not local.has(id) or _newer(remote[id], local[id]):
			want.append(id)
	var changed := false
	if not want.is_empty():
		var g := await client.request("GET", "/rest/v1/vehicles?select=data&id=in.(%s)" % ",".join(want))
		if g["code"] != 200:
			_say("受け取れませんでした (%d) %s" % [g["code"], _err(g)])
		if g["code"] == 200 and g["json"] is Array:
			for row in g["json"]:
				if row.get("data") is Dictionary:
					VehicleLibrary.write_raw(row["data"])
					changed = true
	if changed:
		library_changed.emit()
	# 送る
	var up := []
	for id in local:
		var rec: Dictionary = local[id]
		if not remote.has(id) or _newer(rec, remote[id]):
			if not rec.get("deleted", false):
				await _upload_model(rec.get("model", {}))  # 送れなくても設定だけは同期する
			# JSON から読んだ数は 2.0 のような小数になる。整数の列には整数で送らないと 400 になる
			up.append({"id": id, "name": rec.get("name", ""), "kind": rec.get("kind", ""), "rev": int(rec.get("rev", 0)),
				"updated": int(rec.get("updated", 0)), "deleted": rec.get("deleted", false), "data": rec})
	if not up.is_empty():
		var w := await client.request("POST", "/rest/v1/vehicles", JSON.stringify(up).to_utf8_buffer(),
			{"Prefer": "resolution=merge-duplicates,return=minimal"})
		if w["code"] >= 300:
			_say("送れませんでした (%d) %s" % [w["code"], _err(w)])
			return
	_say("同期しました（送信 %d・受信 %d）" % [up.size(), want.size()])


## zstd で縮める。先頭 8 バイトに元の大きさ (Godot の zstd は大きさが分からないと戻せない)
static func pack(raw: PackedByteArray) -> PackedByteArray:
	var head := PackedByteArray()
	head.resize(8)
	head.encode_u64(0, raw.size())
	return head + raw.compress(FileAccess.COMPRESSION_ZSTD)


static func unpack(b: PackedByteArray) -> PackedByteArray:
	if b.size() < 8:
		return PackedByteArray()
	return b.slice(8).decompress(b.decode_u64(0), FileAccess.COMPRESSION_ZSTD)


## 重い処理を別スレッドで動かし、終わるまで画面を止めずに待つ
func threaded(c: Callable) -> Variant:
	var out := [null, false]
	var id := WorkerThreadPool.add_task(func():
		out[0] = c.call()
		out[1] = true, false, "同期の重い処理")
	while not out[1]:
		await get_tree().process_frame
	WorkerThreadPool.wait_for_task_completion(id)
	return out[0]


static func _err(r: Dictionary) -> String:
	var j = r.get("json")
	return String(j.get("message", j.get("error", ""))) if j is Dictionary else ""


## Storage の名前。zstd で縮めて送るので .zst をつける (古い版が縮めずに送ったものは .zst なし)
func _model_object(m: Dictionary, packed := true) -> String:
	return "%s/%s.%s%s" % [client.user_id, m.get("sha256", ""), m.get("ext", "bin"), ".zst" if packed else ""]


func _upload_model(m: Dictionary) -> bool:
	var sha := String(m.get("sha256", ""))
	if sha == "":
		return true
	var cf := ConfigFile.new()
	cf.load(UPLOADED)
	if cf.get_value(client.user_id, sha + ".zst", false):
		return true
	var p := String(m.get("copy", ""))
	if p == "" or not FileAccess.file_exists(p):
		_say("モデル %s は画像が別ファイルの形式なので送れません (zip か glb にまとめると送れます)" % m.get("name", ""))
		return false  # 画像を別に持つ OBJ など: このデバイスにしか無い
	var raw_mb := FileAccess.get_size(p) / 1048576.0
	_say("モデル %s を縮めています (%.1f MB)…" % [m.get("name", ""), raw_mb])
	# 読む・縮めるのは別スレッドで (画面が止まるとスマホは「応答なし」で落とす)。元の中身はすぐ捨てる
	var bytes: PackedByteArray = await threaded(func(): return pack(FileAccess.get_file_as_bytes(p)))
	if bytes.size() > MAX_UPLOAD:
		_say("モデル %s は縮めても %.0f MB あり、無料枠の 50 MB を超えるので送れません" % [m.get("name", ""), bytes.size() / 1048576.0])
		return false
	_say("モデル %s を送っています (%.1f → %.1f MB)…" % [m.get("name", ""), raw_mb, bytes.size() / 1048576.0])
	var r := await client.request("POST", "/storage/v1/object/models/" + _model_object(m), bytes,
		{"Content-Type": "application/octet-stream", "x-upsert": "true"})
	if r["code"] >= 300:
		_say("モデルを送れませんでした (%d) %s" % [r["code"], _err(r)])
		return false
	cf.set_value(client.user_id, sha + ".zst", true)
	cf.save(UPLOADED)
	return true


## このデバイスに無いモデルを Storage から受け取る。置いた場所、失敗なら ""
func download_model(m: Dictionary) -> String:
	if not client.configured() or not await client.ensure_session() or String(m.get("sha256", "")) == "":
		return ""
	_say("モデル %s を受け取っています…" % m.get("name", ""))
	var r := await client.request("GET", "/storage/v1/object/authenticated/models/" + _model_object(m))
	var body: PackedByteArray = r["body"]
	r["body"] = PackedByteArray()
	if r["code"] == 200:
		_say("モデル %s を戻しています…" % m.get("name", ""))
		body = await threaded(func(): return unpack(body))
	else:
		r = await client.request("GET", "/storage/v1/object/authenticated/models/" + _model_object(m, false))
		body = r["body"]
	if r["code"] != 200 or body.is_empty():
		_say("モデルを受け取れませんでした (%d) %s" % [r["code"], _err(r)])
		return ""
	var dst := VehicleLibrary.model_copy_path(m)
	DirAccess.make_dir_recursive_absolute(dst.get_base_dir())
	await threaded(func():
		var f := FileAccess.open(dst, FileAccess.WRITE)
		f.store_buffer(body)
		f.close())
	_say("")
	return dst
