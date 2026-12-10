class_name SkpScale
## SketchUp (.skp) から「均等に縮小された部品の置き方」だけを読む。
##
## SketchUp は部品を均等に縮小すると、その縮尺を変換行列の w (16 番目の値) に「割る数」としてしまう。
## 古い SketchUp (2016 など) の COLLADA (.dae) 書き出しはこの w を捨てるので、.dae では
## 錨チェーンなどが元の大きさ (数倍) のまま、位置も縮小前の値で出てくる。
## .dae には正しい縮尺が残らないので、元の .skp から w の付いた行列を読み、.dae を読むときに掛け直す
## (ColladaLoader.scale_fix)。
##
## .skp (2021 以降の形式) は zip で、中の model.dat は「2 バイトの印 + 4 バイトの長さ + 中身」の入れ子。
## 部品の置き方は印 66 19 の中身に 13 個の double (3x3 を行ごと、移動、縮尺) が入っている
## (OpenSKP (MIT) の調べによる)。

static var last_error := ""

## 入れ子になり得る印 (OpenSKP の CONTAINER_TAGS)
const CONTAINERS := [
	"F401", "F701", "D430", "D530", "C832", "7C15", "8813", "8913", "8A13", "8B13", "8C13", "8D13",
	"4C1D", "6419", "F901", "7017", "7117", "D007", "C409", "9411", "9511", "0F01", "384A", "B80B",
	"9713", "2C4C", "AC0D", "AE0D", "F601", "F801", "983A", "993A", "8C3C", "8D3C", "9113", "9213",
	"6942", "6C42", "6842", "9313", "5C44",
]


## .skp の中身から、縮尺が 1 でない置き方を [m0..m8 (3x3 を行ごと), tx, ty, tz, 縮尺] の配列の並びで返す
static func read(skp_bytes: PackedByteArray) -> Array:
	last_error = ""
	# 2021 以降の .skp は「SketchUp Model{版}」の見出しのあとに zip が続く
	var head := skp_bytes.slice(0, mini(skp_bytes.size(), 4096))
	var zip_at := -1
	for i in head.size() - 3:
		if head[i] == 0x50 and head[i + 1] == 0x4B and head[i + 2] == 3 and head[i + 3] == 4:
			zip_at = i
			break
	if zip_at < 0:
		last_error = "この .skp は古い形式 (SketchUp 2020 以前) なので読めません。SketchUp 2021 以降で保存し直してください"
		return []
	var tmp := "user://skp_tmp.zip"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		last_error = "一時ファイルを書けません"
		return []
	f.store_buffer(skp_bytes)
	f.close()
	var zr := ZIPReader.new()
	var data := PackedByteArray()
	if zr.open(tmp) == OK:
		for n in zr.get_files():
			if n.get_file() == "model.dat":
				data = zr.read_file(n)
				break
		zr.close()
	DirAccess.remove_absolute(tmp)
	if data.is_empty():
		last_error = ".skp の中に model.dat がありません"
		return []
	var cont := {}
	for t: String in CONTAINERS:
		cont[t.hex_decode().decode_u16(0)] = true
	var tag_inst := "6619".hex_decode().decode_u16(0)
	var out: Array = []
	# 入れ子は再帰でなく、範囲の積み上げでたどる
	var stack: Array = [[0, data.size()]]
	while not stack.is_empty():
		var r: Array = stack.pop_back()
		var p: int = r[0]
		var e: int = r[1]
		while p <= e - 6:
			var tag := data.decode_u16(p)
			var size := data.decode_u32(p + 2)
			if p + 6 + size > e:
				break
			if size > 0 and cont.has(tag):
				stack.append([p + 6, p + 6 + size])
			elif tag == tag_inst and size >= 104:
				var w := data.decode_double(p + 6 + 96)
				if w != 1.0 and w > 0.0:
					var m := []
					for i in 13:
						m.append(data.decode_double(p + 6 + i * 8))
					out.append(m)
			p += 6 + size
	return out
