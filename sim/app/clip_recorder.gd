class_name ClipRecorder
extends Node
## 画面をいつも小さく録っておき、撮影したときに直前の数秒を動画 (MP4、音なし) にする。
## 覚えておくのは縮めたあとの数秒ぶん (5 MB ほど) だけで、撮影するまでファイルには書かない。
##
## アプリ版: 画面を GPU で縮めて読み戻し、別スレッドで部品 (native/clip_encoder、H.264) に渡す。
## Web 版: ブラウザの録画の部品 (WebCodecs) を使う。どちらも無い機械では何もしない。

const FPS := 20
## 動画の長い方の辺 [px]
const LONG_SIDE := 960
const KBPS := 4000

## 残す長さ [秒]。0 = 録らない
var seconds := 0.0: set = set_seconds

var _native := false
var _web := false
var _size := Vector2i.ZERO
var _next_ms := 0
# 画面を縮める所
var _vp: SubViewport
var _rd: RenderingDevice
var _reading := false
var _wait := 0
var _shot_ms := 0
# 別スレッドへの受け渡し (_mutex で守る)
var _thread: Thread
var _mutex := Mutex.new()
var _sem := Semaphore.new()
var _queue: Array = []
var _quit := false
## 縮めたコマ [{"data", "key", "ms"}]
var _ring: Array = []
var _ring_size := Vector2i.ZERO
var _config := PackedByteArray()
var _keep_ms := 0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_process(false)
	if DisplayServer.get_name() == "headless":
		return
	if OS.has_feature("web"):
		_web = _start_web()
	else:
		_native = load_encoder()
		_rd = RenderingServer.get_rendering_device()
	set_seconds(seconds)


func available() -> bool:
	return _native or _web


func set_seconds(s: float) -> void:
	seconds = s
	var on := s > 0.0 and available()
	set_process(on)
	_mutex.lock()
	_keep_ms = int(s * 1000.0)
	if not on:
		_ring.clear()
		_queue.clear()
	_mutex.unlock()
	if _web:
		JavaScriptBridge.eval("susuruClip.keep(%d)" % _keep_ms, true)
	elif on and _vp == null:
		_make_viewport()
		_thread = Thread.new()
		_thread.start(_encode_loop, Thread.PRIORITY_LOW)


## 録画の部品があるか。Windows では exe に入れてある DLL を取り出して読み込む
static func load_encoder() -> bool:
	if ClassDB.class_exists("ClipEncoder"):
		return true
	const DLL := "res://addons/clip_encoder/clip_encoder.dll"
	if not OS.has_feature("windows") or not FileAccess.file_exists(DLL):
		return false
	var bytes := FileAccess.get_file_as_bytes(DLL)
	var dir := "user://native"
	DirAccess.make_dir_recursive_absolute(dir)
	# 中身ごとに名前を変える (前の版が使用中でも書ける)。古いものは消す
	var fname := "clip_encoder_%s.dll" % FileAccess.get_md5(DLL).left(8)
	var path := dir.path_join(fname)
	if not FileAccess.file_exists(path) or FileAccess.get_size(path) != bytes.size():
		for old in DirAccess.get_files_at(dir):
			if old.begins_with("clip_encoder_"):
				DirAccess.remove_absolute(dir.path_join(old))
		var f := FileAccess.open(path, FileAccess.WRITE)
		if f == null:
			return false
		f.store_buffer(bytes)
		f.close()
	var ext := dir.path_join("clip_encoder.gdextension")
	var t := FileAccess.open(ext, FileAccess.WRITE)
	if t == null:
		return false
	t.store_string("[configuration]\n\nentry_symbol = \"clip_encoder_init\"\ncompatibility_minimum = \"4.5\"\n\n[libraries]\n\nwindows.x86_64 = \"%s\"\n" % fname)
	t.close()
	return GDExtensionManager.load_extension(ext) == GDExtensionManager.LOAD_STATUS_OK and ClassDB.class_exists("ClipEncoder")


## 画面 s を縮めた大きさ (H.264 のため偶数)。小さな画面は広げない
static func clip_size(s: Vector2) -> Vector2i:
	var k := minf(1.0, LONG_SIDE / maxf(maxf(s.x, s.y), 1.0))
	return Vector2i(maxi(int(s.x * k * 0.5) * 2, 16), maxi(int(s.y * k * 0.5) * 2, 16))


func _make_viewport() -> void:
	_vp = SubViewport.new()
	_vp.disable_3d = true
	_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(_vp)
	var r := TextureRect.new()
	r.texture = get_viewport().get_texture()
	r.set_anchors_preset(Control.PRESET_FULL_RECT)
	r.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	r.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	_vp.add_child(r)


func _process(_delta: float) -> void:
	var now := Time.get_ticks_msec()
	if _wait > 0:
		# GL では読み戻しが GPU の仕上がりを待ってしまうので、描き終わった頃 (2 コマ後) に読む
		_wait -= 1
		if _wait == 0:
			var img := _vp.get_texture().get_image()
			if img:
				img.convert(Image.FORMAT_RGBA8)
				_push(img.get_data())
			_reading = false
	if now < _next_ms or _reading:
		return
	# 遅れたぶんを取り返そうと続けて録らない
	_next_ms = maxi(_next_ms + 1000 / FPS, now)
	if _web:
		_grab_web(now)
		return
	var s := clip_size(Vector2(get_window().size))
	if s != _size:
		_size = s
		_vp.size = s
	_reading = true
	_shot_ms = now
	_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	if _rd == null:
		_wait = 2
		return
	await RenderingServer.frame_post_draw
	var tex := RenderingServer.texture_get_rd_texture(_vp.get_texture().get_rid())
	if not tex.is_valid() or _rd.texture_get_data_async(tex, 0, _on_read) != OK:
		_reading = false


func _on_read(data: PackedByteArray) -> void:
	_push(data)
	_reading = false


func _push(rgba: PackedByteArray) -> void:
	if rgba.size() != _size.x * _size.y * 4 or not is_processing():
		return
	_mutex.lock()
	# 縮めるのが追いつかないときは、そのコマを捨てる
	var ok := _queue.size() < 2
	if ok:
		_queue.append([rgba, _size, _shot_ms])
	_mutex.unlock()
	if ok:
		_sem.post()


func _encode_loop() -> void:
	var enc: RefCounted = ClassDB.instantiate("ClipEncoder")
	var size := Vector2i.ZERO
	var key_ms := 0
	while true:
		_sem.wait()
		_mutex.lock()
		var job = _queue.pop_front()
		var quit := _quit
		_mutex.unlock()
		if quit:
			return
		if job == null:
			continue
		var fresh: bool = job[1] != size
		if fresh:
			size = job[1]
			if not enc.call("open", size.x, size.y, FPS, KBPS):
				size = Vector2i.ZERO
				continue
		# コマが遅い機械でも、1 秒ごとに鍵のコマを入れる (古いコマはそこでしか切れない)
		var s := Mp4Writer.to_sample(enc.call("encode", job[0], fresh or job[2] - key_ms >= 1000, job[2]))
		if s.data.is_empty():
			continue
		s.ms = job[2]
		if s.key:
			key_ms = s.ms
		_mutex.lock()
		if fresh:
			_ring.clear()
			_ring_size = size
		if s.has("sps") and s.has("pps"):
			_config = Mp4Writer.avcc(s.sps, s.pps)
		_ring.append(s)
		trim(_ring, _keep_ms)
		_mutex.unlock()


## 残す長さより古いコマを捨てる。再生は鍵のコマからしか始められないので、鍵の所で切る
static func trim(ring: Array, keep_ms: int) -> void:
	if ring.is_empty():
		return
	var cut := 0
	for i in ring.size():
		if ring[i].key and ring[-1].ms - ring[i].ms >= keep_ms:
			cut = i
	if cut > 0:
		ring.assign(ring.slice(cut))


## 直前の数秒の MP4。録れていなければ空
func take() -> PackedByteArray:
	if _web:
		return _take_web()
	_mutex.lock()
	var samples := _ring.duplicate()
	var size := _ring_size
	var config := _config
	_mutex.unlock()
	while not samples.is_empty() and not samples[0].key:
		samples.pop_front()
	return Mp4Writer.build(samples, size, config) if samples.size() > 1 else PackedByteArray()


func _exit_tree() -> void:
	if _thread:
		_mutex.lock()
		_quit = true
		_mutex.unlock()
		_sem.post()
		_thread.wait_to_finish()
		_thread = null


# ---- Web ----

func _start_web() -> bool:
	return bool(JavaScriptBridge.eval("""
(function() {
	if (typeof VideoEncoder === 'undefined' || typeof VideoFrame === 'undefined') return false;
	var FPS = %d, KBPS = %d;
	var c = document.createElement('canvas'), g = c.getContext('2d', {alpha: false});
	var enc = null, ring = [], conf = null, keep = 0, keyMs = -1e9, dead = false;
	function open(w, h) {
		c.width = w; c.height = h;
		ring = []; conf = null; keyMs = -1e9;
		if (enc && enc.state !== 'closed') enc.close();
		enc = new VideoEncoder({
			output: function(chunk, meta) {
				if (meta && meta.decoderConfig && meta.decoderConfig.description) {
					var d = meta.decoderConfig.description;
					conf = d instanceof ArrayBuffer ? new Uint8Array(d.slice(0)) : new Uint8Array(d.buffer, d.byteOffset, d.byteLength).slice();
				}
				var b = new Uint8Array(chunk.byteLength);
				chunk.copyTo(b);
				ring.push({b: b, key: chunk.type === 'key', ms: Math.round(chunk.timestamp / 1000)});
				var cut = 0, last = ring[ring.length - 1].ms;
				for (var i = 0; i < ring.length; i++) if (ring[i].key && last - ring[i].ms >= keep) cut = i;
				if (cut) ring.splice(0, cut);
			},
			error: function(e) { console.warn('clip', e); dead = true; }
		});
		enc.configure({codec: 'avc1.42E01F', width: w, height: h, bitrate: KBPS * 1000, framerate: FPS,
			latencyMode: 'realtime', avc: {format: 'avc'}});
	}
	window.susuruClip = {
		keep: function(ms) { keep = ms; if (!ms) ring = []; },
		grab: function(w, h, ms) {
			if (dead) return;
			try {
				var src = document.getElementById('canvas');
				if (c.width !== w || c.height !== h || !enc) open(w, h);
				if (enc.encodeQueueSize > 2) return;
				g.drawImage(src, 0, 0, w, h);
				var f = new VideoFrame(c, {timestamp: ms * 1000});
				var key = ms - keyMs >= 1000;
				if (key) keyMs = ms;
				enc.encode(f, {keyFrame: key});
				f.close();
			} catch (e) { console.warn('clip', e); dead = true; }
		},
		// [コマの数, 幅, 高さ, avcC の長さ, (長さ, 鍵か, 時刻)…] を 32 bit の数で並べ、そのあとに avcC とコマの中身
		take: function() {
			var r = ring.slice();
			while (r.length && !r[0].key) r.shift();
			if (r.length < 2 || !conf) return new ArrayBuffer(0);
			var size = conf.length, head = [r.length, c.width, c.height, conf.length];
			r.forEach(function(s) { head.push(s.b.length, s.key ? 1 : 0, s.ms); size += s.b.length; });
			var out = new Uint8Array(head.length * 4 + size), v = new DataView(out.buffer);
			head.forEach(function(x, i) { v.setUint32(i * 4, x, true); });
			var p = head.length * 4;
			out.set(conf, p); p += conf.length;
			r.forEach(function(s) { out.set(s.b, p); p += s.b.length; });
			return out.buffer;
		}
	};
	return true;
})()
""" % [FPS, KBPS], true))


func _grab_web(now: int) -> void:
	_reading = true
	# 描いた直後でないと、ブラウザが画面の中身を片付けてしまう
	await RenderingServer.frame_post_draw
	var s := clip_size(Vector2(get_window().size))
	JavaScriptBridge.eval("susuruClip.grab(%d, %d, %d)" % [s.x, s.y, now], true)
	_reading = false


func _take_web() -> PackedByteArray:
	var buf = JavaScriptBridge.get_interface("susuruClip").take()
	return parse_web(JavaScriptBridge.js_buffer_to_packed_byte_array(buf))


## _start_web の take が返す並びを MP4 にする
static func parse_web(b: PackedByteArray) -> PackedByteArray:
	if b.size() < 16:
		return PackedByteArray()
	var n := b.decode_u32(0)
	var size := Vector2i(b.decode_u32(4), b.decode_u32(8))
	var p := 16 + n * 12
	var config := b.slice(p, p + b.decode_u32(12))
	p += config.size()
	var samples := []
	for i in n:
		var len := b.decode_u32(16 + i * 12)
		samples.append({"data": b.slice(p, p + len), "key": b.decode_u32(20 + i * 12) == 1, "ms": b.decode_u32(24 + i * 12)})
		p += len
	return Mp4Writer.build(samples, size, config)
