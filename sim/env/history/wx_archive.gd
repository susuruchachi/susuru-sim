class_name WxArchive
extends Node
## 過去の天気のデータを、船のまわりの分だけ取ってくる。
##  - 1940 年〜: ERA5 (約 28 km・1 時間ごと)。Google Cloud の公開データ (ARCO-ERA5)
##  - 1806〜1939 年: 20 世紀再解析 v3 (約 78 km・3 時間ごと)。NSF NCAR GDEX
##  - どちらにも無い日・取れないとき: 1940 年以降の「同じ月日・同じ場所」の天気で代わりにする (推定)

const ERA := "https://storage.googleapis.com/gcp-public-data-arco-era5/ar/full_37-1h-0p25deg-chunk-1.zarr-v3/%s/%d.0.0"
const ERA_VARS := ["total_precipitation", "total_cloud_cover", "10m_u_component_of_wind", "10m_v_component_of_wind"]
## m/h → mm/h, 0〜1, m/s, m/s
const ERA_SCALE := [1000.0, 1.0, 1.0, 1.0]
const CR := "https://thredds.rda.ucar.edu/thredds/fileServer/files/g/d131003/anl/anl_mean_%d_%s.nc"
const CR_VARS := ["PRATE_sfc", "TCDC_atmos-col", "UGRD_10m", "VGRD_10m"]
## kg/m²/s → mm/h, % → 0〜1, m/s, m/s
const CR_SCALE := [3600.0, 0.01, 1.0, 1.0]
const CR_FIRST := 1806
const ERA_FIRST := 1940
## 1900-01-01 00:00 UTC の UNIX 秒
const EPOCH_1900 := -2208988800
## 船のまわりの範囲 [緯度の度]。レーダー (148 km) + 次に取り直すまでに動く分
const SPAN := 2.2
const TRIES := 4

enum Kind { ERA5, CR20, STANDIN }

signal _got

var fetcher: TileFetcher
## 代わりの年を使っているときの、時刻のずれ [秒]
var kind := Kind.ERA5
var standin_year := 0

var _shift := 0.0
## 解いた 20CR の区切り (45 日分): 保存先の名前 → PackedFloat32Array
var _chunks := {}


func _ready() -> void:
	fetcher = TileFetcher.new()
	fetcher.max_parallel = 4
	add_child(fetcher)


static func year_of(t: float) -> int:
	return Time.get_datetime_dict_from_unix_time(int(floorf(t))).year


## t から始めるときのデータ元を決める
func begin(t: float) -> void:
	var y := year_of(t)
	_shift = 0.0
	standin_year = 0
	kind = Kind.ERA5 if y >= ERA_FIRST else Kind.CR20
	# ERA5 は 1 週間ほど遅れて出る
	if y < CR_FIRST or t > Time.get_unix_time_from_system() - 10.0 * 86400.0:
		use_standin(t)


## 記録の代わりに、同じ月日の別の年を使う
func use_standin(t: float) -> void:
	kind = Kind.STANDIN
	var d := Time.get_datetime_dict_from_unix_time(int(floorf(t)))
	standin_year = 1940 + posmod(int(d.year) * 7, 80)
	d.year = standin_year
	if d.month == 2 and d.day == 29:
		d.day = 28
	_shift = float(Time.get_unix_time_from_datetime_dict(d)) - floorf(t)


## データの時間の間隔 [秒]
func step() -> float:
	return 10800.0 if kind == Kind.CR20 else 3600.0


func label() -> String:
	match kind:
		Kind.ERA5: return "ERA5 の記録 (約 28 km・1 時間ごと)"
		Kind.CR20: return "20 世紀再解析 v3 の記録 (約 78 km・3 時間ごと)"
	return "推定 (記録が無いので %d 年の同じ月日の天気)" % standin_year


## 時刻 t (step の倍数)、船のまわりの天気。取れなければ null
func frame(t: float, lat: float, lon: float) -> WxFrame:
	var src := t + _shift
	# 年をまたいで記録の種類が変わるとき (1939 → 1940) は、その時刻のデータ元に合わせる
	var use_cr := kind == Kind.CR20 and year_of(src) < ERA_FIRST
	var f := WxFrame.new()
	f.time = t
	var half := minf(SPAN / maxf(cos(deg_to_rad(lat)), 0.2), 11.0)
	if use_cr:
		f.dlat = -180.0 / 256.5
		f.dlon = 360.0 / 512.0
	else:
		f.dlat = -0.25
		f.dlon = 0.25
	var rows := 256 if use_cr else 721
	var top := 90.0 + f.dlat * 0.75 if use_cr else 90.0
	var i0 := clampi(floori((lat + SPAN - top) / f.dlat), 0, rows - 3)
	var i1 := clampi(ceili((lat - SPAN - top) / f.dlat), i0 + 2, rows - 1)
	var j0 := floori((lon - half) / f.dlon)
	var j1 := ceili((lon + half) / f.dlon)
	f.lat0 = top + i0 * f.dlat
	f.lon0 = j0 * f.dlon
	f.nlat = i1 - i0 + 1
	f.nlon = j1 - j0 + 1
	# 4 つの量を同時に取る
	var left := [4]
	var ok := [true]
	for v in 4:
		var one := func() -> void:
			var d: PackedFloat32Array
			if use_cr:
				d = await _cr(v, src, i0, i1, j0, j1)
			else:
				d = await _era(v, src, i0, i1, j0, j1)
			ok[0] = ok[0] and d.size() == f.nlat * f.nlon
			f.data[v] = d
			left[0] -= 1
			_got.emit()
		one.call()
	while left[0] > 0:
		await _got
	return f if ok[0] else null


## url の from〜to バイト。取れなければ空 (サーバーが混んでいることがあるので数回試す)
func _bytes(url: String, from: int, to: int, cache: String) -> PackedByteArray:
	for k in TRIES:
		var box := []
		fetcher.fetch(["%s#bytes=%d-%d" % [url, from, to]], [cache], func(b: PackedByteArray, _i: int):
			box.append(b)
			_got.emit(), 12.0)
		while box.is_empty():
			await _got
		if box[0].size() > 0:
			return box[0]
		if fetcher.offline or not is_inside_tree():
			break
		await get_tree().create_timer(0.5 + k).timeout
	return PackedByteArray()


## 重い復号を別スレッドで
func _work(f: Callable) -> Variant:
	var box := [null]
	var id := WorkerThreadPool.add_task(func(): box[0] = f.call(), false, "weather decode")
	while not WorkerThreadPool.is_task_completed(id):
		await get_tree().process_frame
	WorkerThreadPool.wait_for_task_completion(id)
	return box[0]


# ---------------------------------------------------------------- ERA5

func _era(v: int, t: float, i0: int, i1: int, j0: int, j1: int) -> PackedFloat32Array:
	var hour := int((t - EPOCH_1900) / 3600.0)
	var url := ERA % [ERA_VARS[v], hour]
	var dir := "wx/e/%d/%d" % [hour, v]
	var h := WxCodec.blosc_head(await _bytes(url, 0, 63, dir + "h"))
	if h.is_empty() or h.total != 721 * 1440 * 4:
		return PackedFloat32Array()
	var per: int = h.block / 4
	var blocks := {}
	for b in range(i0 * 1440 / per, (i1 * 1440 + 1439) / per + 1):
		var raw := await _bytes(url, h.starts[b], h.starts[b + 1] - 1, "%s_%d" % [dir, b])
		var size: int = mini(h.block, h.total - b * h.block)
		var d: PackedFloat32Array = await _work(WxCodec.blosc_block.bind(raw, size, size == h.block))
		if d.is_empty():
			return d
		blocks[b] = d
	var out := PackedFloat32Array()
	for i in range(i0, i1 + 1):
		for j in range(j0, j1 + 1):
			var k := i * 1440 + posmod(j, 1440)
			var x: float = blocks[k / per][k % per]
			out.append(x * ERA_SCALE[v] if is_finite(x) else 0.0)
	return out


# ---------------------------------------------------------------- 20 世紀再解析

func _cr(v: int, t: float, i0: int, i1: int, j0: int, j1: int) -> PackedFloat32Array:
	var year := year_of(t)
	var url := CR % [year, CR_VARS[v]]
	var dir := "wx/c/%d/%d" % [year, v]
	var lay := WxCodec.hdf_layout(await _bytes(url, 0, 65535, dir + "h"))
	if lay.is_empty():
		return PackedFloat32Array()
	var n := int((t - Time.get_unix_time_from_datetime_dict({year = year, month = 1, day = 1})) / 10800.0)
	var parts := {}
	var out := PackedFloat32Array()
	for i in range(i0, i1 + 1):
		for j in range(j0, j1 + 1):
			var jj := posmod(j, 512)
			var c := Vector3i(n / int(lay.nt) * int(lay.nt), i / 32 * 32, jj / 64 * 64)
			if not parts.has(c):
				parts[c] = await _cr_chunk(url, dir, lay, c)
				if parts[c].is_empty():
					return PackedFloat32Array()
			out.append(maxf(parts[c][((n - c.x) * 32 + i - c.y) * 64 + jj - c.z], -200.0) * CR_SCALE[v])
	return out


func _cr_chunk(url: String, dir: String, lay: Dictionary, c: Vector3i) -> PackedFloat32Array:
	var name := "%s_%d_%d_%d" % [dir, c.x, c.y, c.z]
	if _chunks.has(name):
		return _chunks[name]
	var addr: int = lay.root
	for depth in 5:
		var node := WxCodec.hdf_node(await _bytes(url, addr, addr + 3200, "%s_t%d" % [dir, addr]), c)
		if node.is_empty():
			return PackedFloat32Array()
		addr = node.addr
		if node.level > 0:
			continue
		var raw := await _bytes(url, addr, addr + int(node.size) - 1, name)
		if raw.is_empty():
			return PackedFloat32Array()
		var size := int(lay.nt) * 32 * 64 * 4
		var d: PackedFloat32Array = await _work(func(): return raw.decompress(size, FileAccess.COMPRESSION_DEFLATE).to_float32_array())
		if d.size() * 4 != size:
			return PackedFloat32Array()
		if _chunks.size() >= 12:
			_chunks.clear()
		_chunks[name] = d
		return d
	return PackedFloat32Array()
