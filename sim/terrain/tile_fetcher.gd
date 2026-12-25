class_name TileFetcher
extends Node
## 地図タイルを取ってくる。一度取ったものは user://tiles/ に保存して次からはそれを使う。
## Windows でセキュリティソフトが HTTPS を検査していて Godot の通信が通らないときは curl.exe で取る。

const MAX_PARALLEL := 6
## 同時に取る数 (add_child の前に変える)
var max_parallel := MAX_PARALLEL
## true: 新しく頼まれたものから取る (海図: 今見ている所を先に。古い頼みは後回し)
var newest_first := false
const CACHE_DIR := "user://tiles"
## 保存したファイルの日時は「最後に使った日」の印 (StorageCare が古い順に消す)。
## 使ったときにこの秒数より古ければ書き直して新しくする
const TOUCH_AGE := 3 * 86400
## 最後に数えてから保存した量 [バイト] (StorageCare が見る)
static var saved_bytes := 0

## {urls: Array, caches: Array, i: 試している番号, done: Callable}
var _queue: Array[Dictionary] = []
var _free: Array[HTTPRequest] = []
var _running := 0
## curl.exe で取る (Godot の通信が証明書で失敗したら true)
var _use_os := false
## curl.exe で取っている最中: pid → {job, out}
var _procs := {}
## ネットに出ない (テストなど)
var offline := false
## 保存したファイルを読む・届いたものを順に渡す (1 コマに重ならないように)
var jobs: BgJobs


func _ready() -> void:
	jobs = BgJobs.new()
	add_child(jobs)
	for i in max_parallel:
		var h := HTTPRequest.new()
		h.timeout = 20.0
		# 1 コマに受け取る量。初めの 64 KB だと、コマ数が低い時に 10 MB 級の建物のタイルが時間切れになる
		h.download_chunk_size = 1 << 20
		Updater._use_bundled_ca(h)
		add_child(h)
		_free.append(h)


func busy() -> int:
	return _running + _queue.size()


## 保存したファイルを読んでいる・渡す順番を待っている数
func reading() -> int:
	return jobs.pending()


## urls を順に試して、done(取れた中身 (取れなければ空), 何番目の url か) を呼ぶ。
## caches[i] は urls[i] の保存先 (CACHE_DIR からの相対)
## url の終わりに「#bytes=始め-終わり」を付けると、その範囲だけ取る
## timeout: 1 回の通信を待つ秒数 (Overpass の大きな問い合わせは長め)
## keep: 取り始める直前に呼ばれ、false なら取らずに dropped を呼んで捨てる (もう見ていない所)
func fetch(urls: Array, caches: Array, done: Callable, timeout := 20.0, keep := Callable(), dropped := Callable()) -> void:
	for i in caches.size():
		var path := CACHE_DIR.path_join(caches[i])
		if FileAccess.file_exists(path):
			jobs.run(_read.bind(path), func(kept: PackedByteArray):
				if kept.size() > 0:
					done.call(kept, i)
				else:
					_enqueue(urls, caches, done, timeout, keep, dropped))
			return
	_enqueue(urls, caches, done, timeout, keep, dropped)


## 保存したファイルを読む (別スレッド)
static func _read(path: String) -> PackedByteArray:
	var kept := FileAccess.get_file_as_bytes(path)
	if kept.size() > 0 and Time.get_unix_time_from_system() - FileAccess.get_modified_time(path) > TOUCH_AGE:
		_write(path, kept)
	return kept


func _enqueue(urls: Array, caches: Array, done: Callable, timeout: float, keep: Callable, dropped: Callable) -> void:
	if offline:
		done.call(PackedByteArray(), -1)
		return
	_queue.append({urls = urls, caches = caches.map(func(c): return CACHE_DIR.path_join(c)), i = 0, done = done, timeout = timeout, keep = keep, dropped = dropped})
	_pump()


func _pump() -> void:
	while not _queue.is_empty() and _running < max_parallel:
		var job: Dictionary = _queue.pop_back() if newest_first else _queue.pop_front()
		if job.keep.is_valid() and not job.keep.call():
			if job.dropped.is_valid():
				job.dropped.call()
			continue
		_running += 1
		_start(job)


func _start(job: Dictionary) -> void:
	if job.i >= job.urls.size():
		_finish(job, PackedByteArray())
		return
	var url: String = job.urls[job.i]
	var cache: String = job.caches[job.i]
	var span := url.get_slice("#bytes=", 1) if url.contains("#bytes=") else ""
	url = url.get_slice("#bytes=", 0)
	var most := int(span.get_slice("-", 1)) - int(span.get_slice("-", 0)) + 1 if span != "" else -1
	if _use_os:
		var out: String = ProjectSettings.globalize_path(cache + ".part")
		DirAccess.make_dir_recursive_absolute(cache.get_base_dir())
		var exe := "curl.exe" if OS.has_feature("windows") else "curl"
		var args := ["-sSf", "--max-time", str(int(maxf(job.timeout + 10.0, 30.0))), "-o", out, url]
		if span != "":
			args.append_array(["-r", span, "--max-filesize", str(most)])
		var pid := OS.create_process(exe, args)
		if pid <= 0:
			job.i += 1
			_start(job)
			return
		_procs[pid] = {job = job, out = out}
		set_process(true)
		return
	var h: HTTPRequest = _free.pop_back()
	h.timeout = job.timeout
	var cb := _on_done.bind(h, job)
	h.request_completed.connect(cb, CONNECT_ONE_SHOT)
	# 範囲を無視して丸ごと (数百 MB) 送ってくるサーバーなら、途中でやめる
	h.body_size_limit = most
	h.accept_gzip = span == ""
	if h.request(url, PackedStringArray(["Range: bytes=" + span]) if span != "" else PackedStringArray()) != OK:
		h.request_completed.disconnect(cb)
		_free.append(h)
		job.i += 1
		_start(job)


func _on_done(result: int, code: int, _h: PackedStringArray, body: PackedByteArray, h: HTTPRequest, job: Dictionary) -> void:
	_free.append(h)
	if result != HTTPRequest.RESULT_SUCCESS and result != HTTPRequest.RESULT_TIMEOUT \
			and result != HTTPRequest.RESULT_BODY_SIZE_LIMIT_EXCEEDED and not OS.has_feature("web") \
			and not OS.has_feature("mobile") and not _use_os:
		# 証明書の検査 (Norton など) やプロキシで Godot の通信が通らない。以後は curl で (同じ URL から取り直す)
		_use_os = true
		_start(job)
		return
	if result == HTTPRequest.RESULT_SUCCESS and (code == 200 or code == 206) and body.size() > 0:
		_save(job.caches[job.i], body)
		_finish(job, body)
		return
	job.i += 1
	_start(job)


func _process(_delta: float) -> void:
	if _procs.is_empty():
		set_process(false)
		return
	for pid in _procs.keys():
		if OS.is_process_running(pid):
			continue
		var p: Dictionary = _procs[pid]
		_procs.erase(pid)
		var job: Dictionary = p.job
		var body := PackedByteArray()
		if OS.get_process_exit_code(pid) == 0 and FileAccess.file_exists(p.out):
			body = FileAccess.get_file_as_bytes(p.out)
		DirAccess.remove_absolute(p.out)
		if body.size() > 0:
			_save(job.caches[job.i], body)
			_finish(job, body)
		else:
			job.i += 1
			_start(job)


func _save(path: String, body: PackedByteArray) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	if _write(path, body):
		saved_bytes += body.size()


## 途中で落ちたり空きが無かったりしても半端なファイルが残らないよう、別名で書いてから置き換える
static func _write(path: String, body: PackedByteArray) -> bool:
	var tmp := "%s.%d.tmp" % [path, OS.get_thread_caller_id()]
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return false
	var ok := f.store_buffer(body)
	f.close()
	if ok and DirAccess.rename_absolute(tmp, path) == OK:
		return true
	DirAccess.remove_absolute(tmp)
	return false


func _finish(job: Dictionary, body: PackedByteArray) -> void:
	_running -= 1
	jobs.later((job.done as Callable).bind(body, job.i if body.size() > 0 else -1))
	_pump()
