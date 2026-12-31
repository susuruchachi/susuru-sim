class_name GlowMaterials
## 読み込んだ3Dモデル (船・飛行機) の光る材質 (窓・電球) と、モデルに入っている光を、昼は消して夜だけ光らせる。
## 材質はモデルの写しの間で共有されるので、もとの強さは材質の meta に残しておく
## (消えている間にもう一度登録しても、もとの強さを失わない)。

const META := "glow_base"  # [emission_energy_multiplier, albedo_color, albedo_texture を借りるか]
const LIGHT_META := "glow_energy"
## 光る材質は地の色が真っ黒なことが多い (Blender の「放射」)。消えている間はその光の色を薄く見せる
const OFF_TINT := 0.3
const OFF_TEX := 0.8

static var _items: Array[WeakRef] = []
static var _night := 1.0
static var _level := 1.0  # 夜の度合い × 明るさの設定


## 夜の度合い: 太陽の高さ [度] から。日の入り前後で点く
static func night_of(sun_deg: float) -> float:
	return 1.0 - smoothstep(-4.0, 3.0, sun_deg)


static func set_sun_elevation(deg: float) -> void:
	_night = night_of(deg)
	refresh()


## 夜の度合いか明るさの設定が変わったとき
static func refresh() -> void:
	var k := _night * VehicleLights.brightness()
	if not is_equal_approx(k, _level):
		_set_level(k)


## model の光る材質を登録する。lights = true なら、モデルに入っている光 (Light3D) も
static func register(model: Node, lights := false) -> void:
	_level = _night * VehicleLights.brightness()
	_register(model, lights)


## もとの光り方に戻して f を呼ぶ (モデルの書き出し用)
static func with_original(f: Callable) -> void:
	var k := _level
	_set_level(1.0)
	f.call()
	_set_level(k)


## モデルの写しに入っている光を、もとの強さに戻す (書き出し用)
static func restore_lights(n: Node) -> void:
	if n is Light3D and n.has_meta(LIGHT_META):
		n.light_energy = n.get_meta(LIGHT_META)
		n.visible = true
	for c in n.get_children():
		restore_lights(c)


## 消えていても、もとの強さ・地の色を返す
static func energy_of(m: BaseMaterial3D) -> float:
	return m.get_meta(META)[0] if m.has_meta(META) else m.emission_energy_multiplier


static func albedo_of(m: BaseMaterial3D) -> Color:
	return m.get_meta(META)[1] if m.has_meta(META) else m.albedo_color


static func light_energy_of(l: Light3D) -> float:
	if not l.has_meta(LIGHT_META):
		l.set_meta(LIGHT_META, l.light_energy)
	return l.get_meta(LIGHT_META)


## 窓とみなした材質 (WindowGlow) を、強さ e で光らせて登録する。昼は地の色 (暗いガラス) のまま見せる
static func put(m: BaseMaterial3D, e: float) -> void:
	m.set_meta(META, [e, m.albedo_color, false])
	_items.append(weakref(m))
	_apply(m)


## 登録をやめて、もとの強さ・地の色に戻す
static func drop(m: BaseMaterial3D) -> void:
	if not m.has_meta(META):
		return
	_items = _items.filter(func(w: WeakRef): return w.get_ref() != null and w.get_ref() != m)
	var k := _level
	_level = 1.0
	_apply(m)
	_level = k
	m.remove_meta(META)


## 光る材質 m を登録する
static func take(m: BaseMaterial3D) -> void:
	if WindowGlow.glows_now(m) and not m.has_meta(META):
		var c := m.albedo_color
		var black := maxf(c.r, maxf(c.g, c.b)) < 0.05 and m.albedo_texture == null
		m.set_meta(META, [m.emission_energy_multiplier, c, black])
		_items.append(weakref(m))
		_apply(m)


static func _register(n: Node, lights: bool) -> void:
	if n is MeshInstance3D and n.mesh:
		for i in n.mesh.get_surface_count():
			var m := n.get_active_material(i) as BaseMaterial3D
			if m:
				take(m)
	elif n is Light3D and lights:
		light_energy_of(n)
		_items.append(weakref(n))
		_apply(n)
	for c in n.get_children():
		_register(c, lights)


static func _set_level(k: float) -> void:
	_level = k
	_items = _items.filter(func(w: WeakRef): return w.get_ref() != null)
	for w in _items:
		_apply(w.get_ref())


static func _apply(o: Object) -> void:
	if o is Light3D:
		o.light_energy = o.get_meta(LIGHT_META) * _level
		o.visible = o.light_energy > 0.01
		return
	var m := o as BaseMaterial3D
	var b: Array = m.get_meta(META)
	m.emission_energy_multiplier = b[0] * _level
	if not b[2]:
		return
	var off := 1.0 - clampf(_level, 0.0, 1.0)
	var c: Color = b[1]
	var e := m.emission
	var top := maxf(e.r, maxf(e.g, e.b))
	var tint := e / top if top > 0.0 else Color.BLACK
	tint *= OFF_TEX if m.emission_texture else OFF_TINT
	tint.a = c.a
	m.albedo_color = c.lerp(tint, off)
	m.albedo_texture = m.emission_texture if off > 0.0 else null
