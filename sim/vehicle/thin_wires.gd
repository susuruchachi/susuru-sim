class_name ThinWires
extends RefCounted
## 張り線・索具・空中線の材質から、照り返しと窓明かりの足し描きを外す。
## 遠くの細い線は太さが 1 画素より細く、画素の中心が三角形の外に出る (MSAA)。そこでは向きや位置が三角形の外まで
## 引き伸ばして計算され、照り返しの式がとても大きな値になって、夜に白い点の列が一瞬光ることがある (スマホで報告)。
## 線の照り返しはもともと見えないほど小さいので、無くしても見た目は変わらない

const NAME := "(?i)(^|[^a-z])(wires?|rigging|ropes?|stays?|shrouds?|halyards?|antenna_?wires?)([^a-z]|$)|張り線|空中線|索具|ワイヤ|ロープ"
const META := "thin_wire"

static var _re: RegEx


static func named(s: String) -> bool:
	if _re == null:
		_re = RegEx.create_from_string(NAME)
	return _re.search(s) != null


static func is_wire(m: Material) -> bool:
	return m != null and m.has_meta(META)


## 材質の名前か、その材質を使う部品の名前が全部、線の名前のもの
static func calm(model: Node) -> void:
	var use := {}    # 材質 -> 使っている部品が全部、線
	for mi: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		if mi.mesh == null:
			continue
		var line := named(String(mi.name))
		for s in mi.mesh.get_surface_count():
			var m := mi.get_active_material(s) as BaseMaterial3D
			if m:
				use[m] = bool(use.get(m, true)) and line
	for m: BaseMaterial3D in use:
		if not is_wire(m) and (use[m] or named(m.resource_name)):
			m.set_meta(META, [m.specular_mode, m.metallic_specular, m.metallic])
			m.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
			m.metallic_specular = 0.0
			m.metallic = 0.0


## もとの材質に戻す (書き出し用)
static func restore(m: BaseMaterial3D) -> void:
	if is_wire(m):
		var o: Array = m.get_meta(META)
		m.specular_mode = o[0]
		m.metallic_specular = o[1]
		m.metallic = o[2]
		m.remove_meta(META)
