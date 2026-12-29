class_name PlaneLights
extends Node3D
## 飛行機の灯り (部品の設定の「灯り」): 航行灯・ビーコン・ストロボは光る点、着陸灯は前を照らす光 (脚を出しているときだけ)

var _items: Array = []
var _t := 0.0


func setup(spec: AircraftSpec) -> void:
	var spots := 0
	for l: Dictionary in spec.lights:
		var mi := MeshInstance3D.new()
		var q := QuadMesh.new()
		q.size = Vector2.ONE * clampf(0.03 * spec.length, 0.15, 0.9)
		mi.mesh = q
		var m := StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
		m.albedo_texture = _glow()
		m.albedo_color = l.color
		mi.material_override = m
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.position = l.pos
		add_child(mi)
		var sp: SpotLight3D = null
		if l.landing and spots < 2:
			spots += 1
			sp = SpotLight3D.new()
			sp.light_color = l.color
			sp.light_energy = 14.0
			sp.spot_range = l.range
			sp.spot_angle = minf(l.spread, 60.0)
			sp.spot_attenuation = 0.8
			sp.transform = Transform3D((l.basis as Basis) * Basis(Vector3.RIGHT, -deg_to_rad(l.down)), l.pos)
			add_child(sp)
		_items.append([mi, l, sp])


static var _tex: GradientTexture2D


static func _glow() -> Texture2D:
	if _tex == null:
		_tex = GradientTexture2D.new()
		_tex.width = 64
		_tex.height = 64
		_tex.fill = GradientTexture2D.FILL_RADIAL
		_tex.fill_from = Vector2(0.5, 0.5)
		_tex.fill_to = Vector2(0.5, 0.0)
		var g := Gradient.new()
		g.offsets = PackedFloat32Array([0.0, 0.18, 0.45, 1.0])
		g.colors = PackedColorArray([Color.WHITE, Color(1, 1, 1, 0.85), Color(1, 1, 1, 0.18), Color(1, 1, 1, 0)])
		_tex.gradient = g
	return _tex


func update(dt: float, a: Airplane) -> void:
	_t = fmod(_t + dt, 60.0)
	for it: Array in _items:
		var l: Dictionary = it[1]
		var on := 1.0
		match String(l.blink):
			"pulse": on = smoothstep(0.55, 1.0, sin(_t * TAU / 1.2))
			"strobe": on = 1.0 if fmod(_t, 1.2) < 0.06 or absf(fmod(_t, 1.2) - 0.2) < 0.03 else 0.0
		if l.landing:
			on = 1.0 if a.landing_light and a.gear_pos > 0.5 else 0.0
		if a.wrecked:
			on = 0.0
		# 消えている間も visible は切らない: 物理補間つきの機体では、隠した物を出した最初の 1 フレームが
		# 補間前の位置に描かれ、速い機体ほど光が前などへ飛んで見える (1000 m/s で約 10 m)。透明にして消す
		it[0].material_override.albedo_color = Color(l.color, on)
		if it[2]:
			it[2].visible = on > 0.5
