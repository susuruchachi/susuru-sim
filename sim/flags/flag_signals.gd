class_name FlagSignals
extends Node
## 信号旗を選ぶ: 手で選んだ信号と、船の状況に合わせて自動で揚げる信号 (切れる)。
## 手で選んだ信号がある間は、自動の旗は揚げない。自動の旗は昼だけ (旗は夜は見えないので降ろすのが決まり)。
## 船の状態を外から見て決めるので、操船の側から呼ぶ必要はない。旗を描くのは FlagRig。

signal message(text: String)
signal changed

const CFG := "user://settings.cfg"
## 状況が変わってから旗を替えるまでの時間 [s]
const SETTLE := 6.0

var get_ship: Callable
var get_tugs := func(): return null
var get_guns := func(): return null
var telegraph: Telegraph
var autopilot: Autopilot
var traffic: Traffic
var sky: SkyTime
var rig: FlagRig

var auto := true
var manual := ""
## 自動で選んだ信号と、その理由
var auto_code := ""
var auto_why := ""

var _t := 0.0
var _cand := ""
var _cand_t := 0.0
var _still := 0.0


func _ready() -> void:
	var cf := ConfigFile.new()
	if cf.load(CFG) == OK:
		auto = bool(cf.get_value("flags", "auto", true))
		manual = FlagCode.clean(str(cf.get_value("flags", "manual", "")))


func save() -> void:
	var cf := ConfigFile.new()
	cf.load(CFG)
	cf.set_value("flags", "auto", auto)
	cf.set_value("flags", "manual", manual)
	cf.save(CFG)


## 船を作り直した: 揚げていた旗をそのまま引き継ぐ
func set_rig(r: FlagRig) -> void:
	rig = r
	rig.set_code(now_code(), true)
	changed.emit()


## いま揚げている (揚げようとしている) 信号
func now_code() -> String:
	return manual if manual != "" else (auto_code if auto else "")


func hoist(c: String) -> void:
	manual = FlagCode.clean(c)
	_apply()
	save()


func set_auto(on: bool) -> void:
	auto = on
	_cand_t = SETTLE   # 入れたらすぐ選ぶ
	_t = 0.0
	_apply()
	save()


func _apply() -> void:
	if is_instance_valid(rig) and rig.code != now_code():
		rig.set_code(now_code())
	changed.emit()


func _process(delta: float) -> void:
	_t -= delta
	if _t > 0.0:
		return
	var dt := 1.0
	_t = dt
	var ship: Ship = get_ship.call() if get_ship.is_valid() else null
	if ship == null or not auto:
		return
	_still = _still + dt if ship.speed_knots() < 0.5 else 0.0
	var c := choose(state(ship))
	_cand_t = _cand_t + dt if c[0] == _cand else 0.0
	_cand = c[0]
	if _cand_t >= SETTLE and c[0] != auto_code:
		auto_code = c[0]
		auto_why = c[1]
		if manual == "":
			if auto_code != "":
				message.emit("信号旗 %s を揚げます: %s" % [auto_code, FlagCode.meaning(auto_code)])
			_apply()


## 旗を選ぶのに使う、船のいまの状況
func state(ship: Ship) -> Dictionary:
	var f := ship.flooding
	var s := {"night": sky != null and sky.sun_elevation_deg() < -4.0, "under": ship.sub.on and ship.sub.under(), "sunk": f.sunk,
		"doomed": f.active and f.doomed(), "leak": f.active and f.inflow > 0.0, "aground": ship.grounding.aground and _still > 10.0,
		"moored": ship.mooring.moored, "standby": telegraph != null and telegraph.order == Telegraph.STANDBY,
		"still": _still, "stopped": telegraph == null or telegraph.order == 0}
	var g = get_guns.call()
	s["firing"] = g != null and g.aiming
	var coming := false
	var here := false
	var crew = get_tugs.call()
	if crew:
		for t: Dictionary in crew.tugs:
			coming = coming or t.state == TugCrew.State.COMING
			here = here or not t.state in [TugCrew.State.COMING, TugCrew.State.LEAVING]
	s["tug_coming"] = coming
	s["pilot"] = here or (autopilot != null and autopilot.mode == Autopilot.Mode.NAV and autopilot.phase != Autopilot.Phase.SAIL)
	var near := false
	if traffic:
		var p := Vector2(ship.global_position.x, ship.global_position.z)
		near = traffic.ships.any(func(o): return o.pos.distance_to(p) < 3000.0)
	s["near"] = near
	return s


## 状況に合う信号: [信号, 理由]。上のものほど急ぐ
static func choose(s: Dictionary) -> Array:
	if s.get("night") or s.get("under") or s.get("sunk"):
		return ["", ""]
	if s.get("doomed"):
		return ["NC", "浸水で沈みそう"]
	if s.get("leak"):
		return ["JW", "浸水している"]
	if s.get("aground"):
		return ["JG", "座礁した"]
	if s.get("firing"):
		return ["UY", "砲をねらっている"]
	if s.get("pilot"):
		return ["H", "港内で離着岸の作業中"]
	if s.get("tug_coming"):
		return ["Z", "タグボートを呼んだ"]
	if s.get("moored"):
		return ["P", "出港の用意 (スタンバイ)"] if s.get("standby") else ["", ""]
	if s.get("stopped") and s.get("still", 0.0) > 60.0 and s.get("near"):
		return ["M", "近くに他船がいて、本船は止まっている"]
	return ["", ""]
