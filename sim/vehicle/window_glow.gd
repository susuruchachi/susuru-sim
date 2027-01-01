class_name WindowGlow
## 光る材質 (emission) になっていない窓も、夜に光らせる。モデルの作り手によって窓の作り方はいろいろある:
##   1. 光る材質にしてある → そのまま (GlowMaterials)
##   2. 暗い色の板で、材質の名前が「Window」「窓」など (氷川丸など)
##   3. 透けるガラス (SketchUp の「Translucent_Glass_Gray」や、名前の無い半透明の材質)
##   4. 暗い色の小さな板で、材質はほかの所と共通 (SketchUp など) → WindowFinder が形で見分けて、別の材質に分ける
##   5. 窓の奥に部屋や通路を作ってある (Interior・Promenade_Wall・Ceiling_Light) → 壁と天井の明かりを光らせ、ガラスは透かす
##   6. 壁の画像に窓が描いてある → 自動では見分けられないので、乗り物の画面で材質を選んでもらう
## 決め方は記録の "lights" に入れる: windows = {材質の名前: "off" / "window" / "dark" / "nav" (航行灯。NavLamps)} (無ければ自動)、win_k = 明るさの倍率、
## win_tint = 光の色 (TINTS の番号)。もとの材質は meta に覚えておき、いつでも戻せる。

const META := "window_glow"   # もとの [emission_enabled, emission, energy, emission_texture, emission_operator]
const MASK_META := "window_mask"
## 選べる光らせ方: "" = 自動
const MODES := ["", "off", "window", "dark", "nav"]
const TINTS: Array[Color] = [Color(1.0, 0.72, 0.4), Color(1.0, 0.93, 0.82), Color(0.8, 0.9, 1.0)]
const ENERGY := 0.6
const NAMED := "(?i)window|porthole|port_?hole|skylight|舷窓|丸窓|角窓|窓|bullauge|fenster|hublot"
const GLASS := "(?i)(?<!fiber)(?<!fibre)glass|ガラス|硝子"
## 窓の名前が付いていても光らせない物: 枠・雨戸と、夜は暗くしておく操縦する所
const NOT := "(?i)frame|trim|sill|mullion|shutter|wiper|枠|雨戸|bridge|wheel_?house|cockpit|canopy|windshield|windscreen|search|telescope|船橋|操舵|操縦|風防|キャノピー|探照"
## 作り込んだ船内: 窓の奥の部屋 (Interior) と天井の明かり (Ceiling_Light) は夜に光らせる。
## 船橋の中 (Interior_Bridge)・床・扉は光らせない。船内のあるモデルは、手前のガラスを光らせずに中を見せる
const ROOM := "(?i)^interior([ ._#-]*\\d+)*$|^室内$"
const CEILING := "(?i)ceiling_?light|天井灯|天井の明かり"
## 遊歩甲板の通路の壁 (窓ガラスの奥に見える)
const PROMENADE := "(?i)^promenade[ _-]?wall([ ._#-]*\\d+)*$"
const ANY_ROOM := "(?i)^interior|^bridge_?interior|^室内|^promenade[ _-]?wall"
const CEILING_K := 2.5
const PROMENADE_K := 0.7 / ENERGY
const NOT_GLASS := "(?i)water|sea|ocean|smoke|flame|fire|net|wire|rope|shield|field|水|海|煙|炎|網"

static var _re := {}


## model の窓を光らせる (前の決め方は消して、やり直す)。plane = 飛行機: 風防を光らせないよう、名前が窓の物だけ。
## live = false: 別のスレッドで作る写し。昼夜の切り替えには登録しない
static func apply(model: Node, cfg: Dictionary, plane := false, live := true) -> void:
	ThinWires.calm(model)
	var items := list(model, plane)
	var modes: Dictionary = cfg.get("windows", {}) if cfg.get("windows") is Dictionary else {}
	var k := clampf(float(cfg.get("win_k", 1.0)), 0.05, 20.0)
	var tint := TINTS[clampi(int(cfg.get("win_tint", 0)), 0, TINTS.size() - 1)]
	for it: Dictionary in items:
		var mode := String(modes.get(it.key, ""))
		if mode == "":
			mode = it.auto
		for m: BaseMaterial3D in it.mats:
			_restore(m)
			if mode != "":
				_light(m, mode, k, tint, live)


## もとの材質に戻す (書き出し用)
static func restore(model: Node) -> void:
	for it: Dictionary in list(model):
		for m: BaseMaterial3D in it.mats:
			_restore(m)
			ThinWires.restore(m)


## モデルの材質の一覧。[{key: 名前, mats: 材質 (同じ物の両面用も), auto: 自動のときの光らせ方, glow: もとから光る}]
static func list(model: Node, plane := false) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var by := {}
	var seen := {}
	_walk(model, func(mi: MeshInstance3D):
		for i in mi.mesh.get_surface_count():
			var m := mi.get_active_material(i) as BaseMaterial3D
			if m == null:
				continue
			if not seen.has(m):
				var nm := m.resource_name if m.resource_name != "" else "材質"
				var key := nm
				var n := 1
				while by.has(key) and (m.resource_name == "" or not _same(by[key].mats[0], m)):
					n += 1
					key = "%s #%d" % [nm, n]
				if not by.has(key):
					by[key] = {"key": key, "mats": [], "auto": "", "glow": glows(m), "hint": true, "nav": true}
					out.append(by[key])
				by[key].mats.append(m)
				seen[m] = by[key]
			# 部品の名前が窓で、その材質がほかの部品に使われていなければ、窓とみなす
			if not (_has(NAMED, mi.name) and not _has(NOT, mi.name)):
				seen[m].hint = false
			if not NavLamps.is_part(mi.name):
				seen[m].nav = false)
	# もとから光る明かりがあるか (赤と緑の舷灯は数えない)、もとから光る窓があるか
	var lit := false
	var lit_named := false
	for it in out:
		if it.glow:
			var e: Color = _was(it.mats[0])[1]
			if _was(it.mats[0])[3] != null or minf(maxf(e.r, e.b), e.g) > 0.15 * maxf(e.r, maxf(e.g, e.b)) and e.r > 0.3 * e.g:
				lit = true
			lit_named = lit_named or it.hint or _has(NAMED, it.key)
	var rooms := out.any(func(it): return _has(ANY_ROOM, it.key))
	for it in out:
		it["lit"] = lit
		if not it.glow and NavLamps.is_lens(it.key, it.mats[0].albedo_color, it.nav):
			it.auto = "nav"
		elif not it.glow and not lit_named and _is_window(it, plane, lit or rooms):
			it.auto = "window"
	return out


## 名前から窓だと分かる材質か (ガラスは含まない)
static func is_named(it: Dictionary) -> bool:
	return it.hint or _has(NAMED, it.key) or _has(ROOM, it.key) or _has(CEILING, it.key) or _has(PROMENADE, it.key)


static func _is_window(it: Dictionary, plane: bool, lit: bool) -> bool:
	var m: BaseMaterial3D = it.mats[0]
	if _has(NOT, it.key):
		return false
	if is_named(it):
		return true
	# ここから先はガラス。画像付きは手すりや網のことが多く、もとから明かりのあるモデルでは作り手の考えを優先する
	if plane or lit or m.albedo_texture != null:
		return false
	if _has(GLASS, it.key):
		return true
	var a := m.albedo_color.a
	return _clear(m) and a > 0.02 and a < 0.95 and not _has(NOT_GLASS, it.key)


## 3D で押した所の材質の名前。o・d は model の親の座標での視線、xf は model の変換。当たらなければ ""
static func pick(model: Node3D, xf: Transform3D, o: Vector3, d: Vector3) -> String:
	var best := [INF, null]
	_walk(model, func(mi: MeshInstance3D):
		var t := Transform3D.IDENTITY
		var n: Node = mi
		while n != model:
			t = (n as Node3D).transform * t if n is Node3D else t
			n = n.get_parent()
		var inv := (xf * t).affine_inverse()
		var lo := inv * o
		var ld := (inv.basis * d).normalized()
		if not mi.get_aabb().grow(0.001).intersects_ray(lo, ld):
			return
		var tm := mi.mesh.generate_triangle_mesh()
		var hit := tm.intersect_ray(lo, ld) if tm else {}
		if hit.is_empty():
			return
		var far := o.distance_to(xf * t * (hit.position as Vector3))
		if far >= best[0]:
			return
		var f := int(hit.face_index)
		for i in mi.mesh.get_surface_count():
			if mi.mesh is ArrayMesh and (mi.mesh as ArrayMesh).surface_get_primitive_type(i) != Mesh.PRIMITIVE_TRIANGLES:
				continue
			var am := mi.mesh as ArrayMesh
			var c := 0
			if am:
				c = am.surface_get_array_index_len(i)
				c = (c if c > 0 else am.surface_get_array_len(i)) / 3
			if am == null or f < c:
				best[0] = far
				best[1] = mi.get_active_material(i)
				return
			f -= c)
	for it in list(model):
		if best[1] in it.mats:
			return it.key
	return ""


## どの面か分かるように、材質を水色に光らせる。戻すには apply をやり直す
static func flash(it: Dictionary) -> void:
	for m: BaseMaterial3D in it.mats:
		_restore(m)
		_keep(m)
		GlowMaterials.drop(m)
		m.emission_enabled = true
		m.emission = Color(0.1, 0.8, 1.0)
		m.emission_texture = null
		m.emission_energy_multiplier = 1.5


# ---------------------------------------------------------------- 材質

static func _light(m: BaseMaterial3D, mode: String, k: float, tint: Color, live: bool) -> void:
	var was_on := glows(m)
	if mode == "off":
		if was_on:
			_keep(m)
			GlowMaterials.drop(m)
			m.emission_enabled = false
		return
	if mode == "nav":
		m.set_meta(NavLamps.META, true)
	if was_on and mode in ["window", "nav"]:
		return   # もとから光る: 作り手の色と強さのまま
	_keep(m)
	GlowMaterials.drop(m)
	var tex := m.albedo_texture
	var mask: Texture2D = _mask(tex, mode == "dark", tint) if tex and mode != "nav" else null
	m.emission_enabled = true
	if mask:
		m.emission_operator = BaseMaterial3D.EMISSION_OP_ADD
		m.emission = Color.BLACK
		m.emission_texture = mask
	else:
		m.emission_texture = null
		m.emission = tint
		# 明るい黄色などで「明かりの点いた窓」の色に塗ってあれば、その色で光らせる
		var c := m.albedo_color
		if tex == null and maxf(c.r, c.g) > 0.5 and c.b < 0.75 * maxf(c.r, c.g) and c.g > 0.35 * c.r:
			m.emission = Color(c.r, c.g, c.b) / maxf(c.r, c.g)
	# 透けるガラスは、光も透ける分だけ弱く描かれる
	var e := ENERGY * k * _boost(m) * (CEILING_K if _has(CEILING, m.resource_name) else 1.0)
	if _has(PROMENADE, m.resource_name):
		e *= PROMENADE_K
	if mode == "nav":
		m.emission = NavLamps.hue(m.albedo_color)
		e = NavLamps.ENERGY * _boost(m)
	if live:
		GlowMaterials.put(m, e)
	else:
		m.emission_energy_multiplier = e


static func _boost(m: BaseMaterial3D) -> float:
	return 1.0 / clampf(m.albedo_color.a, 0.3, 1.0) if _clear(m) else 1.0


## まわりを照らす計算に使う、面の本当の明るさ (透けるガラスで強めた分を除く)
static func light_of(m: BaseMaterial3D) -> float:
	return GlowMaterials.energy_of(m) / (_boost(m) if m.has_meta(META) else 1.0)


## 半透明か (glTF の BLEND は TRANSPARENCY_ALPHA_DEPTH_PRE_PASS で読まれる)
static func _clear(m: BaseMaterial3D) -> bool:
	return m.transparency in [BaseMaterial3D.TRANSPARENCY_ALPHA, BaseMaterial3D.TRANSPARENCY_ALPHA_DEPTH_PRE_PASS]


## もとから光る材質か。光の強さ 0 を書いてあるだけの glTF (氷川丸など) でも emission_enabled になるので、色も見る
static func glows(m: BaseMaterial3D) -> bool:
	return _bright(_was(m))


## 今光る材質か (窓とみなして光らせた物も)
static func glows_now(m: BaseMaterial3D) -> bool:
	return m != null and _bright([m.emission_enabled, m.emission, 1.0, m.emission_texture])


static func _bright(w: Array) -> bool:
	return w[0] and (w[3] != null or maxf(w[1].r, maxf(w[1].g, w[1].b)) > 0.001)


static func _was(m: BaseMaterial3D) -> Array:
	return m.get_meta(META) if m.has_meta(META) else [m.emission_enabled, m.emission, GlowMaterials.energy_of(m), m.emission_texture, m.emission_operator]


static func _keep(m: BaseMaterial3D) -> void:
	if not m.has_meta(META):
		m.set_meta(META, _was(m))


static func _restore(m: BaseMaterial3D) -> void:
	m.remove_meta(NavLamps.META)
	if not m.has_meta(META):
		return
	var w: Array = m.get_meta(META)
	GlowMaterials.drop(m)
	m.emission_enabled = w[0]
	m.emission = w[1]
	m.emission_energy_multiplier = w[2]
	m.emission_texture = w[3]
	m.emission_operator = w[4]
	m.remove_meta(META)
	if w[0]:
		GlowMaterials.take(m)


## 画像の中の窓 (暗い所) だけを tint の色にした画像。wall = 壁の画像: まわりが明るい所にある小さな暗い所だけを窓とみなす
## (黒い船体などの広い暗がりは光らせない)。窓らしい所が無い、または全部がそうなら null (面ごと光らせる)
static func _mask(tex: Texture2D, wall: bool, tint: Color) -> Texture2D:
	var key := [wall, tint]
	var made: Dictionary = tex.get_meta(MASK_META) if tex.has_meta(MASK_META) else {}
	if made.has(key):
		return made[key]
	var img := tex.get_image()
	if img == null:
		return null
	img = img.duplicate()
	if img.is_compressed():
		img.decompress()
	img.clear_mipmaps()
	var side := maxi(img.get_width(), img.get_height())
	if side > 1024:
		img.resize(maxi(img.get_width() * 1024 / side, 1), maxi(img.get_height() * 1024 / side, 1), Image.INTERPOLATE_BILINEAR)
	img.convert(Image.FORMAT_L8)
	var w := img.get_width()
	var h := img.get_height()
	var px := img.get_data()
	var around := PackedByteArray()
	if wall:
		var b := img.duplicate() as Image
		b.generate_mipmaps()
		b.resize(maxi(w / 24, 1), maxi(h / 24, 1), Image.INTERPOLATE_TRILINEAR)
		b.resize(w, h, Image.INTERPOLATE_BILINEAR)
		b.convert(Image.FORMAT_L8)
		b.clear_mipmaps()
		around = b.get_data()
	var rgb := [int(tint.r * 255.0), int(tint.g * 255.0), int(tint.b * 255.0)]
	var out := PackedByteArray()
	out.resize(w * h * 3)
	var n := 0
	for i in w * h:
		var v := px[i]
		if v < 100 and (not wall or (around[i] > 140 and around[i] > 2 * v)):
			n += 1
			out[3 * i] = rgb[0]
			out[3 * i + 1] = rgb[1]
			out[3 * i + 2] = rgb[2]
	var share := float(n) / maxf(w * h, 1.0)
	var t: Texture2D = null
	if wall or (share > 0.03 and share < 0.95):
		var o := Image.create_from_data(w, h, false, Image.FORMAT_RGB8, out)
		o.generate_mipmaps()
		t = ImageTexture.create_from_image(o)
	made[key] = t
	tex.set_meta(MASK_META, made)
	return t


static func _same(a: BaseMaterial3D, b: BaseMaterial3D) -> bool:
	return a.albedo_color == b.albedo_color and a.albedo_texture == b.albedo_texture and glows(a) == glows(b)


static func _walk(n: Node, f: Callable) -> void:
	if n is MeshInstance3D and n.mesh:
		f.call(n)
	for c in n.get_children():
		_walk(c, f)


static func _has(pattern: String, text: String) -> bool:
	if not _re.has(pattern):
		_re[pattern] = RegEx.create_from_string(pattern)
	return (_re[pattern] as RegEx).search(text) != null
