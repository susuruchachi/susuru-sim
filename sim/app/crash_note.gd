class_name CrashNote
extends Node
## アプリが急に落ちた理由を次の起動で分かるようにする覚え書き。
## 動いている間は 5 秒ごとに今の様子 (メモリ・乗り物・場面) を書き、ふつうに終わる・裏に回るときに消す。
## 起動したときに残っていれば、前回は途中で落ちている。iPad ではメモリの使いすぎだと何も出ずに終わる。

const PATH := "user://last_session.json"
const EVERY := 5.0

var path := PATH
var info: Callable          # () -> Dictionary: 乗り物の名前など
var _t := EVERY
var _warned := 0            # OS から「メモリが足りない」と言われた回数
var _off := false


func _init() -> void:
	name = "CrashNote"
	process_mode = Node.PROCESS_MODE_ALWAYS   # 「乗り物」の画面 (一時停止中) でも書く


## 前回の覚え書きを取り出して消す。無ければ空
static func take(p := PATH) -> Dictionary:
	if not FileAccess.file_exists(p):
		return {}
	var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(p))
	DirAccess.remove_absolute(p)
	return d if d is Dictionary else {}


## 画面に出す文。d が空なら空
static func text(d: Dictionary) -> String:
	if d.is_empty():
		return ""
	var s := "前回はアプリが途中で落ちたようです（%s・%s、メモリ %d MB＋画像 %d MB" % [d.get("craft", ""), d.get("scene", ""), int(d.get("mem", 0)), int(d.get("video", 0))]
	return s + ("、メモリ不足の警告 %d 回）" % int(d.warned) if int(d.get("warned", 0)) > 0 else "）")


func write() -> void:
	var d: Dictionary = info.call() if info.is_valid() else {}
	d["mem"] = OS.get_static_memory_usage() >> 20
	d["video"] = int(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED)) >> 20
	d["warned"] = _warned
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(d))


func _process(dt: float) -> void:
	if _off:
		return
	_t -= dt
	if _t <= 0.0:
		_t = EVERY
		write()


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_OS_MEMORY_WARNING:
			_warned += 1
			write()
		NOTIFICATION_APPLICATION_PAUSED, NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_WM_CLOSE_REQUEST, NOTIFICATION_EXIT_TREE:
			_off = true
			if FileAccess.file_exists(path):
				DirAccess.remove_absolute(path)
		NOTIFICATION_APPLICATION_RESUMED, NOTIFICATION_APPLICATION_FOCUS_IN:
			_off = false
