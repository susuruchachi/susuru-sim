extends SceneTree
## 文字化けの検査: 画面に出す字がフォントにあるか。
##   godot --headless --path . -s tests/font_test.gd
## 失敗したら tools/make_fonts.py を実行してフォントを作り直す。

var failures := 0


func _initialize() -> void:
	var f := load(ProjectSettings.get_setting("gui/theme/custom_font")) as FontFile
	Glyphs.setup(f)
	# ソース (コメントは除く) と、同梱データの字
	var files := _files("res://sim", ["gd"]) + _files("res://assets", ["json"]) + ["res://main.tscn"]
	var seen := 0
	for path in files:
		var bad := {}
		for line in FileAccess.get_file_as_string(path).split("\n"):
			if path.ends_with(".gd"):
				line = _strip_comment(line)
			for i in line.length():
				var c := line.unicode_at(i)
				if c < 0x80:
					continue
				seen += 1
				if not Glyphs._invisible(c) and not f.has_char(c):
					bad[line[i]] = true
		if not bad.is_empty():
			check("%s の字" % path, false, "フォントに無い: " + "".join(bad.keys()))
	check("ソースの字がフォントにある", failures == 0, "%d ファイル %d 字" % [files.size(), seen])

	# 地図や利用者の名前によくある字
	for s in ["浚渫区域", "閘門 橙 檣 鍮", "髙﨑 齋藤 埠頭 鹽竈", "Łódź Þórshöfn São João İzmir Čačak", "Đà Nẵng Vũng Tàu", "Πειραιάς Владивосток Київ",
			"か\u3099 ガ ㍍ ① Ⅳ № ℃ ← ▲ ★ ♯"]:
		check("組み込み: " + s, Glyphs.can_show(s))

	# 名前の選び方: 現地の文字だけなら英語名、日本語・欧文はそのまま、どれも無ければ現地の文字
	check("名前: 英語を選ぶ", Glyphs.pick(["부산항", "", "Busan Port"]) == "Busan Port")
	check("名前: 元の名前を優先", Glyphs.pick(["観音埼灯台", "Kannon Saki"]) == "観音埼灯台")
	check("名前: 現地の文字だけ", Glyphs.pick(["", "부산항"]) == "부산항")
	var m := Seamarks.parse({"lat": 35.1, "lon": 129.0, "tags": {"seamark:type": "harbour", "name": "부산항"}})
	check("字を出せない間は種類を出す", Seamarks.label(m) == "港", Seamarks.label(m))

	# あとから足すフォント: 各言語の字が出せるようになるか
	for t in [["부산항 뷁", ["hangul"]], ["广州港 门 东", ["han_sc"]], ["硇洲岛 洺", ["han_sc", "han_jp", "han_more"]], ["ميناء جدة", ["arabic"]],
			["חיפה", ["hebrew"]], ["ท่าเรือกรุงเทพ", ["thai"]], ["मुंबई", ["devanagari"]], ["চট্টগ্রাম", ["bengali"]], ["சென்னை", ["tamil"]],
			["విశాఖ", ["telugu"]], ["കൊച്ചി", ["malayalam"]], ["ಮಂಗಳೂರು", ["kannada"]], ["કંડલા", ["gujarati"]], ["ਪੰਜਾਬ", ["gurmukhi"]],
			["ପାରାଦୀପ", ["oriya"]], ["කොළඹ", ["sinhala"]], ["ព្រះសីហនុ", ["khmer"]], ["ရန်ကုန်", ["myanmar"]], ["ბათუმი", ["georgian"]],
			["Երևան", ["armenian"]], ["ວຽງຈັນ", ["lao"]], ["ምጽዋ", ["ethiopic"]], ["🚢⚓", ["emoji"]]]:
		var before := Glyphs.can_show(t[0])
		for p in t[1]:
			if not Glyphs._packs.get(p, 0) is bool:
				Glyphs._add_pack(p, FileAccess.get_file_as_bytes("res://fontpacks/%s.woff2" % p))
		check("追加: " + t[0], not before and Glyphs.can_show(t[0]))
	check("足したあとは現地の名前を出す", Seamarks.label(m) == "부산항")
	check("足したあとも英語名を選ぶ", Glyphs.pick(["부산항", "Busan Port"]) == "Busan Port")
	for p in Glyphs.PACKS:
		for n in p[2]:
			if not FileAccess.file_exists("res://fontpacks/%s.woff2" % n):
				check("フォント %s がある" % n, false)
	print("失敗 %d" % failures)
	quit(1 if failures > 0 else 0)


func check(name: String, ok: bool, detail := "") -> void:
	print(("PASS " if ok else "FAIL ") + name + ("  " + detail if detail != "" else ""))
	if not ok:
		failures += 1


func _files(dir: String, exts: Array) -> Array:
	var out := []
	for d in DirAccess.get_directories_at(dir):
		out.append_array(_files(dir.path_join(d), exts))
	for n in DirAccess.get_files_at(dir):
		if n.get_extension() in exts:
			out.append(dir.path_join(n))
	return out


## 文字列の外の # から後ろを捨てる
func _strip_comment(line: String) -> String:
	var q := ""
	var i := 0
	while i < line.length():
		var ch := line[i]
		if q != "":
			if ch == "\\":
				i += 1
			elif ch == q:
				q = ""
		elif ch == "\"" or ch == "'":
			q = ch
		elif ch == "#":
			return line.left(i)
		i += 1
	return line
