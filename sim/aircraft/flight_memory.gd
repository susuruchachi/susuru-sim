class_name FlightMemory
extends RefCounted
## 飛んでいる最中の様子の覚え書き。次に開いたとき、同じ機体で同じ場所・高さ・速さから続ける。
## スマホでは閉じる処理なしで落とされることがあるので、飛んでいる間は 5 秒ごとに書く。
##
## 続きから始めてすぐ落ちるのを繰り返さないように、始める前に "tries" を 1 増やし、しばらく (STABLE 秒) 飛べるか
## ふつうに閉じたら 0 に戻す。1 以上で残っていたら、次は船から始めて「飛行機」の画面のボタンで選んでもらう。

const PATH := "user://last_flight.cfg"
const STABLE := 60.0

## Airplane の、そのまま写す値
const PLANE := ["throttle", "spool", "flaps", "flap_pos", "gear_down", "gear_pos", "spoiler", "spoiler_pos", "trim", "elevator",
	"aileron", "rudder", "stab", "landing_light", "alt_hold", "alt_target", "group_on", "angular_velocity",
	"_hold_pitch", "_hold_bank", "_hold_on", "_hold_path", "_hold_alt", "_int", "_loop", "_trim_base", "_clw", "_air_t"]
const LIFT := ["lever", "spool", "hover", "yaw", "_int", "_trim"]


static func read(path := PATH) -> Dictionary:
	var cf := ConfigFile.new()
	if cf.load(path) != OK or not cf.has_section("flight"):
		return {}
	var d := {}
	for k in cf.get_section_keys("flight"):
		d[k] = cf.get_value("flight", k)
	return d if valid(d) else {}


## 書いている途中で落ちても前のものが残るように、別の名前で書いてから入れ替える
static func write(d: Dictionary, path := PATH) -> void:
	var cf := ConfigFile.new()
	for k in d:
		cf.set_value("flight", k, d[k])
	if cf.save(path + ".tmp") == OK:
		DirAccess.rename_absolute(path + ".tmp", path)


static func clear(path := PATH) -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)


static func valid(d: Dictionary) -> bool:
	var ok: bool = d.get("lat") is float and d.get("lon") is float and d.get("alt") is float \
		and d.get("basis") is Basis and d.get("vel") is Vector3 and d.get("plane") is Dictionary
	return ok and is_finite(d.lat) and absf(d.lat) < 85.0 and is_finite(d.lon) and is_finite(d.alt) \
		and (d.basis as Basis).is_finite() and absf((d.basis as Basis).determinant()) > 0.5 and (d.vel as Vector3).is_finite()


## どこにいるか: air / ground / deck / water / wreck
static func where(a: Airplane) -> String:
	if a.wrecked or a.in_water:
		return "wreck"
	return "water" if a.on_water else "deck" if a.on_deck else "ground" if a.on_ground else "air"


static func capture(a: Airplane) -> Dictionary:
	var p := a.global_position
	var ll := Geo.to_latlon(p)
	var d := {"where": where(a), "lat": float(ll.x), "lon": float(ll.y), "alt": p.y, "agl": a.agl, "height": p.y - a.ground_h,
		"basis": a.global_basis.orthonormalized(), "vel": a.linear_velocity}
	var s := {}
	for k in PLANE:
		s[k] = a.get(k)
	s["group_on"] = a.group_on.duplicate()
	d["plane"] = s
	if a.lift:
		var l := {"at": a.lift.at - p}
		for k in LIFT:
			l[k] = a.lift.get(k)
		d["lift"] = l
	return d


## 空中の様子を a に写す。p = 置く場所 (世界の座標)
static func apply_air(a: Airplane, d: Dictionary, p: Vector3) -> void:
	a._reset()
	a.global_transform = Transform3D(d.basis, p)
	a.linear_velocity = d.vel
	apply_controls(a, d)
	a._sense(0.0)
	a.reset_physics_interpolation()


## レバー・舵・自動の保持
static func apply_controls(a: Airplane, d: Dictionary) -> void:
	for k in PLANE:
		if d.plane.has(k) and typeof(d.plane[k]) == typeof(a.get(k)):
			a.set(k, d.plane[k])
	var l: Dictionary = d.get("lift", {})
	if a.lift and not l.is_empty():
		for k in LIFT:
			if l.has(k) and typeof(l[k]) == typeof(a.lift.get(k)):
				a.lift.set(k, l[k])
		a.lift.at = a.global_position + (l.get("at", Vector3.ZERO) as Vector3)
