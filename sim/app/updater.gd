class_name Updater
extends CanvasLayer
## 新しい版が出ていないかを確かめて知らせる。
## GitHub のリリース「latest」にある version.json (CI が置く) のビルド番号と、
## このアプリのビルド番号 (BuildInfo.BUILD) をくらべる。
##   Android: 「更新する」で新しい APK をダウンロード → 開くと上書きインストール
##   iPad / iPhone: iloader で入れ直すよう知らせ、ダウンロードページを開ける
## Web 版はページを開き直すだけで最新になるので確認しない。

const REPO := "susuruchachi/susuru-sim"
const BASE := "https://github.com/" + REPO + "/releases/download/latest/"
const VERSION_URL := BASE + "version.json"
## まずこちら (GitHub Pages。転送なしで速い)、だめならリリースの方を見る
const PAGES_VERSION_URL := "https://susuruchachi.github.io/susuru-sim/version.json"
const APK_URL := BASE + "susuru-sim.apk"
const RELEASE_PAGE := "https://github.com/" + REPO + "/releases/tag/latest"
## アプリに戻ってきたときに確かめ直す間隔 [秒]
const RECHECK_SEC := 1800.0

var _http: HTTPRequest
var _panel: PanelContainer
var _last_check := -1.0e9
var _dismissed_build := 0
var _urls: Array[String] = []


static func should_check() -> bool:
	return BuildInfo.BUILD > 0 and (OS.has_feature("android") or OS.has_feature("ios"))


func _ready() -> void:
	layer = 10
	if not should_check():
		return
	_http = HTTPRequest.new()
	_http.timeout = 15.0
	add_child(_http)
	_http.request_completed.connect(_on_response)
	get_tree().create_timer(3.0).timeout.connect(check)


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_RESUMED and _http \
			and Time.get_ticks_msec() / 1000.0 - _last_check > RECHECK_SEC:
		check()


func check() -> void:
	if _http == null or _http.get_http_client_status() != HTTPClient.STATUS_DISCONNECTED:
		return
	_last_check = Time.get_ticks_msec() / 1000.0
	_urls = [PAGES_VERSION_URL, VERSION_URL]
	_request_next()


func _request_next() -> void:
	if _urls.is_empty():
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
	else:
		how = "パソコンの iloader で新しい SusuruSim.ipa を入れ直すと更新できます。"
	body.text = ("変更: " + message + "\n\n" if message != "" else "") + how
	vb.add_child(body)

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
	var go := _button("更新する" if OS.has_feature("android") else "ダウンロードページを開く")
	go.pressed.connect(func():
		OS.shell_open(APK_URL if OS.has_feature("android") else RELEASE_PAGE)
		_dismissed_build = remote
		_panel.queue_free()
		_panel = null)
	hb.add_child(go)


func _button(text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(150, 48)
	b.add_theme_font_size_override("font_size", 17)
	return b
