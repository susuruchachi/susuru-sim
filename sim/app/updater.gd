class_name Updater
extends CanvasLayer
## 新しい版が出ていないかを確かめて知らせる。
## CI が置く version-app.json / version-ios.json のビルド番号と、
## このアプリのビルド番号 (BuildInfo.BUILD) をくらべる。
##   Android: 「更新する」で新しい APK をダウンロード → 開くと上書きインストール
##   iPad / iPhone: 「更新する」で SideStore に新しい IPA を渡す (ソースの一覧の更新を待たない)。
##            SideStore がなければ案内のページを開く
##   Windows: 「更新する」で新しい zip をダウンロードして中の exe を取り出し、
##            アプリを閉じたあとに小さな PowerShell の手順で exe を入れ替えて起動し直す
## Web 版はページを開き直すだけで最新になるので確認しない。

const REPO := "susuruchachi/susuru-sim"
const BASE := "https://github.com/" + REPO + "/releases/download/latest/"
## まずこちら (GitHub Pages。転送なしで速い)、だめならリリースの方を見る
const PAGES_BASE := "https://susuruchachi.github.io/susuru-sim/"
const APK_URL := BASE + "susuru-sim.apk"
const WIN_ZIP_URL := BASE + "susuru-sim-win64.zip"
const WIN_EXE_NAME := "SusuruSim.exe"
## Windows は OS の証明書が古いと GitHub に繋がらないことがある (古いドライバ・更新の止まった PC)。
## Mozilla のルート証明書 (curl.se/ca/cacert.pem) を同梱して使う
const CA_BUNDLE := "res://assets/certs/ca-bundle.crt"
## iPad / iPhone の更新の案内 (ci/ios.html)
const IOS_PAGE := "https://susuruchachi.github.io/susuru-sim/ios.html"
const RELEASE_PAGE := "https://github.com/" + REPO + "/releases/tag/latest"
## アプリに戻ってきたときに確かめ直す間隔 [秒]
const RECHECK_SEC := 1800.0

## iOS: 「更新する」を押してからこの秒数のうちに裏に回ったら閉じる
const IOS_CLOSE_SEC := 60.0

var _http: HTTPRequest
## iOS で SideStore を呼んだ時刻 [秒] (呼んでいなければ負)
var _ios_handoff_at := -1.0
var _panel: PanelContainer
var _last_check := -1.0e9
var _dismissed_build := 0
var _urls: Array[String] = []
var _status: Label
var _bar: ProgressBar
var _downloading := false
var _dl: HTTPRequest
var _os_tried := false
## OS のコマンド (curl.exe) で取っているもの: プロセス番号・書き出し先・終わったら呼ぶ関数
var _os_pid := -1
var _os_out := ""
var _os_done: Callable
var _os_started := 0.0


static func should_check() -> bool:
	return BuildInfo.BUILD > 0 and (OS.has_feature("android") or OS.has_feature("ios") or OS.has_feature("windows"))


func _ready() -> void:
	layer = 10
	if not should_check():
		return
	_http = HTTPRequest.new()
	_http.timeout = 15.0
	_use_bundled_ca(_http)
	add_child(_http)
	_http.request_completed.connect(_on_response)
	get_tree().create_timer(3.0).timeout.connect(check)


func _notification(what: int) -> void:
	# iOS: SideStore が前に出てこのアプリが裏に回ったら閉じる (開いたままだと SideStore が上書きしきれない)。
	# 裏では描画のループが止まり get_tree().quit() が効かないので、プロセスごと終える。
	# 設定と保存済みの乗り物は変えるたびに書き込んであるので、ここで失うものはない
	if what == NOTIFICATION_APPLICATION_PAUSED and close_on_pause(_ios_handoff_at, Time.get_ticks_msec() / 1000.0):
		OS.kill(OS.get_process_id())
	if (what == NOTIFICATION_APPLICATION_RESUMED or what == NOTIFICATION_APPLICATION_FOCUS_IN) and _http \
			and Time.get_ticks_msec() / 1000.0 - _last_check > RECHECK_SEC:
		check()


func check() -> void:
	if _http == null or _http.get_http_client_status() != HTTPClient.STATUS_DISCONNECTED:
		return
	_last_check = Time.get_ticks_msec() / 1000.0
	_urls = [PAGES_BASE + version_file(), BASE + version_file()]
	_os_tried = false
	_request_next()


func _request_next() -> void:
	if _downloading:
		return
	if _urls.is_empty():
		# Windows: セキュリティソフト (Norton など) が HTTPS を検査して自分の証明書で掛け直していると、
		# Godot の通信では証明書を確かめられない。Windows の curl.exe (OS の証明書を使う) で取り直す
		if OS.has_feature("windows") and not _os_tried:
			_os_tried = true
			var out := _update_dir().path_join("version.json")
			DirAccess.remove_absolute(out)
			_os_fetch(PAGES_BASE + version_file() + "?t=%d" % Time.get_unix_time_from_system(), out, _on_os_version)
		return
	# 途中のキャッシュに古い version.json が残らないよう毎回ちがう URL にする
	var err := _http.request(_urls.pop_front() + "?t=%d" % Time.get_unix_time_from_system())
	if err != OK:
		_request_next()


func _on_response(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	var data = null
	if result == HTTPRequest.RESULT_SUCCESS and code == 200:
		data = JSON.parse_string(body.get_string_from_utf8())
	if typeof(data) != TYPE_DICTIONARY:
		_request_next.call_deferred()
		return
	var remote := int(data.get("build", 0))
	if remote > BuildInfo.BUILD and remote != _dismissed_build:
		_show(remote, str(data.get("message", "")))


func _show(remote: int, message: String) -> void:
	if _panel:
		_panel.queue_free()
	_panel = PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.04, 0.1, 0.16, 0.94)
	sb.border_color = Color(0.0, 1.0, 0.8)
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(8)
	sb.set_content_margin_all(16)
	_panel.add_theme_stylebox_override("panel", sb)
	_panel.anchor_left = 0.5
	_panel.anchor_right = 0.5
	_panel.anchor_top = 0.5
	_panel.anchor_bottom = 0.5
	_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	_panel.custom_minimum_size = Vector2(440, 0)
	add_child(_panel)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 10)
	_panel.add_child(vb)
	var title := Label.new()
	title.text = "新しい版があります（ビルド %d → %d）" % [BuildInfo.BUILD, remote]
	title.add_theme_font_size_override("font_size", 20)
	title.add_theme_color_override("font_color", Color(0.0, 1.0, 0.8))
	vb.add_child(title)
	var body := Label.new()
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.custom_minimum_size = Vector2(420, 0)
	body.add_theme_font_size_override("font_size", 15)
	var how := ""
	if OS.has_feature("android"):
		how = "「更新する」でダウンロードが始まります。終わったら通知（またはダウンロード）から開いて「更新」を押すと、上書きで入ります。"
	elif OS.has_feature("windows"):
		how = "「更新する」で新しい版をダウンロードし、終わると自動で入れ替えて起動し直します（約 40 MB）。"
	else:
		how = "「更新する」で SideStore が開き、新しい版が上書きで入ります。SideStore がないときは案内のページが開きます。\nこのアプリは自動で閉じます。保存していない船があれば、先に「あとで」を押して保存してください。"
	body.text = ("変更: " + message + "\n\n" if message != "" else "") + how
	vb.add_child(body)
	_status = Label.new()
	_status.add_theme_font_size_override("font_size", 15)
	_status.add_theme_color_override("font_color", Color(1.0, 0.9, 0.6))
	_status.visible = false
	vb.add_child(_status)
	_bar = ProgressBar.new()
	_bar.custom_minimum_size = Vector2(0, 18)
	_bar.visible = false
	vb.add_child(_bar)

	var hb := HBoxContainer.new()
	hb.alignment = BoxContainer.ALIGNMENT_END
	hb.add_theme_constant_override("separation", 12)
	vb.add_child(hb)
	var later := _button("あとで")
	later.pressed.connect(func():
		_dismissed_build = remote
		_panel.queue_free()
		_panel = null)
	hb.add_child(later)
	var can_update := OS.has_feature("android") or OS.has_feature("ios") or (OS.has_feature("windows") and _win_can_replace())
	var go := _button("更新する" if can_update else "ダウンロードページを開く")
	var close := _button("アプリを閉じる")
	go.pressed.connect(func():
		if OS.has_feature("windows") and can_update:
			later.disabled = true
			go.disabled = true
			_win_download()
			return
		if OS.has_feature("ios"):
			_ios_handoff_at = Time.get_ticks_msec() / 1000.0
			if OS.shell_open(ios_install_url()) != OK:
				OS.shell_open(IOS_PAGE)
			# 画面分割などで裏に回らなかったときのために、手で閉じるボタンにしておく
			body.text = "SideStore が横に開いたときは、「アプリを閉じる」を押してから更新を進めてください。"
			go.visible = false
			close.visible = true
			return
		OS.shell_open(APK_URL if OS.has_feature("android") else RELEASE_PAGE)
		_dismissed_build = remote
		_panel.queue_free()
		_panel = null)
	hb.add_child(go)
	close.visible = false
	close.pressed.connect(func(): OS.kill(OS.get_process_id()))
	hb.add_child(close)


## SideStore に IPA のダウンロードとインストールを頼む URL。
## SideStore はファイル名をバンドル ID とみなして中身と照合するので、ファイル名は変えないこと
static func ios_install_url() -> String:
	return "sidestore://install?url=" + (BASE + "io.github.susuruchachi.susurusim.ipa").uri_encode()


## iPad / iPhone 版はほかの版より遅れて公開されるので、最新のビルド番号を別に見る
static func version_file() -> String:
	return "version-ios.json" if OS.has_feature("ios") else "version-app.json"


static func close_on_pause(handoff_at: float, now: float) -> bool:
	return handoff_at >= 0.0 and now - handoff_at < IOS_CLOSE_SEC


func _button(text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(150, 48)
	b.add_theme_font_size_override("font_size", 17)
	return b


# ---------------------------------------------------------------- Windows

static func _use_bundled_ca(req: HTTPRequest) -> void:
	if not OS.has_feature("windows") or not ResourceLoader.exists(CA_BUNDLE):
		return
	var ca := load(CA_BUNDLE) as X509Certificate
	if ca:
		req.set_tls_options(TLSOptions.client(ca))


## 置き場所の exe を入れ替えられるか (書き込めるフォルダに置いてあるか)
func _win_can_replace() -> bool:
	var exe := OS.get_executable_path()
	if not exe.get_file().to_lower().ends_with(".exe"):
		return false
	var probe := exe.get_base_dir().path_join(".susuru-update-test")
	var f := FileAccess.open(probe, FileAccess.WRITE)
	if f == null:
		return false
	f.close()
	DirAccess.remove_absolute(probe)
	return true


func _update_dir() -> String:
	var d := OS.get_user_data_dir().path_join("update")
	DirAccess.make_dir_recursive_absolute(d)
	return d


func _set_status(t: String) -> void:
	if _status:
		_status.text = t
		_status.visible = true


func _win_download() -> void:
	_downloading = true
	_dl = HTTPRequest.new()
	_dl.download_file = _update_dir().path_join("susuru-sim-win64.zip")
	_dl.timeout = 600.0
	_use_bundled_ca(_dl)
	add_child(_dl)
	_dl.request_completed.connect(_on_win_downloaded)
	var err := _dl.request(WIN_ZIP_URL + "?t=%d" % Time.get_unix_time_from_system())
	if err != OK:
		_win_fail("ダウンロードを始められませんでした (%d)" % err)
		return
	_set_status("ダウンロード中…")
	_bar.visible = true


func _process(_delta: float) -> void:
	if _os_pid > 0:
		_poll_os_fetch()
	if not _downloading or _dl == null or _bar == null:
		return
	var total := _dl.get_body_size()
	var got := _dl.get_downloaded_bytes()
	if total > 0:
		_bar.value = 100.0 * got / total
		_set_status("ダウンロード中… %.1f / %.1f MB" % [got / 1048576.0, total / 1048576.0])


func _on_win_downloaded(result: int, code: int, _h: PackedStringArray, _b: PackedByteArray) -> void:
	if result != HTTPRequest.RESULT_SUCCESS or code != 200:
		# 証明書の検査などで Godot の通信が通らないときは curl.exe で取り直す
		var zip := _dl.download_file
		_dl.queue_free()
		_dl = null
		DirAccess.remove_absolute(zip)
		_set_status("ダウンロード中…（Windows の通信で）")
		_os_fetch(WIN_ZIP_URL, zip, func(ok: bool):
			if ok:
				_extract_and_apply(zip)
			else:
				_win_fail("ダウンロードに失敗しました (%d / %d)" % [result, code]))
		return
	_extract_and_apply(_dl.download_file)


func _extract_and_apply(zip: String) -> void:
	_downloading = false
	_set_status("取り出し中…")
	_bar.value = 100.0
	# 画面に「取り出し中」を出してから重い処理をする
	await get_tree().process_frame
	await get_tree().process_frame
	var new_exe := _update_dir().path_join("SusuruSim.new.exe")
	var err := extract_exe(zip, new_exe)
	DirAccess.remove_absolute(zip)
	if err != "":
		_win_fail(err)
		return
	var script := _update_dir().path_join("apply-update.ps1")
	var f := FileAccess.open(script, FileAccess.WRITE)
	if f == null:
		_win_fail("更新の手順を書けませんでした")
		return
	f.store_string(APPLY_PS1)
	f.close()
	var exe := OS.get_executable_path()
	var pid := OS.create_process("powershell.exe", [
		"-NoProfile", "-ExecutionPolicy", "Bypass", "-WindowStyle", "Hidden", "-File", script,
		"-WaitPid", str(OS.get_process_id()), "-Src", new_exe, "-Dst", exe])
	if pid <= 0:
		_win_fail("更新の手順を始められませんでした")
		return
	_set_status("入れ替えて起動し直します…")
	await get_tree().create_timer(0.5).timeout
	get_tree().quit()


## url を OS のコマンドで out に保存する。終わると done(成功したか) を呼ぶ。
## curl.exe は Windows 10 (1803 以降) に入っていて、OS の証明書ストアを使う。
func _os_fetch(url: String, out: String, done: Callable) -> void:
	_os_out = out
	_os_done = done
	_os_started = Time.get_ticks_msec() / 1000.0
	_os_pid = OS.create_process(("curl.exe" if OS.has_feature("windows") else "curl"), ["-sSfL", "--retry", "2", "--max-time", "900", "-o", out, url])
	if _os_pid <= 0:
		# curl が無い古い Windows では PowerShell で
		var ps := "$ProgressPreference='SilentlyContinue'; [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12; " \
			+ "Invoke-WebRequest -UseBasicParsing -Uri '%s' -OutFile '%s'" % [url, out.replace("'", "''")]
		_os_pid = OS.create_process("powershell.exe", ["-NoProfile", "-WindowStyle", "Hidden", "-Command", ps])
	if _os_pid <= 0:
		_os_pid = -1
		done.call(false)


func _poll_os_fetch() -> void:
	if OS.is_process_running(_os_pid):
		if _downloading and _bar:
			# 大きさが分からないので、経った時間だけ出す
			var t := Time.get_ticks_msec() / 1000.0 - _os_started
			_bar.value = fmod(t * 10.0, 100.0)
			_set_status("ダウンロード中…（Windows の通信で） %d 秒" % int(t))
		return
	var code := OS.get_process_exit_code(_os_pid)
	_os_pid = -1
	var ok := code == 0 and FileAccess.file_exists(_os_out)
	_os_done.call(ok)


func _on_os_version(ok: bool) -> void:
	if not ok:
		return
	var data = JSON.parse_string(FileAccess.get_file_as_string(_os_out))
	if typeof(data) != TYPE_DICTIONARY:
		return
	var remote := int(data.get("build", 0))
	if remote > BuildInfo.BUILD and remote != _dismissed_build:
		_show(remote, str(data.get("message", "")))


func _win_fail(msg: String) -> void:
	_downloading = false
	_set_status(msg + "。ダウンロードページから入れ直してください。")
	if _bar:
		_bar.visible = false
	OS.shell_open(RELEASE_PAGE)


## zip の中から SusuruSim.exe を取り出して dst に書く。失敗したら理由を返す。
static func extract_exe(zip_path: String, dst: String) -> String:
	var zr := ZIPReader.new()
	if zr.open(zip_path) != OK:
		return "ダウンロードした zip を開けませんでした"
	var inner := ""
	for p in zr.get_files():
		if p.get_file() == WIN_EXE_NAME:
			inner = p
			break
	if inner == "":
		zr.close()
		return "zip の中に " + WIN_EXE_NAME + " がありません"
	var data := zr.read_file(inner)
	zr.close()
	if data.size() < 1000000:
		return "取り出した exe が小さすぎます"
	var f := FileAccess.open(dst, FileAccess.WRITE)
	if f == null:
		return "新しい exe を書けませんでした"
	f.store_buffer(data)
	f.close()
	return ""


## アプリが閉じるのを待ってから exe を入れ替え、新しい版を起動する。
## 入れ替えに失敗したら古い版のまま起動する (どちらにしても起動はする)。
const APPLY_PS1 := """param([int]$WaitPid, [string]$Src, [string]$Dst)
try { Wait-Process -Id $WaitPid -Timeout 60 -ErrorAction SilentlyContinue } catch {}
$old = $Dst + '.old'
$ok = $false
for ($i = 0; $i -lt 40 -and -not $ok; $i++) {
  try {
    if (Test-Path -LiteralPath $old) { Remove-Item -LiteralPath $old -Force -ErrorAction SilentlyContinue }
    Move-Item -LiteralPath $Dst -Destination $old -Force -ErrorAction Stop
    try {
      Move-Item -LiteralPath $Src -Destination $Dst -Force -ErrorAction Stop
      $ok = $true
    } catch {
      Move-Item -LiteralPath $old -Destination $Dst -Force -ErrorAction SilentlyContinue
      throw
    }
  } catch { Start-Sleep -Milliseconds 500 }
}
if ($ok) { Remove-Item -LiteralPath $old -Force -ErrorAction SilentlyContinue }
Start-Process -FilePath $Dst -WorkingDirectory (Split-Path -Parent $Dst)
"""
