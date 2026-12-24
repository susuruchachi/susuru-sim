class_name StorageCare
extends Node
## 保存データが増え続けないようにする。
## - 地図の控え (user://tiles/) を設定の上限までに抑える。超えたら、長く使っていないものから消す (要るときはまた取れる)。
## - 読み込みの途中で作った写し (.zip の展開先、Blender の変換結果、iPad のファイル選択の写し) を起動時に片付ける。
## 保存した乗り物 (user://vehicles/) と設定には触らない。

## 上限を超えたら、上限のこの割合まで減らす (毎回少しずつ消さないように)
const TARGET := 0.85
## 文字のフォントは小さく、無いと読めないので残す
const KEEP_DIRS := ["fonts1"]
## Overpass から取ったものは取り直しに時間がかかるので、この日数だけ新しいものとして扱う
const SLOW_DIRS := {"sm3": 60, "sky": 60}
const DAY := 86400

static var _cleaned := false

## 上限 [バイト]。0 = なし
var limit := 0
var root := TileFetcher.CACHE_DIR
## 今の量 [バイト]。-1 = まだ数えていない
var map_bytes := -1
var vehicle_bytes := 0

var _thread: Thread
var _stop := false
var _wait := 15.0


func _ready() -> void:
	name = "StorageCare"
	process_mode = Node.PROCESS_MODE_ALWAYS
	if not _cleaned:
		_cleaned = true
		clean_leftovers("user://", OS.get_temp_dir() if OS.get_name() == "iOS" else "")


func _exit_tree() -> void:
	_stop = true
	if _thread:
		_thread.wait_to_finish()
		_thread = null


func set_limit(b: int) -> void:
	if b != limit:
		limit = b
		_wait = minf(_wait, 3.0)


func _process(delta: float) -> void:
	if _thread:
		if _thread.is_alive():
			return
		var r: Dictionary = _thread.wait_to_finish()
		_thread = null
		map_bytes = r.map
		vehicle_bytes = r.vehicles
		return
	_wait -= delta
	if _wait > 0.0:
		return
	_wait = 5.0
	if map_bytes < 0 or (limit > 0 and total() > limit):
		_run(limit)


## 地図の量 (最後に数えた分 + その後に保存した分)
func total() -> int:
	return maxi(map_bytes, 0) + TileFetcher.saved_bytes


## 地図の控えを全部消す
func clear_maps() -> void:
	if _thread == null:
		_run(1)


func busy() -> bool:
	return _thread != null


func _run(max_bytes: int) -> void:
	TileFetcher.saved_bytes = 0
	_stop = false
	_thread = Thread.new()
	_thread.start(func() -> Dictionary:
		return {map = prune(root, max_bytes, func(): return _stop), vehicles = dir_bytes("user://vehicles")},
		Thread.PRIORITY_LOW)


## root の下を max_bytes 以下にする (0 = 数えるだけ)。残った量を返す
static func prune(dir: String, max_bytes: int, stopped := Callable()) -> int:
	var files: Array = []  # [新しさ, 大きさ, パス]
	var sum := 0
	var stack: Array[String] = [dir]
	while not stack.is_empty():
		if stopped.is_valid() and stopped.call():
			return sum
		var p: String = stack.pop_back()
		var top := p.trim_prefix(dir).trim_prefix("/").get_slice("/", 0)
		var bonus: int = SLOW_DIRS.get(top, 0) * DAY
		for f in DirAccess.get_files_at(p):
			var path := p.path_join(f)
			var n := FileAccess.get_size(path)
			sum += n
			if max_bytes > 0 and not top in KEEP_DIRS:
				files.append([FileAccess.get_modified_time(path) + bonus, n, path])
		for d in DirAccess.get_directories_at(p):
			stack.append(p.path_join(d))
	if max_bytes <= 0 or sum <= max_bytes:
		return sum
	files.sort_custom(func(a, b): return a[0] < b[0])
	for f in files:
		if sum <= max_bytes * TARGET or (stopped.is_valid() and stopped.call()):
			break
		if DirAccess.remove_absolute(f[2]) == OK:
			sum -= f[1]
	return sum


static func dir_bytes(dir: String) -> int:
	return prune(dir, 0) if DirAccess.dir_exists_absolute(dir) else 0


## 読み込みの途中で作った写しを消す。保存した乗り物の記録が指しているものは残す
## (.obj や .gltf は本体を vehicles/models に写せず、元の場所を覚えているだけのため)
static func clean_leftovers(user: String, tmp: String) -> void:
	var records := ""
	var vdir := user.path_join("vehicles")
	if DirAccess.dir_exists_absolute(vdir):
		for f in DirAccess.get_files_at(vdir):
			if f.get_extension() == "json":
				records += FileAccess.get_file_as_string(vdir.path_join(f))
	var imported := user.path_join("imported")
	if DirAccess.dir_exists_absolute(imported):
		for d in DirAccess.get_directories_at(imported):
			if not records.contains("imported/" + d):
				ModelLoader._remove_dir(imported.path_join(d))
	for f in DirAccess.get_files_at(user):
		if (f.begins_with("converted_") and f.ends_with(".glb") and not records.contains(f)) \
				or f in ["import_tmp.zip", "skp_tmp.zip"]:
			DirAccess.remove_absolute(user.path_join(f))
	if tmp != "" and DirAccess.dir_exists_absolute(tmp):
		for d in DirAccess.get_directories_at(tmp):
			if d.begins_with("picked-") and not records.contains(d):
				ModelLoader._remove_dir(tmp.path_join(d))
