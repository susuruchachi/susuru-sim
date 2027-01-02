class_name VehicleSync
extends Node
## 保存した乗り物を Supabase と同期する。記録ごとに updated (と rev) が新しい方を残す。
## モデルの本体は Storage の models/<ユーザー>/<sha256>.<拡張子> に 1 つ (無料枠は 1 ファイル 50 MB まで)。
## 縮めても 50 MB を超えるモデルは <sha256>.<拡張子>.zst.p0, .p1 … に分けて置き、最後に目次 .zst.parts を置く。
## 置き場所は、Edge Function model-store が使えるアカウントなら Backblaze B2 (10 GB まで無料)、
## 使えなければ今までどおり Supabase の Storage (1 GB)。読むときは B2 に無ければ Storage も見る。
## テーブルと権限の作り方は supabase/setup.sql、B2 の設定は supabase/README.md。

signal status_changed(text: String)
signal library_changed

const UPLOADED := "user://vehicles/uploaded.cfg"
const MAX_UPLOAD := 50 * 1024 * 1024
const PART := 24 * 1024 * 1024

var client: SupabaseClient
var busy := false
var _again := false
var _max_upload := MAX_UPLOAD
var _part := PART
## 起動してから送ろうとしたモデル (送れなかったものを同期のたびに縮め直さない)
var _tried := {}
## 今回の同期で送れなかったモデルの理由 (最後の「同期しました」で消えないように残す)
var _failed := ""
## 最後にモデルを受け取れなかった理由 (画面に出す)
var why := ""
## B2 を使えるか (-1 = まだ分からない)。使えないと分かったら起動し直すまで聞かない
var _b2 := -1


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
	_failed = ""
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
	await _adopt_picked()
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
	await _upload_missing()
	_say("同期しました（送信 %d・受信 %d）%s" % [up.size(), want.size(), "\n" + _failed if _failed != "" else ""])


## 前の版が Android で選んだファイルの場所だけを覚えた記録を直す (拡張子が無く、コピーも無いので同期されない)。
## 元のファイルがまだ読めて、中身も同じなら、コピーを作って名前に拡張子を付ける
func _adopt_picked() -> void:
	for rec in VehicleLibrary.list():
		var m: Dictionary = rec.get("model", {})
		var p := String(m.get("path", ""))
		if String(m.get("ext", "")) != "" or String(m.get("copy", "")) != "" or String(m.get("sha256", "")) == "" \
				or p == "" or _tried.has(p) or not FileAccess.file_exists(p):
			continue
		_tried[p] = true
		var nm := ModelPanel._android_name(p)
		var made: Dictionary = await threaded(func():
			var bytes := FileAccess.get_file_as_bytes(p)
			return {} if bytes.is_empty() else VehicleLibrary.store_model(ModelPanel.picked_name(nm, p, bytes), "", bytes))
		var now := VehicleLibrary.load_record(rec["id"])  # 待っている間の変更も残す
		if made.get("sha256", "") == m["sha256"] and made.has("copy") and now.get("model", {}).get("sha256", "") == m["sha256"]:
			now["model"] = made
			VehicleLibrary.save_record(now)


## 設定は同期できたのにモデルが Storage に無いもの (前の版で大きすぎた、途中で通信が切れた など) を送る
func _upload_missing() -> void:
	var cf := ConfigFile.new()
	cf.load(UPLOADED)
	var todo := {}
	for rec in VehicleLibrary.list():
		var m: Dictionary = rec.get("model", {})
		var sha := String(m.get("sha256", ""))
		var p := String(m.get("copy", ""))
		if sha != "" and not _tried.has(sha) and not cf.get_value(client.user_id, sha + ".zst", false) and p != "" and FileAccess.file_exists(p):
			todo[sha] = m
	if todo.is_empty():
		return
	# ほかのデバイスが送ったものは送り直さない (B2 と Storage のどちらにあってもよい)
	var s := await _store("GET", "list")
	if s["code"] != 200 and _b2 != 0:
		return
	var r := await client.request("POST", "/storage/v1/object/list/models",
		JSON.stringify({"prefix": client.user_id, "limit": 1000}).to_utf8_buffer())
	if r["code"] != 200 or not (r["json"] is Array):
		return
	var have := {}
	for o in r["json"]:
		have[String(o.get("name", ""))] = true
	if s["code"] == 200:
		for o in s["json"].get("files", []):
			have[String(o.get("name", ""))] = true
	for sha in todo:
		var nm := _model_object(todo[sha]).get_file()
		if have.has(nm) or have.has(nm + ".parts"):
			_mark_uploaded(sha)
		else:
			await _upload_model(todo[sha])


func _mark_uploaded(sha: String) -> void:
	var cf := ConfigFile.new()
	cf.load(UPLOADED)
	cf.set_value(client.user_id, sha + ".zst", true)
	cf.save(UPLOADED)


func _fail(t: String) -> bool:
	_failed = t
	_say(t)
	return false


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
	if p != "" and not FileAccess.file_exists(p):
		return true  # ほかのデバイスから設定だけ届いた乗り物: 本体を持っているデバイスが送る
	if p == "":
		return _fail("モデル %s は画像が別ファイルの形式なので送れません (zip か glb にまとめると送れます)" % m.get("name", ""))  # 画像を別に持つ OBJ など: このデバイスにしか無い
	_tried[sha] = true
	var raw_mb := FileAccess.get_size(p) / 1048576.0
	_say("モデル %s を縮めています (%.1f MB)…" % [m.get("name", ""), raw_mb])
	# 読む・縮めるのは別スレッドで (画面が止まるとスマホは「応答なし」で落とす)。元の中身はすぐ捨てる
	var bytes: PackedByteArray = await threaded(func(): return pack(FileAccess.get_file_as_bytes(p)))
	var total := bytes.size()
	var obj := _model_object(m)
	var parts := 1 if total <= _max_upload else ceili(float(total) / _part)
	for i in parts:
		_say("モデル %s を送っています (%.1f → %.1f MB)%s…" % [m.get("name", ""), raw_mb, total / 1048576.0,
			" %d / %d" % [i + 1, parts] if parts > 1 else ""])
		var r := await _put(obj, bytes) if parts == 1 else await _put("%s.p%d" % [obj, i], bytes.slice(i * _part, mini((i + 1) * _part, total)))
		if r["code"] >= 300 or r["code"] == 0:
			return _send_error(m, r)
	if parts > 1:  # 目次は最後: これがあれば全部そろっている
		var r := await _put(obj + ".parts", JSON.stringify({"parts": parts, "size": total}).to_utf8_buffer())
		if r["code"] >= 300 or r["code"] == 0:
			return _send_error(m, r)
	_mark_uploaded(sha)
	return true


func _send_error(m: Dictionary, r: Dictionary) -> bool:
	if r["code"] == 0:
		_tried.erase(String(m.get("sha256", "")))  # 通信が切れただけ: 次の同期でまた送る
	return _fail("モデル %s を送れませんでした (%d) %s" % [m.get("name", ""), r["code"], _err(r)])


## B2 の受付 (Edge Function) に聞く。4xx = 用意されていない・このアカウントでは使えない → Storage を使う
func _store(method: String, op: String, obj := "") -> Dictionary:
	if _b2 == 0:
		return {"code": 404, "body": PackedByteArray(), "json": null}
	var r := await client.request(method, "/functions/v1/model-store?op=" + op + ("&name=" + obj.get_file() if obj != "" else ""))
	if r["code"] == 200 and not (r["json"] is Dictionary):
		r["code"] = 502
	if r["code"] == 200:
		_b2 = 1
	elif r["code"] >= 400 and r["code"] < 500 and _b2 < 0:
		_b2 = 0
	return r


func _put(obj: String, bytes: PackedByteArray) -> Dictionary:
	var r := {}
	for i in 3:  # B2 は混んでいると 5xx を返すことがある: URL を取り直して送り直す
		r = await _store("POST", "put", obj)
		if _b2 == 0:
			return await client.request("POST", "/storage/v1/object/models/" + obj, bytes,
				{"Content-Type": "application/octet-stream", "x-upsert": "true"})
		if r["code"] == 200:
			r = await client.request_url("PUT", String(r["json"].get("url", "")), bytes)
			if r["code"] == 403:
				r["json"] = {"message": "Backblaze B2 の無料枠 (容量か 1 日の量) に達したかもしれません"}
		if r["code"] < 500:
			break
	return r


func _get_object(obj: String) -> Dictionary:
	var r := await _store("GET", "get", obj)
	if r["code"] == 200:
		r = await client.request_url("GET", String(r["json"].get("url", "")))
		if r["code"] == 200:
			return r
	var g := await client.request("GET", "/storage/v1/object/authenticated/models/" + obj)
	# どちらからも取れないとき、B2 に繋がらなかっただけなら「無い」とは言わない
	return r if g["code"] != 200 and _b2 != 0 and (r["code"] == 0 or r["code"] >= 500) else g


## 分けて置いたモデルを集めてつなぐ。code 200 なら body は縮めたままの全体
func _get_parts(m: Dictionary) -> Dictionary:
	var obj := _model_object(m)
	var r := await _get_object(obj + ".parts")
	if r["code"] != 200 or not (r["json"] is Dictionary):
		return r
	var n := int(r["json"].get("parts", 0))
	var size := int(r["json"].get("size", 0))
	var all := PackedByteArray()
	for i in n:
		_say("モデル %s を受け取っています… %d / %d" % [m.get("name", ""), i + 1, n])
		var g := await _get_object("%s.p%d" % [obj, i])
		if g["code"] != 200:
			return g
		all.append_array(g["body"])
	return {"code": 200 if all.size() == size else 0, "body": all, "json": null}


## このデバイスに無いモデルを Storage から受け取る。置いた場所、失敗なら ""
func download_model(m: Dictionary) -> String:
	why = ""
	if String(m.get("sha256", "")) == "":
		return ""
	if String(m.get("ext", "")) == "":
		why = "登録したデバイスにしか無いモデルです。登録したデバイスでアプリを最新にして開くと、同期されます。"
		return ""
	if not client.configured() or not await client.ensure_session():
		why = "同期にログインしていないので、モデルを受け取れません。" if not client.logged_in() else "同期先に繋がりません (%s)" % client.last_error
		return ""
	_say("モデル %s を受け取っています…" % m.get("name", ""))
	var r := await _get_object(_model_object(m))
	if r["code"] != 200 and r["code"] != 0:
		var g := await _get_parts(m)
		if g["code"] == 200 or g["code"] == 0:
			r = g
	var body: PackedByteArray = r["body"]
	r["body"] = PackedByteArray()
	if r["code"] == 200:
		_say("モデル %s を戻しています…" % m.get("name", ""))
		body = await threaded(func(): return unpack(body))
		if not body.is_empty():
			_mark_uploaded(String(m["sha256"]))  # もう Storage にある: このデバイスから送り直さない
	else:
		r = await _get_object(_model_object(m, false))
		body = r["body"]
	if r["code"] != 200 or body.is_empty():
		why = "モデルを受け取れませんでした (%d) %s" % [r["code"], _err(r)]
		_say(why)
		return ""
	var dst := VehicleLibrary.model_copy_path(m)
	DirAccess.make_dir_recursive_absolute(dst.get_base_dir())
	await threaded(func():
		var f := FileAccess.open(dst, FileAccess.WRITE)
		f.store_buffer(body)
		f.close())
	_say("")
	return dst
