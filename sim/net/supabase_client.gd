class_name SupabaseClient
extends Node
## Supabase (無料枠) との通信。ログイン (メールとパスワード) と、REST / Storage の呼び出しだけ。
## 同期 (VehicleSync) と、将来のマルチプレイ (同じプロジェクトの Realtime) の土台。
## Windows でセキュリティソフトが HTTPS を検査していて Godot の通信が通らないときは curl.exe で送り直す。

## アプリに組み込む接続先 (空なら画面で入れたものを使う)。anon / publishable キーは公開してよい鍵
## (データは行ごとの権限 RLS で本人のものだけ読める)。
const BUILTIN_URL := "https://gfglrgqbuqomnombqula.supabase.co"
const BUILTIN_KEY := "sb_publishable_q5dom-zgbTPSdC3XzuJW2g_I2WJEpVT"
const SETTINGS := "user://settings.cfg"

var url := ""
var key := ""
var access_token := ""
var refresh_token := ""
var user_id := ""
var email := ""
var _expires := 0.0
## 最後に繋がらなかった理由 (画面に出す)
var last_error := ""


## テストや道具のスクリプト (godot -s ...) で動いているか、テスト用の保存場所を使っているか。
## このときは保存してあるログインを使わず、覚えもせず、同期先への書き込みを全部断る。
## (テストの片付けで、本物のアカウントの乗り物を消してしまったことがある)
static func read_only() -> bool:
	if VehicleLibrary.dir_override != "":
		return true
	var loop := Engine.get_main_loop()
	return loop != null and loop.get_script() != null


func _init() -> void:
	var cf := ConfigFile.new()
	cf.load(SETTINGS)
	url = String(cf.get_value("sync", "url", BUILTIN_URL)).strip_edges().trim_suffix("/")
	key = String(cf.get_value("sync", "key", BUILTIN_KEY)).strip_edges()
	if BUILTIN_URL != "":
		url = BUILTIN_URL  # 組み込みの接続先を使う (前の版で空のまま保存されていても)
		key = BUILTIN_KEY
	if not read_only():
		refresh_token = cf.get_value("sync", "refresh_token", "")
	email = cf.get_value("sync", "email", "")


func configured() -> bool:
	return url.begins_with("https://") and key != ""


func logged_in() -> bool:
	return refresh_token != ""


func save_settings() -> void:
	if read_only():
		return
	var cf := ConfigFile.new()
	cf.load(SETTINGS)
	cf.set_value("sync", "url", url)
	cf.set_value("sync", "key", key)
	cf.set_value("sync", "refresh_token", refresh_token)
	cf.set_value("sync", "email", email)
	cf.save(SETTINGS)


## 戻り値 {code, body (PackedByteArray), json (解析できたとき)}。code 0 = 繋がらなかった
func request(method: String, path: String, body := PackedByteArray(), headers := {}, auth := true) -> Dictionary:
	if method != "GET" and not path.begins_with("/auth/") and read_only():
		last_error = "テスト中は同期先に書き込みません"
		return {"code": 0, "body": PackedByteArray(), "json": null, "why": last_error}
	if auth and access_token != "" and Time.get_unix_time_from_system() > _expires - 60.0:
		await _refresh()
	var h := {"apikey": key, "Authorization": "Bearer " + (access_token if auth and access_token != "" else key)}
	if not headers.has("Content-Type"):
		h["Content-Type"] = "application/json"
	h.merge(headers, true)
	var lines := PackedStringArray()
	for k in h:
		lines.append("%s: %s" % [k, h[k]])
	return await _send(method, url + path, lines, body)


## Supabase の外の、期限つきの URL (モデルを置く Backblaze B2) と送り受けする。ログインの鍵は付けない
func request_url(method: String, full: String, body := PackedByteArray()) -> Dictionary:
	if method != "GET" and read_only():
		last_error = "テスト中は同期先に書き込みません"
		return {"code": 0, "body": PackedByteArray(), "json": null, "why": last_error}
	return await _send(method, full, PackedStringArray(["Content-Type: application/octet-stream"] if method != "GET" else []), body)


func _send(method: String, full: String, lines: PackedStringArray, body: PackedByteArray) -> Dictionary:
	var r := await _godot_request(method, full, lines, body)
	if r["code"] == 0:  # 一度だけ待って送り直す (通信の切り替わりなど)
		await get_tree().create_timer(1.0, true).timeout
		r = await _godot_request(method, full, lines, body)
	if r["code"] == 0 and OS.has_feature("windows"):
		r = await _curl_request(method, full, lines, body)
	var v = JSON.parse_string(r["body"].get_string_from_utf8()) if r["body"].size() < 4000000 else null
	r["json"] = v
	return r


func _godot_request(method: String, full: String, lines: PackedStringArray, body: PackedByteArray) -> Dictionary:
	var req := HTTPRequest.new()
	req.timeout = 600.0
	# Web: ブラウザがもう gzip を戻しているのに Godot がもう一度戻そうとして失敗する
	# (中身が大きく、Supabase が縮めて返したときだけ = 小さい応答だけだった最初は通っていた)
	req.accept_gzip = not OS.has_feature("web")
	add_child(req)
	Updater._use_bundled_ca(req)
	var m: int = {"GET": HTTPClient.METHOD_GET, "POST": HTTPClient.METHOD_POST, "PATCH": HTTPClient.METHOD_PATCH,
		"DELETE": HTTPClient.METHOD_DELETE, "PUT": HTTPClient.METHOD_PUT}[method]
	var err := req.request_raw(full, lines, m, body)
	var out := {"code": 0, "body": PackedByteArray(), "why": "要求を作れません (%s)" % error_string(err)}
	if err == OK:
		var res: Array = await req.request_completed
		if res[0] == HTTPRequest.RESULT_SUCCESS:
			out = {"code": res[1], "body": res[3]}
		else:
			out["why"] = "通信の結果 %d" % res[0]  # HTTPRequest.Result (2 接続できない, 3 証明書, 4 名前解決, 13 時間切れ など)
	last_error = out.get("why", "")
	req.queue_free()
	return out


## Windows の curl.exe (OS の証明書を使う) で送る。止まらないよう別スレッドで。
func _curl_request(method: String, full: String, lines: PackedStringArray, body: PackedByteArray) -> Dictionary:
	var dir := OS.get_user_data_dir()
	var tag := "%d" % Time.get_ticks_usec()
	var inp := dir.path_join("sync_in_" + tag)
	var outp := dir.path_join("sync_out_" + tag)
	var args := PackedStringArray(["-sS", "--max-time", "600", "-X", method, "-o", outp, "-w", "%{http_code}"])
	for l in lines:
		args.append_array(["-H", l])
	if not body.is_empty():
		var f := FileAccess.open(inp, FileAccess.WRITE)
		f.store_buffer(body)
		f.close()
		args.append_array(["--data-binary", "@" + inp])
	args.append(full)
	var th := Thread.new()
	var done := [false, ""]
	th.start(func():
		var o := []
		OS.execute("curl.exe", args, o)
		done[1] = "".join(o)
		done[0] = true)
	while not done[0]:
		await get_tree().process_frame
	th.wait_to_finish()
	var code := String(done[1]).strip_edges().right(3).to_int()
	var res := {"code": code, "body": FileAccess.get_file_as_bytes(outp)}
	DirAccess.remove_absolute(inp)
	DirAccess.remove_absolute(outp)
	return res


func _json(d) -> PackedByteArray:
	return JSON.stringify(d).to_utf8_buffer()


## メールとパスワードでログイン (sign_up = true なら新規登録)。失敗したらエラーの文、成功で ""
func login(mail: String, password: String, sign_up := false) -> String:
	var path := "/auth/v1/signup" if sign_up else "/auth/v1/token?grant_type=password"
	var r := await request("POST", path, _json({"email": mail, "password": password}), {}, false)
	if r["code"] == 0:
		return "Supabase に繋がりません (URL を確かめてください)"
	if r["code"] >= 300 or not (r["json"] is Dictionary):
		var j = r["json"]
		return "失敗しました (%d): %s" % [r["code"], (j.get("msg", j.get("error_description", j.get("message", ""))) if j is Dictionary else "")]
	if not r["json"].has("access_token"):
		return "確認のメールを送りました。メールのリンクを開いてから、ログインしてください。"
	email = mail
	_take_session(r["json"])
	return ""


func logout() -> void:
	access_token = ""
	refresh_token = ""
	user_id = ""
	save_settings()


func _take_session(j: Dictionary) -> void:
	access_token = j.get("access_token", "")
	refresh_token = j.get("refresh_token", refresh_token)
	_expires = Time.get_unix_time_from_system() + float(j.get("expires_in", 3600))
	user_id = j.get("user", {}).get("id", user_id)
	save_settings()


## 保存してあるログイン (refresh_token) から使える鍵を取り直す。成功で true
func _refresh() -> bool:
	if refresh_token == "":
		return false
	access_token = ""
	var r := await request("POST", "/auth/v1/token?grant_type=refresh_token", _json({"refresh_token": refresh_token}), {}, false)
	if r["code"] == 200 and r["json"] is Dictionary and r["json"].has("access_token"):
		_take_session(r["json"])
		return true
	if r["code"] >= 400 and r["code"] < 500:
		logout()  # ログインが切れた
	return false


func ensure_session() -> bool:
	if access_token != "" and Time.get_unix_time_from_system() < _expires - 60.0:
		return true
	return await _refresh()
