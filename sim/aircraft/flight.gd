class_name Flight
extends Node
## 飛行機で飛ぶ: 機体を出す・離陸する場所へ置く・操縦の入力・カメラ・音・墜落、そして船に戻るまで。
## 船は同じ世界にそのまま残る。遠く離れたら眠らせて (計算も描画も止めて) 緯度経度で場所を覚え、近づくか
## 「船に戻る」を押すと起こす。だから自分の空母から発艦して、戻って着艦することもできる。
##
## キー (前のフライトシムと同じ): ↓/S 機首上げ  ↑/W 機首下げ  ←→/A・D 傾き  Q/E (, .) 方向舵  Shift/Ctrl 出力
##       B・Space ブレーキ  N 逆噴射 (押している間)  G 脚  V/C フラップ下げ・上げ  K スポイラー  Y/H トリム  T 自動トリム
##       M 操縦のしかた  O 高度維持  I 自動操縦  J ホバリング  X/Z 垂直の出力  P 駐機ブレーキ  L 着陸灯  U 水平器  1〜4 エンジンのグループ  Tab 視点  R もう一度  F 船に戻る

signal changed
signal message(text: String)

const SLEEP_R := 9000.0
const WAKE_R := 7500.0
## 飛行中、止まっている自分の船がこれより遠ければ、浮力などの計算を休ませる (形は出したまま)
const DOZE_R := 800.0
## 画面の設定 (種類と自分の機体) の置き場所
const SETTINGS := "user://flight.cfg"

var main: Node3D
var plane: Airplane
var lights: VehicleLights     # 宇宙船のモデルの光る面・ライトによる照明 (無ければ null)
var active := false
## 音速近くより速く飛んでいる。そばの細かい物は読み込む前に通り過ぎるので、読まない・出さない (画面がつかえるもと)
static var rush := false
const RUSH_V := 300.0
## 内蔵の機体の名前 (AircraftBuilder.TYPES)。自分のモデルなら ""
var type := "light"
## 自分のモデルの記録 (VehicleLibrary, kind = plane)。"plane" に設定
var record := {}
## 操縦のしかた (Airplane.Ctl) と、レバーを離したら姿勢を保つか
var control: int = Airplane.Ctl.DIRECT
var hold_attitude := true
## 画面にレバーとボタンを出す・水平器を出す
var touch_ui := true
var attitude := true
## 駐機ブレーキ (出力を上げるか、ブレーキを踏むと外れる)
var park := false
var view := 0              # 0 後ろから 1 操縦席 2 自由 3 機体固定
var arms: SpaceArms        # 宇宙船の武装・演習
var voyage: SpaceVoyage      # 宇宙の定期航路
var dock: SpaceDock        # 宇宙の港
var touch_slide := Vector3.ZERO
var arms_eye := false      # 照準の視点
var seat := 0              # 艦内の視点の番号 (seats)
var hud: FlightHud
## 画面のスティック・ペダル (指)。触っていなければ 0
var touch_stick := Vector2.ZERO
var touch_pedal := 0.0
var touch_brake := false
var touch_reverse := false
var touch_climb := 0.0
## 計算の中 (自分のモデル)
var busy := false
## 「乗り物」の画面から飛び始める所
enum From { AIRPORT, AIR, DECK, WATER }
var from: int = From.AIRPORT
## 部品の設定画面を開いている間は、直すたびに機体を入れ替えない
var hold := false
var holder: Node            # 今直している画面

## 自動操縦 (離陸から着陸まで)。使っていなければ null
var pilot: PlanePilot
## 自動操縦の目的地 {name, ap (空港の番号)} か {name, lat, lon}。cruise = 巡航の高さ [m] (0 = 自動)
var dest := {}
var cruise := 0.0
## 自動操縦で、垂直に離着陸できる機体の離陸・着陸を垂直にする (別々に選べる)
var vertical_up := true
var vertical := true

var _keys := Vector2.ZERO
var _key_pedal := 0.0
var _voice := EngineVoice.new()
var _air := PlaneSound.new()
var _model: Node3D          # 読み込んだモデル (画面には写しを出す)
var _ana: AircraftAnalyzer
var _file := {}             # {"name", "path", "bytes"}
var _spec: AircraftSpec
var _again := Callable()
var _chase_new := true       # 追尾の視点を、今の機首の向きから始め直す
var _follow := 0.0
var _ship_ll := Vector3.ZERO
var _asleep := false
var _slept: Array = []
var _rw_t := 0.0
var _crash_t := -1.0
var _launch := false
var _job := 0
var _calc := -1


func _ready() -> void:
	add_child(_voice)
	add_child(_air)
	var cf := ConfigFile.new()
	if cf.load(SETTINGS) == OK:
		type = String(cf.get_value("flight", "type", type))
		control = clampi(int(cf.get_value("flight", "control", control)), 0, 2)
		hold_attitude = bool(cf.get_value("flight", "hold_attitude", true))
		touch_ui = bool(cf.get_value("flight", "touch_ui", true))
		from = clampi(int(cf.get_value("flight", "from", 0)), 0, 3)
		vertical_up = bool(cf.get_value("flight", "vertical_up", true))
		vertical = bool(cf.get_value("flight", "vertical", true))
		attitude = bool(cf.get_value("flight", "attitude", true))
		if type != "" and not known(type):
			type = "light"
		if type == "":
			record = VehicleLibrary.load_record(String(cf.get_value("flight", "record", "")))
			if record.is_empty() or record.get("deleted", false):
				record = {}
				type = "light"


func _exit_tree() -> void:
	rush = false
	if is_instance_valid(_model):
		_model.free()


func _remember() -> void:
	var cf := ConfigFile.new()
	cf.set_value("flight", "type", type)
	for k in ["control", "hold_attitude", "touch_ui", "attitude", "from", "space_from", "vertical_up", "vertical"]:
		cf.set_value("flight", k, get(k))
	cf.set_value("flight", "record", String(record.get("id", "")))
	cf.save(SETTINGS)


## 自動操縦の離陸 (up)・着陸を垂直にするか
func set_vertical(up: bool, on: bool) -> void:
	if up:
		vertical_up = on
	else:
		vertical = on
	_remember()


## 操縦のしかたを替える
func set_control(m: int) -> void:
	control = m
	if plane:
		plane.assist = m == Airplane.Ctl.COACH
		plane.set_control(m)
		message.emit(["操縦：補助つき（レバーは向きの変わる速さ。失速を防ぐ）", "操縦：直接（レバーは舵の角度そのもの）",
			"操縦：旋回半径（昇降舵で上下、補助翼で水平に旋回。100% で最小の半径）"][m])
	_remember()
	changed.emit()


func set_hold(on: bool) -> void:
	hold_attitude = on
	if plane:
		plane.hold_attitude = on
	_remember()


func set_attitude(on: bool) -> void:
	attitude = on
	_remember()


func set_touch_ui(on: bool) -> void:
	touch_ui = on
	_remember()


## 高度維持: 今の高さ (か h [m]) を保つ
func toggle_alt_hold(h := NAN) -> void:
	if plane == null:
		return
	if plane.on_ground:
		message.emit("高度維持は飛んでいる間に使えます")
		return
	plane.alt_hold = not plane.alt_hold or not is_nan(h)
	if plane.alt_hold:
		plane.alt_target = plane.global_position.y if is_nan(h) else h
	message.emit("高度維持 %d m" % roundi(plane.alt_target) if plane.alt_hold else "高度維持 切")
	changed.emit()


## 目的地を決める。空港の番号
func set_dest_airport(ap: int) -> void:
	dest = {"ap": ap, "name": String(Airports.airport(ap)["name"])}
	changed.emit()


## 世界の点 p を目的地にする。すぐそばに空港があれば、その空港
func set_dest_point(p: Vector3) -> void:
	# 水に降りられる機体は、空港のすぐ上でなければ、その地点の水面へ
	var l := Airports.nearest_airports(p, 1500.0 if floats() else 4000.0, 1)
	if not l.is_empty():
		set_dest_airport(int(l[0]["id"]))
		return
	var ll := Geo.to_latlon(p)
	dest = {"lat": ll.x, "lon": ll.y, "name": "選んだ地点"}
	changed.emit()


## 今の機体が水に浮けるか・水面からしか飛べないか
func floats() -> bool:
	return plane != null and not plane.spec.floats.is_empty()


static func water_only(s: AircraftSpec) -> bool:
	return not s.floats.is_empty() and s.wheels.is_empty()


func toggle_auto() -> void:
	if rocket():
		rocket_auto("")
		return
	if pilot:
		stop_auto("自動操縦をやめました。操縦はあなたに戻ります")
	else:
		start_auto()


## 離陸から着陸までの自動操縦を始める。目的地が無ければ、いちばん近い (今いる所ではない) 空港へ
func start_auto() -> void:
	if rocket():
		rocket_auto("home" if dest.has("lat") or dest.has("ap") else "")
		return
	if not active or plane == null or plane.wrecked or plane.in_water:
		message.emit("自動操縦は、飛行機に乗っている間に使えます")
		return
	var here := Airports.nearest_airports(plane.global_position, 6000.0, 1) if plane.on_ground else []
	if plane.on_ground and not plane.on_water and water_only(plane.spec):
		message.emit("この機体は車輪が無いので、水面から飛び立ちます。「出発」で水面を選んでください")
		return
	if dest.is_empty():
		for a in Airports.nearest_airports(plane.global_position, 400000.0, 60):
			if (here.is_empty() or a["id"] != here[0]["id"]) and a["dist"] > 15000.0 and a["runways"].any(func(r): return r.length() >= _need_run()):
				dest = {"ap": int(a["id"]), "name": String(a["name"])}
				break
	if dest.is_empty():
		message.emit("先に、自動操縦の目的地を選んでください")
		return
	var pl := PlanePilot.new()
	pl.cruise = cruise
	var strong := plane.lift != null and (plane.spec.heli or plane.spec.lift_thrust() > 1.05 * plane.spec.mass * AircraftSpec.G)
	pl.vertical = strong and (vertical or plane.spec.heli)
	pl.vertical_up = strong and (vertical_up or plane.spec.heli or not plane.on_ground)
	if dest.has("ap"):
		pl.to_airport(int(dest["ap"]))
		if not pl.vertical and pl.runways[0].length() < _need_run():
			message.emit("%s の滑走路は %d m で、この機体には短いかもしれません" % [dest["name"], roundi(pl.runways[0].length())])
	else:
		pl.to_point(dest["lat"], dest["lon"])
	if floats() and not pl.vertical and (water_only(plane.spec) or not dest.has("ap")):
		pl.runways = []
		pl.name = "%sの水面" % ("%s の近く" % dest["name"] if dest.has("ap") else "選んだ地点")
		pl.find_lane = func(p: Vector3): return find_lane(p, 15000.0 if dest.has("ap") else 4000.0, _need_run() * 1.3, true)
	if plane.on_water:
		var l := find_lane(plane.global_position, 0.0, _need_run() * 1.2, false)
		pl.line_p = plane.global_position
		pl.line_d = l.dir(0) if l else _flat(-plane.global_basis.z)
	elif plane.on_ground and not plane.on_deck and not pl.vertical_up and not _on_line(pl):
		# 滑走路の端にいない: いちばん近い空港の端に置き直す
		if here.is_empty():
			message.emit("離陸できる滑走路が近くにありません。「出発」で空港を選んでください" + ("（離陸を「垂直に上がる」にすれば、ここから飛べます）" if strong else ""))
			return
		start_airport(int(here[0]["id"]))
		_on_line(pl)
	if plane.on_deck:
		pl.line_p = plane.global_position
		pl.line_d = _flat(-plane.global_basis.z)
	pl.message.connect(func(t): message.emit(t))
	pl.finished.connect(_auto_done, CONNECT_DEFERRED)
	pilot = pl
	park = false
	pl.begin(plane)
	message.emit("自動操縦：%s へ。スティックを動かすと、手での操縦に戻ります" % pl.name)
	changed.emit()


func stop_auto(why := "") -> void:
	if pilot == null:
		return
	if plane:
		pilot.stop(plane)
		plane.reverse = false
		plane.spoiler = false
	pilot = null
	if why != "":
		message.emit(why)
	changed.emit()


## 自動操縦のこれから通る道 (海図に描く)。世界の (x, z)
func route() -> PackedVector2Array:
	if pilot == null or plane == null:
		return PackedVector2Array()
	var a := plane.global_position
	var b := Geo.to_world(pilot.lat, pilot.lon)
	return [Vector2(a.x, a.z), Vector2(b.x, b.z)]


func _auto_done(ok: bool) -> void:
	pilot = null
	park = ok
	changed.emit()


static func _flat(v: Vector3) -> Vector3:
	return Vector3(v.x, 0.0, v.z).normalized()


## 離陸と着陸に要る滑走路の長さ [m]
func _need_run() -> float:
	var v := plane.spec.v_rotate
	return clampf(v * v * 0.4, 500.0, 2500.0)


## 滑走路の上で、前に離陸できる長さが残っているか。残っていれば、その中心線を離陸の線にする
func _on_line(pl: PlanePilot) -> bool:
	var f := _flat(-plane.global_basis.z)
	for rw in Airports.near(plane.global_position, 6000.0):
		for e in 2:
			var d := rw.dir(e)
			var q := plane.global_position - rw.end(e)
			if d.dot(f) > 0.97 and absf(q.x * -d.z + q.z * d.x) < rw.width * 0.4 and rw.length() - (q.x * d.x + q.z * d.z) > minf(_need_run(), rw.length() * 0.6):
				pl.line_p = rw.end(e)
				pl.line_d = d
				return true
	return false


## ホバリング: その場で浮いて止まる。地上なら浮き上がる
func toggle_hover() -> void:
	if plane == null:
		return
	if plane.lift == null:
		message.emit("この機体には上向きのエンジンがありません（「乗り物」の「部品」で付けられます）")
		return
	if plane.spec.lift_thrust() < 1.02 * plane.spec.mass * AircraftSpec.G:
		message.emit("上向きの推力が重さより小さいので、ホバリングできません")
		return
	if pilot:
		stop_auto()
	plane.lift.hover = not plane.lift.hover
	if plane.lift.hover:
		park = false
		plane.alt_hold = false
		plane.lift.start_hover(plane)
		message.emit("ホバリング：手を離すと止まります。レバーで前後左右、X/Z（上昇・下降のボタン）で高さ")
	else:
		message.emit("ホバリングを切りました")
	changed.emit()


func auto_trim() -> void:
	if plane.on_ground:
		message.emit("自動トリムは飛んでいる間に使えます")
		return
	plane.auto_trim()
	message.emit("トリムを今の姿勢に合わせました")


func toggle_park() -> void:
	park = not park and plane.on_ground
	if plane.on_water:
		message.emit("錨を下ろしました。出力を上げると、上げて走り出します" if park else "錨を上げました")
		return
	message.emit("駐機ブレーキ" if park else "駐機ブレーキ解除" if plane.on_ground else "駐機ブレーキは地上で使えます")


func toggle_light() -> void:
	plane.landing_light = not plane.landing_light
	message.emit("着陸灯 点灯" if plane.landing_light else "着陸灯 消灯")


func craft_name() -> String:
	if type != "":
		return AircraftBuilder.TYPES.get(type, RocketBuilder.TYPES.get(type, type))
	return String(record.get("name", "自分の機体"))


# ---------------------------------------------------------------- 機体

## 内蔵の機体に替える
func choose(t: String) -> void:
	_peek = {}
	_job += 1
	type = t
	record = {}
	_spec = null
	_remember()
	_swap()


## 保存した自分の機体に替える
func choose_record(r: Dictionary) -> void:
	var m: Dictionary = r.get("model", {})
	_job += 1
	var job := _job
	var p := VehicleLibrary.model_path(m)
	var sync: VehicleSync = main.model_panel.sync
	if p == "" and sync:
		message.emit("モデルをダウンロードしています…")
		p = await sync.download_model(m)
		if job != _job:
			return
	if p == "":
		message.emit("「%s」のモデルがこのデバイスに見つかりません。「3Dモデルを開く」で同じファイルを開いてください" % r.get("name", ""))
		return
	await open_model(p, PackedByteArray(), String(m.get("name", p.get_file())), r)


## 次に開くモデルは、今の機体の設定をそのままにしてモデルだけ替える
var keep_settings := false


## モデルのファイルを開いて、形から性能を決める
func open_model(path: String, bytes: PackedByteArray, fname: String, rec := {}, kind := "plane") -> void:
	_peek = {}
	_job += 1
	var job := _job
	busy = true
	changed.emit()
	message.emit("読み込み中… " + fname)
	await get_tree().process_frame
	await get_tree().process_frame
	if job != _job:
		return
	var kept := keep_settings and rec.is_empty() and type == "" and not record.is_empty()
	if kept:
		rec = record.duplicate(true)
		rec["model"] = {}   # 保存するときに、新しいファイルを記録する
	keep_settings = false
	if rec.is_empty() and _flight_sim_file(path, bytes, fname):
		return
	ColladaLoader.scale_fix = []
	var m: Node3D
	if bytes.is_empty():
		m = ModelLoader.load_model(path)
		if m == null and not ModelLoader.last_error.contains("Blender"):
			bytes = FileAccess.get_file_as_bytes(path)
	if m == null and not bytes.is_empty():
		m = ModelLoader.load_from_buffer(bytes, fname, path.get_base_dir())
	ModelLoader.last_vehicle = {}
	if m == null:
		busy = false
		message.emit("読み込めませんでした: " + ModelLoader.last_error)
		changed.emit()
		return
	ModelLoader.add_auto_normal_maps(m, 512 if OS.has_feature("mobile") or OS.has_feature("web") else 1024)
	if is_instance_valid(_model):
		_model.free()
	_model = m
	_ana = AircraftAnalyzer.from_model(m)
	_file = {"name": fname, "path": path, "bytes": bytes}
	if rec.is_empty():
		rec = VehicleLibrary.new_record(kind)
		rec["name"] = fname.get_basename()
		rec["plane"] = {"craft": "rocket"} if kind == "spacecraft" else {}
	record = rec
	WindowGlow.apply(m, WindowCard.from_lights(rec.get("lights", {}) if rec.get("lights") is Dictionary else {}), not is_rocket(rec))
	GlowMaterials.register(m)
	type = ""
	Glyphs.can_show(String(record["name"]))
	await _analyze()
	if kept and _spec:
		message.emit("モデルを「%s」に替えました。設定はそのままです。「保存」を押すと残ります" % fname)


static func cfg_from(d: Dictionary) -> Dictionary:
	var c := AircraftAnalyzer.default_cfg()
	for k in ["span_m", "mass_t", "vmax_kn", "margin", "cg_shift"]:
		c[k] = float(d.get(k, 0.0))
	c["power"] = String(d.get("power", "auto"))
	c["rotation"] = ModelPanel._array_to_basis(d.get("rotation", []))
	c["rocket"] = (d.get("rocket", {}) as Dictionary).duplicate(true)
	c["as_is"] = bool(d.get("as_is", false))
	return c


## 自分の機体の設定を変えて計算し直す (span_m, mass_t, vmax_kn, power, rotation)
func edit(change: Dictionary) -> void:
	if type != "" or _ana == null or has_build():
		return
	var d: Dictionary = record.get("plane", {})
	for k in change:
		d[k] = change[k]
	record["plane"] = d
	await _analyze()


## 前に作ったフライトシムのファイル (ZIP・設定だけの .json) なら読む。違えば false
func _flight_sim_file(path: String, bytes: PackedByteArray, fname: String) -> bool:
	var ext := fname.get_extension().to_lower()
	if ext in ModelLoader.NATIVE and ext != "zip":
		return false
	var head := bytes.slice(0, 2)
	if bytes.is_empty():
		var f := FileAccess.open(path, FileAccess.READ)
		head = f.get_buffer(2) if f else PackedByteArray()
	if head.size() < 2:
		return false
	if head[0] == 0x7b:   # {
		if bytes.is_empty():
			bytes = FileAccess.get_file_as_bytes(path)
		var d = JSON.parse_string(bytes.get_string_from_utf8())
		if not PlaneConfig.is_config(d):
			return false
		busy = false
		if type != "" or _ana == null:
			message.emit("設定だけのファイルです。先に、その機体の 3D モデルを「3Dモデルを開く」で開いてください")
			changed.emit()
		else:
			edit_build(FlightSimPack.clean(d))
			message.emit("「%s」の設定を当てはめました" % d.get("name", fname))
		return true
	if head.get_string_from_ascii() != "PK":
		return false
	var tmp := ""
	if not bytes.is_empty():
		tmp = "user://import_flightsim.zip"
		var f := FileAccess.open(tmp, FileAccess.WRITE)
		if f == null:
			return false
		f.store_buffer(bytes)
		f.close()
		path = tmp
	var pack := FlightSimPack.is_pack(path)
	if pack:
		_import_pack(path, tmp)
	elif tmp != "":
		DirAccess.remove_absolute(tmp)
	return pack


func _import_pack(path: String, tmp: String) -> void:
	var job := _job
	message.emit("フライトシムの機体を読み込んでいます…")
	var sync: VehicleSync = main.model_panel.sync
	var work := func(): return FlightSimPack.import_zip(path)
	var r: Dictionary = await sync.threaded(work) if sync else work.call()
	if tmp != "":
		DirAccess.remove_absolute(tmp)
	if job != _job:
		return
	busy = false
	var t := "%d 機を読み込んで保存しました" % r.records.size()
	if not r.skipped.is_empty():
		t += "（モデルが無くて読めなかったもの: %s）" % "、".join(r.skipped)
	message.emit(t)
	if sync:
		sync.sync()
	changed.emit()
	if not r.records.is_empty():
		choose_record(r.records[0])


## 部品 (翼・舵・エンジンなど) で決めた機体か
func has_build() -> bool:
	return type == "" and not (record.get("plane", {}).get("build", {}) as Dictionary).is_empty()


## 部品の設定を替えて計算し直す
func edit_build(c: Dictionary) -> void:
	if type != "" or _ana == null:
		return
	var d: Dictionary = record.get("plane", {})
	d["build"] = c
	record["plane"] = d
	await _analyze()


## モデルの形から決めた機体を、部品の設定に直したもの
func auto_build() -> Dictionary:
	if type != "" or _ana == null or busy:
		return {}
	busy = true
	changed.emit()
	var a := _ana
	a.cfg = cfg_from(record.get("plane", {}))
	var out := []
	var id := WorkerThreadPool.add_task(func(): out.append(a.analyze()))
	while not WorkerThreadPool.is_task_completed(id):
		await get_tree().process_frame
	WorkerThreadPool.wait_for_task_completion(id)
	busy = false
	changed.emit()
	if out[0] == null:
		message.emit("モデルの形から翼が見つかりませんでした。「向き」を直すか、「部品」のページで翼を足してください")
		return {}
	return PlaneConfig.from_spec(out[0], String(record.get("name", "")))


## 今の置き方に、機体の座標で r を足して回す
func turn_model(r: Basis) -> void:
	var c := cfg_from(record.get("plane", {}))
	edit({"rotation": ModelPanel._basis_to_array(r * (c["rotation"] as Basis))})


func spec() -> AircraftSpec:
	return plane.spec if plane else _spec


func _analyze() -> void:
	_job += 1
	var job := _job
	busy = true
	changed.emit()
	var a := _ana
	a.cfg = cfg_from(record.get("plane", {}))
	var out := []
	var build := (record.get("plane", {}).get("build", {}) as Dictionary).duplicate(true)
	# 前の計算がまだ動いていたら終わるのを待つ (同じ三角形と設定を使う)
	while _calc >= 0:
		await get_tree().process_frame
		if job != _job:
			return
	var ship_name := String(record.get("name", ""))
	if not RocketBuilder.is_tb3(ship_name) and RocketBuilder.is_tb3(String(record.get("model", {}).get("name", _file.get("name", "")))):
		ship_name = "Thunderbird3"
	var space := is_rocket(record)
	_calc = WorkerThreadPool.add_task(func(): out.append(RocketBuilder.from_model(a._tris, ship_name, a.cfg) if space
		else a.analyze() if build.is_empty() else PlaneConfig.to_spec(build, a)))
	while not WorkerThreadPool.is_task_completed(_calc):
		await get_tree().process_frame
	WorkerThreadPool.wait_for_task_completion(_calc)
	_calc = -1
	if job != _job:
		return
	busy = false
	_spec = out[0]
	if _spec == null:
		message.emit("この形はロケットとして読めませんでした" if space else "この設定には主翼も上向きのエンジン（ローター）もないので、飛べません" if not build.is_empty()
			else "モデルの形から翼が見つかりませんでした。「向き」のボタンで直せることがあります")
		changed.emit()
		return
	_spec.name = String(record.get("name", ""))
	_remember()
	_swap()


## 自分の機体を保存する (「乗り物」の一覧・同期にも入る)
func save_model(nm: String) -> bool:
	if type != "" or _file.is_empty():
		return false
	record["name"] = nm if nm.strip_edges() != "" else String(record.get("name", "飛行機"))
	record["kind"] = kind_of(record)
	var f := _file
	var sync: VehicleSync = main.model_panel.sync
	if String(record.get("model", {}).get("sha256", "")) == "":
		var work := func(): return VehicleLibrary.store_model(f["name"], f["path"], f["bytes"])
		record["model"] = await sync.threaded(work) if sync else work.call()
	var ok := VehicleLibrary.save_record(record)
	if ok:
		_remember()
		if sync:
			sync.sync()
	changed.emit()
	return ok


func _build() -> Array:
	lights = null
	if RocketBuilder.TYPES.has(type):
		return RocketBuilder.build(type)
	if type != "":
		return AircraftBuilder.build(type)
	if _spec == null or _model == null:
		return []
	var vis := Node3D.new()
	var m: Node3D = _model.duplicate()
	m.transform = _spec.model_transform
	GlowMaterials.register(m, true)
	vis.add_child(m)
	if _spec.rocket:
		# 船と同じように、光る面 (航行灯・窓) とエリアライトの Empty が、まわりを照らす
		lights = VehicleLights.attach(m, vis, GraphicsQuality.value("lights"))
		if lights:
			lights.set_strength(_spec.rocket.lamp_w, _spec.rocket.lamp_k)
			lights.set_sun_elevation(main.sky.lamp_elevation_deg())
	return [vis, _spec]


## 飛んでいれば、同じ場所で機体を入れ替える
func _swap() -> void:
	if hold:
		changed.emit()
		return
	if active and _again.is_valid():
		_again.call()
	changed.emit()


func swap() -> void:
	_swap()


## 機体を作って世界に置く (場所はこのあと決める)
func _make() -> bool:
	if type == "" and _spec == null:
		if busy:
			return false
		if not record.is_empty() and String(record.get("model", {}).get("sha256", "")) != "":
			choose_record(record)
			return false
		type = "light"
	var r := _build()
	if r.is_empty():
		return false
	_leave_space()
	var old := plane
	var p: Airplane = (Rocket.new(r[1]) if r[1].rocket.gravity.is_empty() else GravityShip.new(r[1])) if r[1].rocket else Airplane.new(r[1])
	p.name = "Airplane"
	p.ocean = main.ocean
	p.terrain = main.terrain
	p.get_deck = _deck_at
	p.assist = control == Airplane.Ctl.COACH
	p.hold_attitude = hold_attitude
	p.set_control(control)
	main.add_child(p)
	p.set_visual(r[0])
	p.message.connect(func(t): message.emit(t))
	p.crashed.connect(_on_crash)
	p.fx.boom.connect(_air.boom)
	p.touched_down.connect(_on_touch)
	if p.lift:
		p.lift.climb = 0.0
	_track(false)      # 前の機体の航跡をやめる
	plane = p
	if old:
		old.queue_free()
	if p is Rocket:
		main.space.watch(p)
		_add_arms(p)
		main.underwater.craft_len = p.spec.length
		if p is GravityShip:
			p.bed_at = main.underwater._floor_at
	else:
		main.underwater.craft_len = 0.0
	return true


# ---------------------------------------------------------------- 出発

func set_from(w: int) -> void:
	from = w
	_remember()


## 選んである機体で、すぐ飛び始める (「乗り物」の画面から)。計算や読み込みの途中なら、終わるのを待つ
func start_from(w: int) -> void:
	while busy or hold:
		await get_tree().process_frame
	if picked_rocket():
		start_space(w)
		return
	if type == "" and _spec == null:
		message.emit("この機体はまだ飛べません。「部品」のページで主翼を確かめてください")
		return
	var v: Node3D = main.vehicle()
	if w == From.DECK and not deck_info().is_empty():
		start_deck()
		return
	if w == From.WATER:
		if (AircraftBuilder.floats(type) if type != "" else not _spec.floats.is_empty()):
			start_water(v.global_position)
			return
		message.emit("この機体は水に浮けないので、空港から始めます。「部品」の「水に浮かべる」でフロートを付けられます")
		w = From.AIRPORT
	if w == From.AIRPORT:
		# いちばん近い空港。ただし、この機体が走りきれる長さの滑走路がある所
		var sp := AircraftBuilder.build(type) if type != "" else []
		var vr: float = (sp[1] if type != "" else _spec).v_rotate
		if not sp.is_empty():
			sp[0].free()
		var need := clampf(vr * vr * 0.4, 500.0, 2500.0)
		var l := Airports.nearest_airports(v.global_position, 300000.0, 60)
		for a in l:
			if a["runways"].any(func(r): return r.length() >= need):
				start_airport(int(a["id"]))
				return
		message.emit("近くに空港がないので、空中から始めます")
	var f := -v.global_basis.z
	start_air(v.global_position, 1000.0, Vector3(f.x, 0.0, f.z).normalized() if Vector2(f.x, f.z).length() > 0.1 else Vector3.FORWARD)


## 空港 (Airports の番号) の、向かい風になる滑走路の端から。長さが足りるいちばん長い滑走路
func start_airport(ap: int) -> void:
	if picked_rocket():
		var l := Airports.runways_of(ap)
		if not l.is_empty():
			# 滑走路の横に発射台を置く
			var d: Vector3 = l[0].dir(0)
			var ll := Geo.to_latlon(l[0].end(0).lerp(l[0].end(1), 0.5) + Vector3(-d.z, 0.0, d.x) * 400.0)
			start_pad(ll.x, ll.y, String(Airports.airport(ap)["name"]))
		return
	_again = start_airport.bind(ap)
	if not _make():
		return
	var rws := Airports.runways_of(ap)
	if rws.is_empty():
		return
	var rw: Airports.Runway = rws[0]
	if water_only(plane.spec):
		start_water(rw.end(0).lerp(rw.end(1), 0.5), 15000.0)
		return
	_go_near(rw.end(0))
	var w: Vector3 = main.ocean.wind_velocity()
	var e := 0 if rw.dir(0).dot(w) <= rw.dir(1).dot(w) else 1
	plane.set_runways(Airports.near(rw.end(0), 6000.0))
	plane.place_on_runway(rw, e)
	_begin()
	var a := Airports.airport(ap)
	if plane.spec.heli:
		message.emit("%s です。出力を上げると浮き上がります。J でホバリング" % a["name"])
		return
	message.emit("%s 滑走路 %s。出力を上げて、%d ノットで機首を上げてください" % [a["name"], Airports.runway_name(rw, e), roundi(plane.spec.v_rotate * 1.943844)])


## p のそばの水面に浮かべて始める。遠い所は、地形が届くまで待ってから場所を探す
func start_water(p: Vector3, reach := 6000.0) -> void:
	if picked_rocket():
		start_pad_at(p)
		return
	_again = start_water.bind(p, reach)
	if not _make():
		return
	if plane.floats == null:
		message.emit("この機体は水に浮けません。「乗り物」の「部品」でフロートか艇体を付けられます")
		start_air(p)
		return
	_go_near(p)
	p = _again.get_bound_arguments()[0]
	var a := plane
	a.place_in_air(Vector3(p.x, 60.0, p.z), Vector3.FORWARD, a.spec.v_approach)
	a.set_physics_process(false)
	_begin()
	var lane: Airports.Runway = null
	for i in 25:
		lane = find_lane(_again.get_bound_arguments()[0], reach, _need_run() * 1.2, false, i < 20)
		if lane:
			break
		message.emit("出発できる水面を探しています…")
		await get_tree().create_timer(0.4).timeout
		if a != plane or not active:
			return
	a.set_physics_process(true)
	if lane == null:
		message.emit("近くに広い水面が見つからないので、空中から始めます")
		p = _again.get_bound_arguments()[0]
		start_air(p)
		return
	a.place_on_water(lane.end(0), lane.dir(0))
	set_view(view, true)
	park = true
	message.emit("水の上です。出力を上げて走り、%d ノットで機首を上げてください。P で錨" % roundi(a.spec.v_rotate * 1.943844))
	changed.emit()


## p から reach [m] までで、長さ run の間ずっと水面の、風に向かって走れる所。Runway の形で返す (番号 -1)。無ければ null。
## land: 着水に使う (手前の地形が低い所だけ)。known: 地形がまだ届いていない所は使わない
func find_lane(p: Vector3, reach: float, run: float, land: bool, known := true) -> Airports.Runway:
	var t: Object = main.terrain
	var wind: Vector3 = main.ocean.wind_velocity()
	var into := atan2(-wind.x, wind.z) if wind.length() > 1.5 else NAN
	if is_nan(into):
		var f := -plane.global_basis.z
		into = atan2(f.x, -f.z)
	var wet := func(q: Vector3) -> int:       # 1 水、0 陸、-1 分からない
		var h: float = t.height_at(q)
		if is_nan(h):
			return -1
		if h <= 0.0:
			return 1
		var lake: float = t.water_level_at(q) if t is Terrain else NAN
		return 1 if lake > 0.3 and absf(lake - h) < 3.0 else 0
	var s: Ship = main.ship
	var half := 35.0 + plane.spec.span * 0.5
	var rings := [0.0]
	var r := 200.0
	while r < reach:
		rings.append(r)
		r *= 1.45
	for ring: float in rings:
		for i in (1 if ring == 0.0 else 14):
			var a0 := TAU * i / 14.0 + ring
			var q := p + Vector3(sin(a0), 0.0, -cos(a0)) * ring
			q.y = 0.0
			if wet.call(q) == 0:
				continue
			for turn in [0.0, 0.5, -0.5, 1.0, -1.0, 1.6, -1.6, 2.4, -2.4, PI]:
				var d := Vector3(sin(into + turn), 0.0, -cos(into + turn))
				var side := Vector3(-d.z, 0.0, d.x)
				var ok := true
				var x := 0.0
				while ok and x <= run:
					for o in [0.0, half, -half]:
						var w: int = wet.call(q + d * x + side * o)
						if w == 0 or w < 0 and known:
							ok = false
							break
					x += minf(60.0, run * 0.1)
				if ok and land:
					# 降りてくる道の下に、高い所が無いこと
					for k in range(1, 9):
						var h: float = t.height_at(q - d * 400.0 * k)
						if not is_nan(h) and h > 400.0 * k * 0.04 - 5.0:
							ok = false
							break
				if ok and not _asleep and s and s.visible:
					var c := s.global_position - q
					var along := clampf(c.dot(d), 0.0, run)
					ok = Vector2(c.x - d.x * along, c.z - d.z * along).length() > s.hull_length * 0.6 + half + 20.0
				if ok:
					var rw := Airports.Runway.new()
					rw.id = -1
					var e := q + d * run
					var la := Geo.to_latlon(q)
					var lb := Geo.to_latlon(e)
					rw.lat1 = la.x
					rw.lon1 = la.y
					rw.lat2 = lb.x
					rw.lon2 = lb.y
					var lev: float = t.height_at(q)
					rw.h1 = maxf(lev, 0.0) if not is_nan(lev) else 0.0
					rw.h2 = rw.h1
					rw.width = half * 2.0
					return rw
	return null


## p の上空 h [m] から、向き dir へ水平に
func start_air(p: Vector3, h := 1000.0, dir := Vector3(0, 0, -1)) -> void:
	if picked_rocket():
		start_pad_at(p)
		return
	_again = start_air.bind(p, h, dir)
	if not _make():
		return
	_go_near(p)
	# 遠い所なら原点ごと移った。geo_rebase が _again の場所を直しているので、それを使う
	p = _again.get_bound_arguments()[0]
	var g: float = main.terrain.height_at(p)
	var y := maxf(h, (0.0 if is_nan(g) else g) + 500.0)
	plane.place_in_air(Vector3(p.x, y, p.z), dir, maxf(plane.spec.stall_clean * 1.7, minf(0.55 * plane.spec.vmax, 300.0)))
	_begin()


## 自分の船の飛行甲板の後ろの端から、艦首へ
func start_deck() -> void:
	if picked_rocket():
		start_pad_here()
		return
	var d := deck_info()
	if d.is_empty():
		message.emit("この船には飛行甲板が見つかりません")
		return
	_again = start_deck
	if not _make():
		return
	_wake()
	var s: Ship = main.ship
	var sp := plane.spec
	var z := minf(float(d["z1"]) - 0.6 * sp.length, float(d["z0"]) + maxf(sp.length * 2.0, 0.9 * (float(d["z1"]) - float(d["z0"]))))
	var p: Vector3 = s.global_transform * Vector3(0.0, d["y"], z)
	if Vector2(p.x, p.z).length() > Geo.REBASE_DIST:
		main.rebase_world(p)
		p = s.global_transform * Vector3(0.0, d["y"], z)
	plane.place_on_ground(p, -s.global_basis.z, s.linear_velocity, p.y)
	plane.on_deck = true
	_launch = true
	_begin()
	message.emit("飛行甲板です。出力を全開にすると、カタパルトで押し出します")


## 自分の船の飛行甲板 {y, z0, z1, half} (無い・短すぎるなら空)
func deck_info() -> Dictionary:
	var d: Dictionary = main.guns.deck.flight_deck if main.guns and main.guns.deck else {}
	return d if not d.is_empty() and float(d["z1"]) - float(d["z0"]) > 60.0 and float(d["half"]) > 5.0 else {}


func _go_near(p: Vector3) -> void:
	if Vector2(p.x, p.z).length() > Geo.REBASE_DIST:
		main.rebase_world(p)


func _begin() -> void:
	pilot = null
	_tries = 1 if resuming else 0
	_steady = 0.0
	var first := not active
	active = true
	_crash_t = -1.0
	_chase_new = true
	_rw_t = 0.0
	_keys = Vector2.ZERO
	_key_pedal = 0.0
	park = plane.on_ground and not plane.on_deck
	if plane.spec.power_kind == AircraftSpec.Power.PROP and not plane.on_ground:
		plane.throttle = maxf(plane.throttle, 0.3)
	main.enter_flight(first)
	set_view(view if not first else 0, true)
	_remember()
	changed.emit()


## 今の出発をもう一度
func restart() -> void:
	if _again.is_valid():
		_again.call()


## 船に戻る
func leave() -> void:
	if not active:
		return
	stop_auto()
	_leave_space()
	_drop_pad()
	active = false
	kept = {}
	FlightMemory.clear()
	_track(false)
	main.underwater.craft_len = 0.0
	rush = false
	_voice.stop()
	_air.stop()
	if _asleep:
		_go_near(Geo.to_world(_ship_ll.x, _ship_ll.y))   # 先に世界の原点を船の所へ
	_wake()
	if plane:
		plane.queue_free()
		plane = null
	_go_near(main.ship.global_position)
	main.leave_flight()
	main.load_late_ship.call_deferred()
	changed.emit()


# ---------------------------------------------------------------- 前回の続き

## 前に閉じた (落ちた) ときの飛行で、まだ続きを始めていないもの
var kept := {}
## 続きを始める用意をしている間は、覚え書きを上書きしない
var resuming := false
var _tries := 0
var _steady := 0.0


## 今の様子を覚える (main が 5 秒ごとと、閉じる・裏に回るときに呼ぶ)。ending: ふつうに閉じる
func remember_now(ending := false) -> void:
	if resuming:
		if ending and not kept.is_empty():
			kept["tries"] = 0
			FlightMemory.write(kept)
		return
	if not active or not is_instance_valid(plane) or not plane.is_inside_tree() or not plane.global_position.is_finite():
		return
	var d := FlightMemory.capture(plane)
	var rk := rocket()
	if rk:
		_capture_rocket(rk, d)
	d["tries"] = 0 if ending else _tries
	d["type"] = type
	d["id"] = String(record.get("id", ""))
	if type == "" and int(record.get("rev", 0)) <= 0:   # まだ保存していない機体: 設定ごと。モデルは元のファイルから
		d["record"] = record
		d["file"] = [_file.get("name", ""), _file.get("path", "")]
	d["name"] = craft_name()
	d["park"] = park
	d["view"] = view
	d["dest"] = dest
	d["cruise"] = cruise
	d["auto"] = pilot != null and pilot.phase != PlanePilot.Phase.ROLLOUT
	FlightMemory.write(d)


## 起動したとき: 前回の飛行があれば返す (無い・前に続けてすぐ落ちたなら空)
func take_last() -> Dictionary:
	kept = FlightMemory.read()
	var n := int(kept.get("tries", 0))
	if kept.is_empty() or n == 0:
		return kept
	if n == 1:
		message.emit("前回は飛行の続きを始めてすぐ落ちたようなので、船から始めます。「飛行機」の「前回の続きから飛ぶ」で続けられます")
		kept["tries"] = 2   # このお知らせは 1 回だけ
		FlightMemory.write(kept)
	return {}


## 前回の続きから飛ぶ
func resume_last() -> void:
	if kept.is_empty() or resuming:
		return
	resuming = true
	var d := kept
	d["tries"] = 1
	FlightMemory.write(d)
	message.emit("「%s」で、前回の続きを用意しています…" % d.get("name", "飛行機"))
	changed.emit()
	var ok: bool = await _load_kept(d)
	if ok and not active:
		ok = await _place_kept(d)
	resuming = false
	if active:
		kept = {}
	elif not ok:
		d["tries"] = 2   # 起動のたびに同じ失敗をしない。ボタンからはまた試せる
		FlightMemory.write(d)
	changed.emit()


func _load_kept(d: Dictionary) -> bool:
	var t := String(d.get("type", ""))
	if t != "":
		if not known(t):
			return false
		choose(t)
		return true
	var id := String(d.get("id", ""))
	var r := VehicleLibrary.load_record(id)
	if not r.is_empty() and not r.get("deleted", false):
		await choose_record(r)
	else:
		var f: Array = d.get("file", ["", ""])
		if not d.get("record") is Dictionary or not FileAccess.file_exists(f[1]):
			message.emit("前回の機体「%s」が見つからないので、続きから飛べません" % d.get("name", ""))
			return false
		await open_model(f[1], PackedByteArray(), f[0], d.record)
	return type == "" and String(record.get("id", "")) == id and _spec != null and not busy


func _place_kept(d: Dictionary) -> bool:
	if picked_rocket():
		_place_rocket(d)
		return active
	var at := String(d.get("where", "air"))
	if at == "deck":
		start_deck()
		if active:
			return true
	if not _make():
		return false
	_go_near(Geo.to_world(d.lat, d.lon))
	var p := Geo.to_world(d.lat, d.lon)
	p.y = d.alt
	var b: Basis = d.basis
	var fw := _flat(-b.z)
	if fw == Vector3.ZERO:
		fw = Vector3.FORWARD
	if at == "wreck" or at == "deck" or at == "water" and plane.floats == null:
		start_air(p, 1000.0, fw)   # 壊れた・降りていた船がもう無い: 同じ所の上空から
		return true
	_again = start_air.bind(p, maxf(p.y, 1000.0), fw)
	if at == "water":
		_again = start_water.bind(p, 6000.0)
	elif at == "ground":
		var l := Airports.nearest_airports(p, 6000.0, 1)
		if not l.is_empty():
			_again = start_airport.bind(int(l[0]["id"]))
	var a := plane
	a.set_runways(Airports.near(p, 6000.0))
	FlightMemory.apply_air(a, d, p)
	a.on_ground = at != "air"
	a.set_physics_process(false)
	_begin()
	dest = d.get("dest", {})
	cruise = float(d.get("cruise", 0.0))
	set_view(int(d.get("view", 0)), true)
	# 地面が近ければ、地形が届くまでその場で止めておく (滑走路の高さは初めから分かっている)
	if at == "water" or is_nan(a._runway_height(p)) and (at == "ground" or float(d.get("agl", 0.0)) < 600.0):
		var t := 0.0
		while t < 12.0 and is_nan(main.terrain.height_at(a.global_position)):
			await get_tree().create_timer(0.25).timeout
			t += 0.25
			if a != plane or not active:
				return true
	p = a.global_position   # 待つ間に世界の原点が動いていることがある
	var v: Vector3 = d.vel
	if at == "ground":
		# 姿勢はそのまま、地面からの高さを合わせる (脚の無い機体もあるので、置き直さない)
		a.global_position.y = a._surface(Vector3(p.x, p.y + 5.0, p.z))[0] + float(d.get("height", 0.0))
		a.reset_physics_interpolation()
	elif at == "water":
		a.place_on_water(p, fw)
		if v.length() < 5.0:
			a.linear_velocity = Vector3(v.x, 0.0, v.z)
	if at != "air":
		FlightMemory.apply_controls(a, d)
		if at == "water" and v.length() >= 5.0:
			a.throttle = 0.0   # 滑走の途中の姿勢は作り直せないので、止まった所から
			a.spool = 0.0
	else:
		FlightMemory.apply_controls(a, d)   # _begin が出力を変えることがある
	park = bool(d.get("park", false)) or at == "water" and a.throttle < 0.02
	a.set_physics_process(true)
	if d.get("auto", false):
		start_auto()
	message.emit("前回の続きから飛びます")
	return true


# ---------------------------------------------------------------- 船を眠らせる・起こす

func _sleepers() -> Array:
	return [main.autopilot, main.tug_crew, main.water_fx, main.damage_fx, main.guns, main.air,
		main.sonar, main.torpedoes, main.horn_signals]


var _dozing := false
var _doze_froze := false


## 自分の船の計算を、離れ具合に合わせて減らす。船の計算は飛行機よりずっと重く、飛行中の計算の 6〜7 割を占めていた。
## 止まっている船は休ませ、走っている船 (自動航行など) は走らせたまま水の力を 3 回に分けて計算する
func _ease_ship(dist: float) -> void:
	var s: Ship = main.ship
	s.lite = dist > DOZE_R
	# 起こすのは少し近づいてから (境目で行ったり来たりしないように)
	if _dozing:
		if dist < DOZE_R * 0.8 or s.throttle_cmd != 0.0 or s.flooding.active:
			_undoze()
	elif dist > DOZE_R and s.throttle_cmd == 0.0 and Vector2(s.linear_velocity.x, s.linear_velocity.z).length() < 1.5 \
			and not s.flooding.active:
		_dozing = true
		_doze_froze = s.freeze
		# 波で傾いた途中で止まらないように、水平にしておく
		if s.is_inside_tree():
			s.global_basis = Basis(Vector3.UP, s.global_rotation.y)
		s.linear_velocity = Vector3.ZERO
		s.angular_velocity = Vector3.ZERO
		s.freeze = true
		s.set_physics_process(false)
		main.water_fx.process_mode = Node.PROCESS_MODE_DISABLED


func _undoze() -> void:
	main.ship.lite = false
	if not _dozing:
		return
	_dozing = false
	var s: Ship = main.ship
	s.freeze = _doze_froze
	s.set_physics_process(true)
	main.water_fx.process_mode = Node.PROCESS_MODE_INHERIT
	main.water_fx.set_ship(s)


func _sleep() -> void:
	if _asleep:
		return
	_undoze()
	_asleep = true
	var s: Ship = main.ship
	var ll := Geo.to_latlon(s.global_position)
	_ship_ll = Vector3(ll.x, ll.y, s.global_rotation.y)
	_slept.clear()
	_still(s)
	for n in _sleepers():
		if n:
			_slept.append([n, n.process_mode])
			n.process_mode = Node.PROCESS_MODE_DISABLED
			if n is Node3D:
				n.visible = false


## 船の剛体は、止める (freeze) だけにする。木から外すように止めると、起こしたときに回転が跳ねる
func _still(s: Ship) -> void:
	s.freeze = true
	s.set_physics_process(false)
	s.set_process(false)
	s.visible = false


## 飛んでいる間に船が入れ替わった
func ship_replaced() -> void:
	if _asleep:
		_still(main.ship)


func _wake() -> void:
	_undoze()
	if not _asleep:
		return
	_asleep = false
	main.load_late_ship.call_deferred()
	for e in _slept:
		if is_instance_valid(e[0]):
			e[0].process_mode = e[1]
			if e[0] is Node3D:
				e[0].visible = true
	_slept.clear()
	# 遠くにいる間は座標の誤差がたまるので、覚えた緯度経度に置き直す
	var s: Ship = main.ship
	var p := Geo.to_world(_ship_ll.x, _ship_ll.y)
	var xf := Transform3D(Basis(Vector3.UP, _ship_ll.z), Vector3(p.x, s.global_position.y, p.z))
	s.freeze = false
	s.set_physics_process(true)
	s.set_process(true)
	s.visible = true
	s.global_transform = xf
	PhysicsServer3D.body_set_state(s.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, xf)
	s.linear_velocity = Vector3.ZERO
	s.angular_velocity = Vector3.ZERO
	s.reset_physics_interpolation()
	main.water_fx.set_ship(s)   # 船のまわりの波は、遠くにいた間の座標を忘れて作り直す
	main.ocean.track_wake(s, s.hull_beam, s.hull_length)
	_wake_mine = false


## 眠っている船の場所 (緯度, 経度, 向き)。起きていれば空
func sleeping_ship() -> Variant:
	return _ship_ll if _asleep else null


## 点 p の真下が自分の船の飛行甲板なら、その高さと速さ (Airplane.get_deck)
func _deck_at(p: Vector3) -> Dictionary:
	if _asleep:
		return {}
	var d := deck_info()
	if d.is_empty():
		return {}
	var s: Ship = main.ship
	var q := s.global_transform.affine_inverse() * p
	if absf(q.x) > float(d["half"]) or q.z < float(d["z0"]) or q.z > float(d["z1"]):
		return {}
	var on := s.global_transform * Vector3(q.x, d["y"], q.z)
	var span := float(d["z1"]) - float(d["z0"])
	return {"y": on.y, "vel": s.linear_velocity + s.angular_velocity.cross(on - s.global_position),
		"wire": not _launch and q.z > float(d["z0"]) + 0.45 * span}


# ---------------------------------------------------------------- 毎コマ

func _physics_process(delta: float) -> void:
	if not active or plane == null:
		return
	if plane is Rocket:
		_fly_rocket(delta)
		return
	if plane.floats:
		if (park and plane.on_water) != is_finite(plane.anchor.x):
			plane.drop_anchor(park and plane.on_water)
		_dry_t = 0.0 if plane.on_water else _dry_t + delta
		_track(plane.on_water or _wake_mine and _dry_t < 15.0)
	if _tries > 0:
		_steady += delta
		if _steady > FlightMemory.STABLE:
			_tries = 0
	plane.rough = 0.1 + 0.1 * main.weather.cloud + 0.12 * main.weather.rain_here if main.weather else 0.0
	rush = plane.linear_velocity.length() * TimeWarp.now > (RUSH_V if not rush else RUSH_V * 0.9)
	_control(delta)
	if pilot:
		if plane.stick.length() > 0.35 or plane.pedal != 0.0 and not plane.on_ground and absf(plane.pedal) > 0.5:
			stop_auto("手での操縦に戻しました")
		elif not TimeWarp.plane_held:
			pilot.step(plane, delta)
	_rw_t -= delta
	if _rw_t <= 0.0:
		_rw_t = 2.0
		plane.set_runways(Airports.near(plane.global_position, 6000.0))
	var s: Ship = main.ship
	var dist := s.global_position.distance_to(plane.global_position)
	if not _asleep and dist > SLEEP_R:
		_sleep()
	elif not _asleep:
		_ease_ship(dist)
	else:
		var p := Geo.to_world(_ship_ll.x, _ship_ll.y)
		if Vector2(p.x - plane.global_position.x, p.z - plane.global_position.z).length() < WAKE_R:
			_wake()
	# カタパルト: 残りの甲板で、離陸に足りる速さ (甲板に対して) まで押す
	plane.push = 0.0
	if _launch:
		if plane.on_deck and plane.throttle > 0.9:
			var fw := -plane.global_basis.z
			var rel := (plane.linear_velocity - s.linear_velocity).dot(fw)
			var want := plane.spec.v_rotate * 1.35
			var d := deck_info()
			var run := maxf((float(d["z1"]) - float(d["z0"])) * 0.6, 40.0)
			if rel < want:
				plane.push = want * want / (2.0 * run)
		elif not plane.on_ground and plane.agl > 8.0:
			_launch = false


var _wake_mine := false
var _dry_t := 0.0


## 水面の航跡を、飛行機が引くか船が引くか
func _track(mine: bool) -> void:
	if mine == _wake_mine:
		return
	_wake_mine = mine
	if mine and plane is Rocket:
		var h := (plane as Rocket).hydro
		var long := h.half1 * 2.0
		main.ocean.track_wake(plane, minf(h.half2 * 1.6, long), long)
		main.ocean.set_near_target(plane, long * 0.75 + 6.0)
	elif mine:
		var f := plane.spec.floats[0]
		main.ocean.track_wake(plane, 2.0 * absf(f.pos.x) + f.beam, f.bow + f.aft)
	else:
		if plane is Rocket:
			main.ocean.set_near_target(main.ship, maxf(main.ship.hull_length, main.ship.hull_beam) * 0.75 + 6.0)
		if not _asleep:
			main.ocean.track_wake(main.ship, main.ship.hull_beam, main.ship.hull_length)


func _control(delta: float) -> void:
	var p := plane
	var free := not (get_viewport().gui_get_focus_owner() is LineEdit)
	var k := Vector2.ZERO
	var ped := 0.0
	var brk := touch_brake
	if free:
		k.x = _axis([KEY_A, KEY_LEFT], [KEY_D, KEY_RIGHT])
		k.y = _axis([KEY_W, KEY_UP], [KEY_S, KEY_DOWN])
		ped = _axis([KEY_Q, KEY_COMMA], [KEY_E, KEY_PERIOD])
		var t := _axis([KEY_CTRL, KEY_PAGEDOWN], [KEY_SHIFT, KEY_PAGEUP])
		var up := clampf(_axis([KEY_Z], [KEY_X]) + touch_climb, -1.0, 1.0)
		if p.lift:
			if p.spec.heli:
				up = clampf(up + t, -1.0, 1.0)
			var busy_up := p.lift.on() or p.spec.heli and p.alt_hold
			p.lift.climb = up if busy_up else 0.0
			if p.spec.heli:
				t = 0.0 if busy_up else up * 0.6
			elif not busy_up and pilot == null:
				p.lift.lever = clampf(p.lift.lever + up * delta * 0.35, 0.0, 1.0)
		if pilot == null:
			p.throttle = clampf(p.throttle + t * delta * 0.55, 0.0, 1.0)
		var tr := _axis([KEY_H], [KEY_Y])
		if tr != 0.0:
			p.nudge_trim(tr * delta * 0.35)
		brk = brk or Input.is_key_pressed(KEY_B) or Input.is_key_pressed(KEY_SPACE)
	# キーは入 / 切なので、少しずつ倒す
	_keys.x = move_toward(_keys.x, k.x, delta * (3.0 if k.x != 0.0 else 6.0))
	_keys.y = move_toward(_keys.y, k.y, delta * (2.2 if k.y != 0.0 else 6.0))
	_key_pedal = move_toward(_key_pedal, ped, delta * (2.0 if ped != 0.0 else 5.0))
	p.stick = (_keys + touch_stick).clamp(-Vector2.ONE, Vector2.ONE)
	p.pedal = clampf(_key_pedal + touch_pedal, -1.0, 1.0)
	var rev := touch_reverse or free and Input.is_key_pressed(KEY_N)
	p.reverse = rev and (p.on_ground or p.reverse)
	if brk or rev or p.throttle > 0.02 or p.lift and p.lift.lever > 0.02:
		park = false
	p.brake = brk or park


static func _axis(neg: Array, pos: Array) -> float:
	var v := 0.0
	for k in neg:
		if Input.is_key_pressed(k):
			v = -1.0
	for k in pos:
		if Input.is_key_pressed(k):
			return v + 1.0
	return v


func _process(delta: float) -> void:
	if not active or plane == null:
		return
	if plane is Rocket:
		_show_rocket(delta)
		return
	if plane.parts:
		plane.parts.update()
	if plane.lights:
		plane.lights.update(delta, plane)
	if plane.extras:
		plane.extras.update(delta, plane)
	if plane.fx:
		plane.fx.update(delta, plane, clampf(maxf(main.weather.cloud, main.weather.rain * 1.5), 0.0, 1.0) if main.weather else 0.3)
	_camera(delta)
	_sound(delta)
	if _crash_t > 0.0:
		_crash_t -= delta


func _camera(delta: float) -> void:
	var cam: OrbitCamera = main.cam
	if view != 0 or plane.wrecked:
		return
	# 後ろからの視点: 機首の向き (上げ下げも) を追う。指で回した分はそのまま残る
	var b := plane.get_global_transform_interpolated().basis.orthonormalized()
	if _chase_new:
		_chase_new = false
		cam.chase = OrbitCamera.chase_start(-b.z)
		_follow = _pitch_follow()
	_follow = move_toward(_follow, _pitch_follow(), delta)
	cam.chase = OrbitCamera.chase_step(cam.chase, b, _follow, delta, _follow if OrbitCamera.chase_roll else 0.0)


## 機首の上げ下げに視点が付いていく割合。地面の近くではカメラが地面に潜るので付いていかない。
## 立ったまま打ち上がるロケットも、炎の真下から見上げないように、宇宙に出るまで横から見る
func _pitch_follow() -> float:
	if plane is Rocket:
		var r := plane as Rocket
		if r.in_space:
			return 0.0 if r.landed() else 1.0
		if not r is GravityShip:
			return 0.0
	return smoothstep(0.4, 1.5, plane.agl / maxf(main.cam.distance, 1.0))


## 視点を順に替える: 追尾 → 機体固定 → 操縦席 → 自由
func next_view() -> void:
	if view == 1 and seat + 1 < seats().size():
		set_seat(seat + 1)
		return
	seat = 0
	set_view([3, 2, 0, 1][view])


func _add_arms(r: Rocket) -> void:
	drop_arms()
	arms = SpaceArms.new()
	arms.name = "SpaceArms"
	main.add_child(arms)
	arms.traffic = main.traffic
	arms.sea_fx = main.blast_fx
	arms.message.connect(func(t): message.emit(t))
	arms.setup(r)
	dock = SpaceDock.new()
	dock.name = "SpaceDock"
	main.add_child(dock)
	dock.message.connect(func(t): message.emit(t))
	dock.setup(r)
	dock.arms = arms
	dock.iss = main.space.iss if main.space else null
	arms.dock = dock
	voyage = SpaceVoyage.new()
	voyage.name = "SpaceVoyage"
	main.add_child(voyage)
	voyage.message.connect(func(t): message.emit(t))
	voyage.setup(r)
	voyage.changed.connect(func():
		if voyage and not voyage.result.is_empty() and voyage.trip.is_empty():      # 着いたら成績を出す
			if not main.voyage_panel.visible:
				main.hud.toggle_panel(main.voyage_panel)
		main.voyage_panel.refresh())


func drop_arms() -> void:
	arms_eye = false
	if is_instance_valid(arms):
		arms.queue_free()
	arms = null
	if is_instance_valid(dock):
		dock.queue_free()
	dock = null
	if is_instance_valid(voyage):
		voyage.queue_free()
	voyage = null
	touch_slide = Vector3.ZERO


## 照準を始める・やめる。射撃レーダー (無ければ船体の上) からの視点になる
func toggle_arms() -> void:
	if arms == null:
		return
	if arms.aiming:
		arms.stop_aim()
		set_view(0, true)
		return
	arms.start_aim()
	if arms.aiming:
		_look_from_arms()


func _look_from_arms() -> void:
	set_view(1)
	arms_eye = true
	for c in plane.get_children():
		if c is Node3D:
			c.visible = true
	var cam: OrbitCamera = main.cam
	cam.bridge_eye = arms.eye()
	cam.eye_min = cam.bridge_eye.y - 20.0
	cam.eye_max = cam.bridge_eye.y + 20.0
	cam.set_look_dir(plane.global_basis.inverse() * arms.aim)
	main.hud.set_view_name("照準", true)


## 艦内の視点 (宇宙船の設定で置いたもの)。無ければ操縦席だけ
func seats() -> Array:
	return plane.rs.views if plane is Rocket else []


func set_seat(i: int) -> void:
	seat = i
	set_view(1)


## 視点を替える (0 後ろから 1 操縦席 2 自由 3 機体固定)
func set_view(i: int, reset := false) -> void:
	view = i % 4
	arms_eye = false
	var cam: OrbitCamera = main.cam
	cam.target = plane
	cam.set_binoc(false)
	if view == 2:
		cam.to_free()
	cam.bridge = view == 1
	cam.rigid = view == 3
	cam.chasing = view == 0
	cam.look_top = 1.48
	# 胴体の内側で前が見えなくなるので、操縦席からは機体を消す
	var st: Dictionary = seats()[seat] if view == 1 and seat < seats().size() else {}
	for c in plane.get_children():
		if c is Node3D:
			c.visible = view != 1 or not st.is_empty()
	if view == 1:
		cam.eye_level = false
		cam.eye_min = -20.0
		cam.eye_max = 20.0
		cam.bridge_eye = plane.spec.pilot
		cam.look_yaw = 0.0
		cam.look_pitch = -0.04
		if not st.is_empty():
			var r := plane as Rocket
			cam.bridge_eye = (st.pos as Vector3) - Vector3(0, 0, r._cg) - r._cxy
			cam.eye_min = cam.bridge_eye.y - 20.0
			cam.eye_max = cam.bridge_eye.y + 20.0
			cam.set_look_dir((st.dir as Vector3).normalized())
	elif view == 3:
		cam.yaw = 0.0
		cam.pitch = -0.28
		cam.distance = maxf(plane.spec.length, plane.spec.span) * 1.5 + 4.0
	elif reset or view == 0:
		var f := -plane.global_basis.z
		_chase_new = true
		cam.chase = OrbitCamera.chase_start(f)
		cam.yaw = 0.0 if view == 0 else -atan2(f.x, -f.z)
		cam.pitch = -0.2
		if reset:
			cam.distance = maxf(plane.spec.length, plane.spec.span) * 1.5 + 4.0
	main.hud.set_view_name(["追尾", st.get("name", "操縦席"), "自由", "機体固定"][view], view == 1)


func _sound(delta: float) -> void:
	if ShipSounds.muted:
		_voice.stop()
		_air.stop()
		return
	var sp := plane.spec
	var prop := sp.power_kind == AircraftSpec.Power.PROP
	_air.update(plane, view == 1)
	_voice.global_position = _air.global_position
	_voice.unit_size = 25.0 if prop else 60.0
	var live := 0.0 if plane.wrecked else 1.0
	_voice.play("diesel_high" if prop else "gas_turbine", maxf(plane.spool, plane.lift.spool if plane.lift else 0.0) * live, 2400.0, plane.throttle * live, live,
		0.0 if plane.wrecked else (0.5 if view == 1 else 0.8), delta)


func _on_crash(pos: Vector3, speed: float) -> void:
	_crash_t = 3.0
	if main.blast_fx:
		if not Solar.away() and (pos.y < 1.0 and is_nan(main.terrain.height_at(pos)) or plane.in_water):
			main.blast_fx.splash(pos, 0.4)
		if speed > 15.0:
			main.blast_fx.explosion(pos, clampf(plane.spec.mass * 0.01, 5.0, 300.0), not plane is Rocket or Rocket.density(plane.alt()) > PlaneFx.NO_AIR)
	changed.emit()


func _on_touch(fpm: float, on_runway: bool) -> void:
	if not plane.spec.heli and not plane.on_water and plane.linear_velocity.length() > 12.0:
		_air.touch(plane.linear_velocity.length())
	var how := "とても静かな" if fpm < 120.0 else "良い" if fpm < 300.0 else "少し強い" if fpm < 600.0 else "激しい"
	message.emit("%s着%s（毎分 %d フィート）" % [how, "水" if plane.on_water else "陸" if on_runway else "艦", roundi(fpm)])


# ---------------------------------------------------------------- キー・ボタン

## 飛んでいる間のキー。使ったら true
func key(k: int) -> bool:
	if plane is Rocket:
		return _rocket_key(k)
	match k:
		KEY_G: toggle_gear()
		KEY_V: set_flaps(plane.flaps + 0.5)
		KEY_C: set_flaps(plane.flaps - 0.5)
		KEY_K: toggle_spoiler()
		KEY_N:
			if not plane.on_ground:
				message.emit("逆噴射は接地してから使えます")
		KEY_M: set_control([Airplane.Ctl.DIRECT, Airplane.Ctl.RADIUS, Airplane.Ctl.DIRECT][control])
		KEY_T: auto_trim()
		KEY_O: toggle_alt_hold()
		KEY_P: toggle_park()
		KEY_L: toggle_light()
		KEY_U: set_attitude(not attitude)
		KEY_R: restart()
		KEY_F: leave()
		KEY_J: toggle_hover()
		KEY_I: toggle_auto()
		KEY_1, KEY_2, KEY_3, KEY_4: toggle_group(k - KEY_0)
		KEY_TAB: next_view()
		KEY_ENTER:
			if not plane.wrecked:
				return false
			restart()
		_:
			return k in [KEY_W, KEY_S, KEY_A, KEY_D, KEY_Q, KEY_E, KEY_UP, KEY_DOWN, KEY_LEFT, KEY_RIGHT, KEY_B, KEY_SPACE,
				KEY_Y, KEY_H, KEY_X, KEY_Z, KEY_COMMA, KEY_PERIOD, KEY_PAGEUP, KEY_PAGEDOWN, KEY_SHIFT, KEY_CTRL]
	return true


func set_flaps(v: float) -> void:
	plane.flaps = clampf(snappedf(v, 0.1), 0.0, 1.0)
	message.emit("フラップ %d%%" % roundi(plane.flaps * 100.0))


func toggle_gear() -> void:
	if not plane.spec.retract:
		message.emit("この機体の脚は固定です" if not plane.spec.wheels.is_empty() else "この機体には車輪がありません")
	elif plane.on_ground and not plane.on_water:
		message.emit("地上では脚を上げられません")
	else:
		plane.gear_down = not plane.gear_down


func toggle_spoiler() -> void:
	plane.spoiler = not plane.spoiler


## エンジンのグループを入れる・切る (2 つ以上に分けてある機体だけ)
func toggle_group(g: int) -> void:
	if not plane.spec.groups().has(g) or plane.spec.groups().size() < 2:
		return
	if plane.group_on[g] and not plane.spec.groups().any(func(o): return o != g and plane.group_on[o]):
		message.emit("最後のエンジンは止められません")
		return
	plane.group_on[g] = not plane.group_on[g]
	message.emit("エンジン %d %s（最高速 %d kt）" % [g, "始動" if plane.group_on[g] else "停止", roundi(plane.spec.vmax_with(plane.group_on) * 1.943844)])


func geo_rebase(sh: Geo.Shift) -> void:
	if pilot:
		pilot.geo_rebase(sh)
	# やり直しの場所 (世界の座標で覚えているもの)
	if _again.is_valid() and _again.get_method() == &"start_water":
		var w := _again.get_bound_arguments()
		_again = start_water.bind(sh.v3(w[0]), w[1])
	if _again.is_valid() and _again.get_method() == &"start_air":
		var a := _again.get_bound_arguments()
		_again = start_air.bind(sh.v3(a[0]), a[1], a[2])


# ---------------------------------------------------------------- ロケット・宇宙船

var _pad: LaunchPad


static func known(t: String) -> bool:
	return AircraftBuilder.TYPES.has(t) or RocketBuilder.TYPES.has(t)


## 自分のモデルをロケットとして飛ばすか。plane.craft で決めてなければ、サンダーバード 3 号だけ
static func is_rocket(r: Dictionary) -> bool:
	var c := String(r.get("plane", {}).get("craft", ""))
	if c != "":
		return c == "rocket"
	if r.get("kind", "") == "spacecraft":
		return true
	return RocketBuilder.is_tb3(String(r.get("name", ""))) or RocketBuilder.is_tb3(String(r.get("model", {}).get("name", "")))


## 「乗り物」の種類。前の版で飛行機として保存したサンダーバード 3 号なども、宇宙船に入れる
static func kind_of(r: Dictionary) -> String:
	var k := String(r.get("kind", "ship"))
	return ("spacecraft" if is_rocket(r) else "plane") if k in ["plane", "spacecraft"] else k


## 今選んでいる機体が宇宙船か (読み込みの途中でも分かる)
func picked_kind() -> String:
	if type != "":
		return "spacecraft" if RocketBuilder.TYPES.has(type) else "plane"
	return kind_of(record)


var _peek := {}


## 「乗り物」の画面で種類だけを見ている間、内蔵の機体 t を仮に出す。何も選ばずに閉じたら、前の機体に戻す
func peek(t: String) -> void:
	if _peek.is_empty():
		_peek = {"type": type, "record": record, "spec": _spec}
	type = t
	record = {}
	_spec = null
	changed.emit()


func unpeek() -> void:
	if _peek.is_empty():
		return
	type = _peek.type
	record = _peek.record
	_spec = _peek.spec
	_peek = {}
	changed.emit()


## 仮に出していた機体を、そのまま使う
func keep_peek() -> void:
	if not _peek.is_empty():
		_peek = {}
		_remember()


## ロケットの設定 (RocketBuilder.to_cfg の形) を替える。向き (rot) が変わったときだけ、形から調べ直す
func edit_rocket(c: Dictionary) -> void:
	if type != "" or _ana == null:
		return
	var d: Dictionary = record.get("plane", {})
	var turned: bool = c.has("rot") and not ModelPanel._array_to_basis(c.rot).is_equal_approx(ModelPanel._array_to_basis(d.get("rotation", [])))
	if turned:
		d["rotation"] = c.rot
	d["rocket"] = c.duplicate(true)
	record["plane"] = d
	if turned or _spec == null or _spec.rocket == null:
		await _analyze()
		return
	_spec = RocketBuilder.with_cfg(_spec.rocket, craft_name(), c)
	_swap()


enum Space { HERE, ORBIT, SITE }     # SITE + i = 発射場 i
var space_from: int = Space.HERE


func start_space(w: int) -> void:
	if w >= Space.SITE and w - Space.SITE < RocketBuilder.SITES.size():
		var s: Dictionary = RocketBuilder.SITES[w - Space.SITE]
		start_pad(s.lat, s.lon, s.name, s.y)
	elif w == Space.ORBIT:
		start_orbit()
	else:
		start_pad_here()


## 今の機体をロケット / 飛行機として扱う
func set_craft(rocket_on: bool) -> void:
	if type != "" or _ana == null or busy:
		return
	var d: Dictionary = record.get("plane", {})
	d["craft"] = "rocket" if rocket_on else "plane"
	record["plane"] = d
	record["kind"] = kind_of(record)
	# 滑走路と発射台は入れ替えられないので、飛んでいる途中なら船に戻る
	if active and is_instance_valid(plane) and (plane is Rocket) != rocket_on:
		leave()
	await _analyze()


## 乗っているロケット (飛行機や船なら null)
func rocket() -> Rocket:
	return plane as Rocket if active and is_instance_valid(plane) else null


func picked_rocket() -> bool:
	return RocketBuilder.TYPES.has(type) or type == "" and _spec != null and _spec.rocket != null


func _leave_space() -> void:
	drop_arms()
	if main.space:
		main.space.leave()


func _drop_pad() -> void:
	if is_instance_valid(_pad):
		_pad.queue_free()
	_pad = null


## 世界の点 p に発射台を置いて始める
func start_pad_at(p: Vector3) -> void:
	var ll := Geo.to_latlon(p)
	start_pad(ll.x, ll.y, "")


## 今いる所 (船なら少し離れた所) から
func start_pad_here() -> void:
	var v: Node3D = main.vehicle()
	var r := rocket()
	if r and r.in_space:
		start_pad(r.orbit.lat(), r.orbit.lon(), "真下の地上")
		return
	var f := _flat(v.global_basis.x)
	start_pad_at(v.global_position + (f if f != Vector3.ZERO else Vector3.RIGHT) * 600.0)


## 緯度経度の所の発射台から打ち上げる
func start_pad(lat: float, lon: float, nm := "", ground := 0.0) -> void:
	if not picked_rocket():      # ロケットから飛行機に替えた
		_leave_space()
		_go_near(Geo.to_world(lat, lon))
		start_air(Geo.to_world(lat, lon))
		return
	_again = start_pad.bind(lat, lon, nm, ground)
	if not _make():
		return
	_go_near(Geo.to_world(lat, lon))
	_drop_pad()
	var r := plane as Rocket
	if r is GravityShip:      # 発射台は要らない。水に浮かぶか、地面に降りた所から
		r.pad = {"lat": lat, "lon": lon, "r": 0.0}
		r.place_hover(Geo.to_world(lat, lon), PI * 0.5)
		_begin()
		park = false
		set_view(0, true)
		message.emit("%s。「▲ 上昇」で浮き、出力レバーで進みます。「自動で軌道へ」で宇宙へ" % (nm if nm != "" else "重力場を起こしました"))
		return
	_pad = LaunchPad.new()
	_pad.name = "LaunchPad"
	_pad.terrain = main.terrain
	main.add_child(_pad)
	_pad.setup(r.rs, lat, lon, ground)
	r.pad = {"node": _pad, "r": _pad.radius, "lat": lat, "lon": lon}
	r.place_on_pad(Geo.to_world(lat, lon), _pad.top())
	_begin()
	park = false
	set_view(2, true)
	main.cam.pitch = -0.08
	message.emit("%s。「自動で軌道へ」で打ち上げます。自分で飛ばすときは「点火」" % (nm if nm != "" else "発射台に立てました"))


## 高さ h [m] の円い軌道の上から
func start_orbit(h := 400000.0, for_trip := false) -> void:
	if not picked_rocket():
		start_pad(Geo.origin_lat, Geo.origin_lon)
		return
	_again = start_orbit.bind(h)
	var ll := Geo.to_latlon(main.vehicle().global_position)
	if rocket() and rocket().in_space:
		ll = Vector2(Geo.origin_lat, Geo.origin_lon)
	if not _make():
		return
	_drop_pad()
	var r := plane as Rocket
	var lat := clampf(ll.x, -70.0, 70.0)
	r.set_physics_process(false)
	# 打ち上げの段は使い終えた所から
	if r.rs.stages.size() > 3:
		while r.stage < r.rs.stages.size() - (3 if for_trip else 2):
			r._drop(false)
		r._shed_extras(true)
		if for_trip:
			r.prop *= PARKED
	r.place_in_orbit(lat, ll.y, h, 90.0)
	r.set_physics_process(true)
	_begin()
	set_view(2, true)
	message.emit("高さ %d km の軌道です。「自動で帰還」で地上へ、「時間」で早送り" % roundi(h / 1000.0))


enum At { ORBIT, GROUND, GO }
const PARKED := 0.7      # 旅に出る前の軌道で、最後の打ち上げの段に残っている燃料の割合 (サターンVの 3 段目の実物は約 7 割)


## ほかの天体から始める。how: ORBIT 軌道の上、GROUND 地面 (ガスの惑星・太陽は雲や光球のすぐ上)、GO 今の船で向かう
func start_body(id: String, how: int) -> void:
	var b := Solar.body(id)
	if how == At.GO:
		travel_to(id)
		return
	if b.id == "earth":
		start_orbit() if how == At.ORBIT else start_pad_here()
		return
	if not picked_rocket():
		return
	_again = start_body.bind(id, how)
	if not _make():
		return
	_drop_pad()
	var r := plane as Rocket
	r.set_physics_process(false)
	Solar.use(b)
	if r.rs.stages.size() > 3:
		while r.stage < r.rs.stages.size() - 2:
			r._drop(false)
		r._shed_extras(true)
	# 日の当たる側。地面では、影が見えるように朝の所
	Solar.refresh(b)
	var s := Solar.from_j2000(b, -b.x, -b.y, -b.z)
	var lat := rad_to_deg(asin(s[2] / sqrt(s[0] * s[0] + s[1] * s[1] + s[2] * s[2]))) if b.up else 0.0
	var lon := rad_to_deg(atan2(s[1], s[0]) - Solar.spin_angle(b))
	if how == At.ORBIT:
		r.place_in_orbit(clampf(lat * 0.7, -60.0, 60.0), wrapf(lon - 35.0, -180.0, 180.0), b.orbit_h() if b.up else 2.0e9, 90.0)
	else:
		lon = wrapf(lon - (58.0 if b.solid() else 40.0), -180.0, 180.0)
		lat = clampf(lat * 0.6 + 4.0, -50.0, 50.0)
		var h := 0.0
		if b.solid():
			main.space.view.terrain.ensure(b)
			h = main.space.view.terrain.height(lat, lon)
			h += 40.0 if r is GravityShip else r.now().z1 - r._cg + 0.1
		else:
			h = maxf(SolarView._first(b), 0.0) + SolarView._row_scale(b) * (1.4 if b.up else 6.0)
		r.place_on_body(lat, lon, h)
		if b.solid() and not r is GravityShip:
			r._rest = [lat, lon, h]      # 噴射するまで、立ったまま
			r.on_ground = true
	r.set_physics_process(true)
	_begin()
	park = false
	set_view(0 if r is GravityShip and how != At.ORBIT else 2, true)
	if how == At.ORBIT:
		main.cam.pitch = -0.5      # 天体が見えるように、上から
	message.emit(("%sの軌道の上です" if how == At.ORBIT else "%sに降りています" if b.solid() else "%sの雲の上です。「▼ 下降」で中へ入れます" if b.up else "%sの表面のすぐ上です。「▼ 下降」で中へ入れます") % b.name
		+ ("" if b.note == "" else "（%s）" % b.note))


## 今の船 (重力場機関) を、天体へ自動で向かわせる
func travel_to(id: String) -> void:
	var b := Solar.body(id)
	main.space.view.target = id
	var r := rocket()
	if r == null or r.wrecked:      # まだ飛んでいなければ、地球の軌道から
		if not picked_rocket():
			return
		start_orbit(200000.0, true)
		r = rocket()
		if r == null:
			return
		_again = travel_to.bind(id)
	if b == Solar.main:
		if b.id != "earth":
			message.emit("もう%sのそばにいます" % b.name)
			return
		rocket_auto("home")
		return
	if dock and dock.phase == SpaceDock.Phase.DOCKED:
		message.emit("先に「出港」で港を離れてください")
		return
	if r is GravityShip:
		_pilot(r, GravityPilot.travel(r, b))
	else:
		_pilot(r, TripPilot.go(r, b))
		r.body_changed.connect(func(_t):
			if Solar.main == b and view == 2:
				main.cam.pitch = -0.5)      # 着く天体が見えるように、上から
	message.emit("%sへ向かいます" % b.name)


## 定期航路: 乗客を乗せて key (天体の番号か "home") へ
func start_voyage(key: String) -> void:
	var r := rocket() as GravityShip
	if r == null or voyage == null or not voyage.trip.is_empty():
		return
	if arms and arms.practice:
		message.emit("演習中は、定期航路に出られません")
		return
	if dock and dock.phase == SpaceDock.Phase.DOCKED:
		message.emit("先に「出港」で港を離れてください")
		return
	if dock:
		dock.let_go()
	voyage.start(key)
	travel_to("earth" if key == "home" else key)
	main.hud.close_panels()


## ISS のそばから。日時は、今この瞬間 (本物の ISS が今いる所)
func start_iss(docked := false) -> void:
	if not picked_rocket():
		return
	start_orbit()
	var r := rocket()
	if dock == null or r == null:
		return
	_again = start_iss.bind(docked)
	# 地球の影の中なら、日の出まで時計を進める
	var now := Time.get_unix_time_from_system() / 86400.0 + 2440587.5
	var wait := Iss.wait_for_sun(now)
	main.space._time(false)
	Solar.set_jd(now + wait / 86400.0)
	r.orbit.ang = Solar.spin_angle(Solar.main)
	var iss: Iss = main.space.iss
	iss.reset(r)
	r.orbit = iss.orbit.copy()
	r._from_orbit()
	iss.reset(r)
	dock.place(Iss.PORT, docked)
	iss.follow(r)
	set_view(0, true)
	message.emit(("ISS に入港しています。「出港」で離れます" if docked else "ISS の前にいます。「港」の画面から自動で入港できます")
		+ "（%s上空・高さ %d km%s）" % [Iss.place_text(iss.orbit), roundi(iss.orbit.alt() / 1000.0), "・地球の影の中だったので、時計を %d 分進めました" % roundi(wait / 60.0) if wait > 0.0 else ""])


## 選んである港の近くの軌道から。docked なら、港に入った所から
func start_dock(docked := false) -> void:
	if not picked_rocket():
		return
	start_orbit()
	if dock == null or rocket() == null:
		return
	if SpacePorts.target().id == Iss.PORT.id:
		start_iss(docked)
		return
	_again = start_dock.bind(docked)
	dock.place(SpacePorts.target(), docked)
	set_view(0, true)
	message.emit("「%s」に入港しています。「出港」で離れます" % dock.port.name if docked else "「%s」の近くです。「港」の画面から自動で入港できます" % dock.port.name)


## 自動操縦: orbit 軌道へ / circle 円く / home 帰還 / 空なら様子に合わせて。動いていれば止める
func rocket_auto(what: String) -> void:
	var r := rocket()
	if r == null or r.wrecked:
		return
	if r.autopilot and (what == "" or what == "orbit" and r.autopilot.phase <= RocketPilot.Phase.GUIDE
			or what == "circle" and r.autopilot.phase == RocketPilot.Phase.CIRCLE or what == "home" and r.autopilot.phase >= RocketPilot.Phase.WAIT and (not r.autopilot is TripPilot or r.autopilot.touchdown)):
		r.autopilot = null
		r.aim = Rocket.Aim.MANUAL
		r._holding = false
		r.set_warp(1.0)
		message.emit("自動操縦をやめました。エンジンは今のままです")
		changed.emit()
		return
	var away := Solar.away()
	var floor_h := 100000.0 if not away else Solar.main.top()
	var up: bool = r.clamped or r.landed() or not r.high or r.orbit.elements().peri < floor_h and (r.linear_velocity.y > 0.0 or away)
	if what == "":
		what = "orbit" if up else "home"
	var p: RocketPilot
	match what:
		"orbit" when r is GravityShip:
			if not up:
				message.emit("もう軌道に乗っています")
				return
			p = GravityPilot.fly(r, what)
		"orbit":
			if r.now().thrust <= 0.0 or not up:
				message.emit("もう軌道に乗っています" if not up else "この段にはエンジンがありません")
				return
			p = RocketPilot.launch(r)
		"circle":
			if not r.high or r.height_now < floor_h or r.now().thrust <= 0.0 and not r is GravityShip:
				message.emit("「軌道を円く」は、高さ %d km より上で、エンジンのある間に使えます" % roundi(floor_h / 1000.0))
				return
			p = RocketPilot.circularize(r) if not r is GravityShip else GravityPilot.fly(r, what)
		"home":
			if not r is GravityShip and not away and (not r.high or r.height_now < 60000.0):
				message.emit("「自動で帰還」は、軌道に乗ってから使えます")
				return
			var at := Vector2(NAN, NAN)
			if r.rs.vertical_landing:
				if dest.has("lat"):
					at = Vector2(dest.lat, dest.lon)
				elif dest.has("ap") and not Airports.runways_of(int(dest.ap)).is_empty():
					var w: Airports.Runway = Airports.runways_of(int(dest.ap))[0]
					at = Geo.to_latlon(w.end(0).lerp(w.end(1), 0.5))
				elif not r.pad.is_empty():
					at = Vector2(r.pad.lat, r.pad.lon)
			p = GravityPilot.fly(r, what, at) if r is GravityShip else TripPilot.go(r, Solar.body("earth"), true, at) if away else RocketPilot.land(r, at)
	_pilot(r, p)


func _pilot(r: Rocket, p: RocketPilot) -> void:
	p.done.connect(func(_ok, t):
		message.emit(t)
		changed.emit())
	r.autopilot = p
	changed.emit()


func _fly_rocket(delta: float) -> void:
	var r := plane as Rocket
	if _tries > 0:
		_steady += delta
		if _steady > FlightMemory.STABLE:
			_tries = 0
	rush = r.linear_velocity.length() > (RUSH_V if not rush else RUSH_V * 0.9)
	var free := not (get_viewport().gui_get_focus_owner() is LineEdit)
	var k := Vector2.ZERO
	var ped := 0.0
	if free:
		k.x = _axis([KEY_A, KEY_LEFT], [KEY_D, KEY_RIGHT])
		k.y = _axis([KEY_W, KEY_UP], [KEY_S, KEY_DOWN])
		var near: bool = dock != null and dock.on and not r.lit      # 港のそばでは , . PgUp PgDn は平行移動
		ped = _axis([KEY_Q] if near else [KEY_Q, KEY_COMMA], [KEY_E] if near else [KEY_E, KEY_PERIOD])
		if r.autopilot == null:
			r.throttle = clampf(r.throttle + _axis([KEY_CTRL] if near else [KEY_CTRL, KEY_PAGEDOWN], [KEY_SHIFT] if near else [KEY_SHIFT, KEY_PAGEUP]) * delta * 0.55, 0.0, 1.0)
	_keys = _keys.move_toward(k, delta * (3.0 if k != Vector2.ZERO else 6.0))
	_key_pedal = move_toward(_key_pedal, ped, delta * 4.0)
	var want := (_keys + touch_stick).clamp(-Vector2.ONE, Vector2.ONE)
	r.stick = arms.steer(r.stick, want, delta) if arms else want
	r.pedal = clampf(_key_pedal + touch_pedal, -1.0, 1.0)
	r.slide = touch_slide
	if free and dock and dock.on and not r.lit:
		r.slide += Vector3(_axis([KEY_COMMA], [KEY_PERIOD]), _axis([KEY_Z], [KEY_X]), _axis([KEY_PAGEUP], [KEY_PAGEDOWN]))
	r.slide = r.slide.clampf(-1.0, 1.0)
	if r is GravityShip:
		r.climb = clampf(touch_climb + (_axis([KEY_Z], [KEY_X]) if free else 0.0), -1.0, 1.0)
		if r.autopilot and absf(r.climb) > 0.3:
			rocket_auto("")
			message.emit("手での操縦に戻しました")
	if r.stick.length() > 0.3 or absf(r.pedal) > 0.3:
		if r.autopilot:
			rocket_auto("")
			message.emit("手での操縦に戻しました")
		if r.aim != Rocket.Aim.MANUAL:
			r.aim = Rocket.Aim.MANUAL
			r._holding = false
	if r.on_water:
		_dry_t = 0.0
	else:
		_dry_t += delta
	_track(r.on_water or _wake_mine and _dry_t < 15.0 and not r.high)
	if r.in_space or r.high:
		return      # 船は眠っている
	_rw_t -= delta
	if _rw_t <= 0.0:
		_rw_t = 2.0
		plane.set_runways(Airports.near(plane.global_position, 6000.0))
	var s: Ship = main.ship
	var dist := s.global_position.distance_to(plane.global_position)
	if not _asleep and dist > SLEEP_R:
		_sleep()
	elif not _asleep:
		_ease_ship(dist)
	else:
		var p := Geo.to_world(_ship_ll.x, _ship_ll.y)
		if Vector3(p.x, 0.0, p.z).distance_to(plane.global_position) < WAKE_R:
			_wake()


func _show_rocket(delta: float) -> void:
	var r := plane as Rocket
	if r.extras:
		r.extras.update(delta, r)
	if r.fx and r.height_now < 40000.0:
		r.fx.update(delta, r, clampf(maxf(main.weather.cloud, main.weather.rain * 1.5), 0.0, 1.0))
	r.show_fx(delta)
	if arms_eye and arms:
		# 目標がいれば追い、いなければ見ている向きを狙う
		if arms.alive(arms.lock):
			main.cam.set_look_dir(r.global_basis.inverse() * arms.aim)
		else:
			arms.aim = r.global_basis * main.cam.look_dir()
	_camera(delta)
	_sound(delta)


func _rocket_key(k: int) -> bool:
	var r := plane as Rocket
	match k:
		KEY_SPACE: r.toggle_engine()
		KEY_B: r.separate()
		KEY_N: r.toggle_retro()
		KEY_T when r is GravityShip: r.toggle_level()
		KEY_T: RocketHud._next_aim(r, 1)
		KEY_BRACKETLEFT: r.next_warp(-1)
		KEY_BRACKETRIGHT: r.next_warp(1)
		KEY_I: rocket_auto("")
		KEY_O: rocket_auto("circle")
		KEY_K: rocket_auto("home")
		KEY_R: restart()
		KEY_F: leave()
		KEY_TAB: next_view()
		KEY_G: toggle_arms()
		KEY_H when arms: arms.fire()
		KEY_J when arms: arms.next_target()
		KEY_ENTER:
			if not r.wrecked:
				return false
			restart()
		_:
			return k in [KEY_W, KEY_S, KEY_A, KEY_D, KEY_Q, KEY_E, KEY_UP, KEY_DOWN, KEY_LEFT, KEY_RIGHT, KEY_COMMA, KEY_PERIOD,
				KEY_PAGEUP, KEY_PAGEDOWN, KEY_SHIFT, KEY_CTRL, KEY_X, KEY_Z]
	return true


func _capture_rocket(r: Rocket, d: Dictionary) -> void:
	if r.high:
		d["lat"] = float(clampf(r.orbit.lat(), -84.0, 84.0))
		d["lon"] = float(r.orbit.lon())
		d["alt"] = r.height_now
		d["rocket"] = r.save_state()
	if not r.pad.is_empty():
		d["pad"] = Vector2(r.pad.lat, r.pad.lon)
		d["pad_y"] = r.pad.node.top() - r.pad.node._h if is_instance_valid(r.pad.get("node")) else 0.0


## 前回の続き: 高い空と宇宙はその場所から、低い所は発射台から
func _place_rocket(d: Dictionary) -> void:
	var pd: Vector2 = d.get("pad", Vector2(d.lat, d.lon))
	if not d.has("rocket"):
		start_pad(pd.x, pd.y, "", float(d.get("pad_y", 0.0)))
		return
	if not _make():
		return
	_go_near(Geo.to_world(d.lat, d.lon))
	var r := plane as Rocket
	r.pad = {"lat": pd.x, "lon": pd.y, "r": 0.0}
	if String(d.rocket.get("body", "earth")) != "earth":
		main.space.view.terrain.show_body(Solar.body(d.rocket.body))
	r.restore(d.rocket)
	_begin()
	_again = start_pad.bind(pd.x, pd.y, "", float(d.get("pad_y", 0.0)))
	dest = d.get("dest", {})
	set_view(2, true)
	message.emit("前回の続きから飛びます")
