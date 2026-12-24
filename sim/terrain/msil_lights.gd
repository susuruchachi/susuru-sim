class_name MsilLights
## 海上保安庁「海しる」 (https://www.msil.go.jp/) の航路標識 (灯浮標・灯標・灯台・その他の灯) を標識の記録にする。
## API は位置・名前・番号だけ (色・灯質・光達距離は無い) なので、名前から種類と色を推定し、灯質は日本でよくある値にする
## (説明に「推定」と出す)。OpenSeaMap に同じ標識 (80 m 以内) があればそちらを使う。
## 鍵は settings.cfg [msil] key (海しるのサイトで申し込める個人の鍵)。無ければお試しの鍵 (予告なく止まることがある)。

const LAYERS: Array[String] = ["buoy", "beacon", "lighthouse", "other"]
const TRIAL_KEY := "0e83ad5d93214e04abf37c970c32b641"
const URL := "https://api.msil.go.jp/lights/%s/v2/MapServer/1/query?f=geojson&where=1%%3D1&returnGeometry=true&outFields=*" \
	+ "&geometry=%.5f,%.5f,%.5f,%.5f&geometryType=esriGeometryEnvelope&inSR=4326&outSR=4326&spatialRel=esriSpatialRelIntersects&subscription-key=%s"
const SOURCE := "出典: 海しる (海上保安庁)"
## 海しるがある範囲 (日本のまわり)
const BOX := Rect2(122.0, 20.0, 32.0, 26.5)

static var _key := ""


static func covers(lat: float, lon: float) -> bool:
	return BOX.has_point(Vector2(lon, lat))


static func url(layer: String, w: float, s: float, e: float, n: float) -> String:
	if _key == "":
		var cf := ConfigFile.new()
		cf.load("user://settings.cfg")
		_key = str(cf.get_value("msil", "key", TRIAL_KEY)).strip_edges()
		if _key == "":
			_key = TRIAL_KEY
	return URL % [layer, w, s, e, n, _key]


## GeoJSON の地物 1 つ → 標識 (Seamarks.parse と同じ形)。使えなければ空
static func parse(f: Dictionary, layer: String) -> Dictionary:
	var g = f.get("geometry")
	if not (g is Dictionary) or g.get("type", "") != "Point":
		return {}
	var pr: Dictionary = f.get("properties", {})
	var nm := hankaku_to_zenkaku(str(pr.get("名称", "")))
	var m := {lat = float(g.coordinates[1]), lon = float(g.coordinates[0]), name = nm, shape = "", colours = [],
		pattern = "", category = "", topmark = "", topmark_colours = [], height = 0.0, msil = true}
	var lit := true
	var lc := "white"
	var ch := Seamarks.Ch.FL
	var grp := 1
	var per := 4.0
	match layer:
		"buoy", "beacon":
			var sfx := "buoy_" if layer == "buoy" else "beacon_"
			m.kind = layer
			m.shape = "pillar" if layer == "buoy" else "tower"
			var card := ""
			for k in ["北", "東", "南", "西"]:
				if nm.contains(k + "方位"):
					card = k
			var num := _number(nm)
			if card != "":
				m.type = sfx + "cardinal"
				m.category = {"北": "north", "東": "east", "南": "south", "西": "west"}[card]
				m.colours = Seamarks._colours({"北": "black;yellow", "南": "yellow;black",
					"東": "black;yellow;black", "西": "yellow;black;yellow"}[card])
				m.pattern = "horizontal"
				m.topmark = {"北": "2 cones up", "南": "2 cones down", "東": "2 cones base together", "西": "2 cones point together"}[card]
				m.topmark_colours = Seamarks._colours("black")
				ch = Seamarks.Ch.Q
				grp = {"北": 0, "東": 3, "南": 6, "西": 9}[card]
				per = {"北": 0.0, "東": 10.0, "南": 15.0, "西": 15.0}[card]
			elif nm.contains("安全水域"):
				m.type = sfx + "safe_water"
				m.colours = Seamarks._colours("red;white")
				m.pattern = "vertical"
				ch = Seamarks.Ch.MO
				per = 8.0
			elif nm.contains("孤立障害"):
				m.type = sfx + "isolated_danger"
				m.colours = Seamarks._colours("black;red;black")
				m.pattern = "horizontal"
				grp = 2
				per = 5.0
			elif num > 0:
				# 日本の番号付きの側面標識: 奇数 = 左舷 (緑)、偶数 = 右舷 (赤)
				m.type = sfx + "lateral"
				m.category = "port" if num % 2 == 1 else "starboard"
				lc = "green" if num % 2 == 1 else "red"
				m.colours = Seamarks._colours(lc)
			else:
				m.type = sfx + "special_purpose"
				lc = "yellow"
				m.colours = Seamarks._colours(lc)
			if layer == "beacon" and not nm.contains("灯"):
				lit = false
		"lighthouse":
			m.kind = "lighthouse" if nm.ends_with("灯台") and not nm.contains("堤") else "light"
			m.type = "light_major" if m.kind == "lighthouse" else "light_minor"
			per = 10.0 if m.kind == "lighthouse" else 4.0
			m.colours = Seamarks._colours("white")
		_:
			if nm.contains("浮標") and not nm.contains("灯"):
				m.kind = "buoy"
				m.type = "buoy_special_purpose"
				m.shape = "can"
				m.colours = Seamarks._colours("yellow")
				lit = false
			elif nm.contains("灯"):
				m.kind = "light"
				m.type = "light_minor"
				m.colours = Seamarks._colours("white")
				# 橋の灯・施設の灯は灯台の形を作らない (光だけ)
				m.no_shape = nm.contains("橋") or nm.contains("施設")
			else:
				m.kind = "other"
				m.type = "light_minor"
				lit = false
	if lit:
		m.light = {colours = Seamarks._colours(lc), ch = ch, alt = false, group = grp, period = per, height = 0.0,
			range = 0.0, sector = Vector2(-1, -1), directional = false, guess = true}
	return m


## 名前の「第N号」の N (無ければ 0)
static func _number(nm: String) -> int:
	var i := nm.find("第")
	if i < 0 or not nm.contains("号"):
		return 0
	var s := ""
	for c in nm.substr(i + 1):
		var u := c.unicode_at(0)
		if u >= 0xFF10 and u <= 0xFF19:
			c = char(u - 0xFF10 + 48)
		if c >= "0" and c <= "9":
			s += c
		else:
			break
	return s.to_int()


const _HK := "｡｢｣､･ｦｧｨｩｪｫｬｭｮｯｰｱｲｳｴｵｶｷｸｹｺｻｼｽｾｿﾀﾁﾂﾃﾄﾅﾆﾇﾈﾉﾊﾋﾌﾍﾎﾏﾐﾑﾒﾓﾔﾕﾖﾗﾘﾙﾚﾛﾜﾝ"
const _ZK := "。「」、・ヲァィゥェォャュョッーアイウエオカキクケコサシスセソタチツテトナニヌネノハヒフヘホマミムメモヤユヨラリルレロワン"


## 半角カナ → 全角 (濁点・半濁点も合わせる)。海しるの名前は半角カナが混じる
static func hankaku_to_zenkaku(s: String) -> String:
	var out := ""
	for c in s:
		var i := _HK.find(c)
		if c == "ﾞ" and out != "":
			var p := out.unicode_at(out.length() - 1)
			out = out.left(-1) + (char(0x30F4) if p == 0x30A6 else char(p + 1))
		elif c == "ﾟ" and out != "":
			out = out.left(-1) + char(out.unicode_at(out.length() - 1) + 2)
		elif i >= 0:
			out += _ZK[i]
		else:
			out += c
	return out
