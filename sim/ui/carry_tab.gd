class_name CarryTab
extends VBoxContainer
## 乗り物の設定ページの「引き継ぎ」。前に作ったお船シミュレーター・フライトシムが書き出したファイル
## (まとめた .zip でも、1 台の設定だけの .json でも) と、宇宙船シムが書き出した .json から、選んだ乗り物の設定を引き継ぐ。
## 行ごとに、どの乗り物へ入れるかを選べる (新しく足す / 保存してある乗り物に当てはめる)。

const TMP := "user://import_carry.zip"
const NEW := "＋ 新しい乗り物として足す"

var panel: ModelPanel
var entries: Array = []   # ShipSimPack.entry / FlightSimPack.entries_in の行 + {on, target: 記録の id ("" = 新しく足す)}
var keep: CheckBox
var _bytes := PackedByteArray()   # 宇宙船シムのファイルの中身 (モデルも入っている)
var _path := ""           # 開いている .zip ("" = .json)
var _waiting := false     # このページのボタンからファイルを選んでいる
var _busy := false
var _list: VBoxContainer
var _extra: CheckBox      # 宇宙の港と航海の成績
var _ports_before := ""    # 取り消し用
var _pick_card: Control
var _part_card: Control
var _checks := {}
var _go: Button
var _undo: Button
var _status: Label
var _status2: Label   # 下のボタンの近くにも同じことを出す
var _before: Array = []   # 直前の引き継ぎの前の記録 (新しく足したものは {id, added})


func _init(p: ModelPanel) -> void:
	panel = p
	add_theme_constant_override("separation", 6)
	var card := panel._card(self, "前のシミュレーターから")
	panel._note(card, "前のお船シミュレーター・フライトシム・宇宙船シムで書き出したファイルを開きます。"
		+ "まとめた .zip なら何台でも一度に、1 台の設定だけの .json でも引き継げます。\n"
		+ "・お船シム: 船の保存の「ZIPで保存」か「ファイルに保存」\n・フライトシム: 「まとめてZIP」か「設定をダウンロード」\n・宇宙船シム: 設定の「ファイルに書き出す」か、艦ごとの書き出し（space-ships-….json / ship-….json）")
	var open := panel._button("書き出したファイルを開く")
	open.pressed.connect(_open)
	if OS.has_feature("web"):
		open.button_down.connect(panel._open_file_web_armed)
	card.add_child(open)
	_status = panel._note(card, "")
	_undo = panel._button("直前の引き継ぎを取り消す")
	_undo.pressed.connect(undo)
	_undo.visible = false
	card.add_child(_undo)

	card = panel._card(self, "引き継ぐ乗り物")
	_pick_card = card.get_parent()
	var row := HBoxContainer.new()
	card.add_child(row)
	for it in [["全部選ぶ", true], ["全部外す", false]]:
		var b := panel._button(it[0])
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.pressed.connect(func():
			for e: Dictionary in entries:
				e.on = it[1] and _why_not(e) == ""
			_show())
		row.add_child(b)
	_list = VBoxContainer.new()
	card.add_child(_list)
	_extra = CheckBox.new()
	_extra.focus_mode = Control.FOCUS_NONE
	_extra.visible = false
	_extra.toggled.connect(func(_on): _label())
	card.add_child(_extra)

	card = panel._card(self, "引き継ぐ設定")
	_part_card = card.get_parent()
	keep = _check("今の設定がある項目は、そのまま残す", true)
	card.add_child(keep)
	panel._note(card, "保存してある乗り物に当てはめるときの決まりです。外すと、前のシミュレーターの設定で上書きします。")
	for k: String in ShipSimPack.PARTS:
		_checks[k] = _check(ShipSimPack.PARTS[k][0], ShipSimPack.PARTS[k][1])
		card.add_child(_checks[k])
	panel._note(card, "項目は船の分です。飛行機と宇宙船は、部品・重心・重さなどの設定を丸ごと引き継ぎます。")
	_go = panel._button("")
	_go.pressed.connect(run)
	add_child(_go)
	_status2 = panel._note(self, "")
	_show()


func _check(text: String, on: bool) -> CheckBox:
	var c := CheckBox.new()
	c.text = text
	c.focus_mode = Control.FOCUS_NONE
	c.mouse_filter = Control.MOUSE_FILTER_PASS
	c.button_pressed = on
	return c


func _open() -> void:
	if _busy:
		return
	_waiting = true
	panel._open_file()


## 選ばれたファイルが前のシミュレーターのものなら受け取る。
## お船シムのファイルは「ファイルを開く」から選んでもここへ来る。フライトシムのファイルは、このページから選んだときだけ
func take(path: String, bytes: PackedByteArray, fname: String) -> bool:
	var mine := _waiting
	_waiting = false
	var ext := fname.get_extension().to_lower()
	if not ext in ["zip", "json", ""] or _busy:
		return false
	var head := bytes.slice(0, 2)
	if bytes.is_empty():
		var f := FileAccess.open(path, FileAccess.READ)
		head = f.get_buffer(2) if f else PackedByteArray()
	if head.size() < 2:
		return false
	var got := []
	var _extras := false
	var zip := ""
	if head.get_string_from_ascii() == "PK":
		zip = path
		if not bytes.is_empty():
			var f := FileAccess.open(TMP, FileAccess.WRITE)
			if f == null:
				return false
			f.store_buffer(bytes)
			f.close()
			zip = TMP
		var zr := ZIPReader.new()
		if zr.open(zip) != OK:
			return false
		got = ShipSimPack.entries_in(zr)
		if mine:
			got += FlightSimPack.entries_in(zr)
		zr.close()
	elif ext != "zip":
		if bytes.is_empty():
			bytes = FileAccess.get_file_as_bytes(path)
		if SpaceSimPack.is_pack(bytes):
			got = SpaceSimPack.entries_in(bytes)
			if got.is_empty() and SpacePorts.describe(SpaceSimPack.extras.get("x")) == "":
				return false
			_bytes = bytes
			_extras = true
			got.append({"kind": "extras", "name": SpacePorts.describe(SpaceSimPack.extras.get("x")), "cfg": {}, "file": "", "model": null})
		# 先頭に印 (BOM) や空白があっても読む。JSON でないものは何も見つからない
		var j := JSON.new()
		if got.is_empty() and j.parse(bytes.get_string_from_utf8()) == OK:
			if ShipSimPack.is_config(j.data):
				got = [ShipSimPack.entry(j.data)]
			elif mine and PlaneConfig.is_config(j.data):
				got = [{"kind": "plane", "name": String(j.data.get("name", fname.get_basename())), "cfg": j.data, "file": ""}]
	if got.is_empty():
		if zip == TMP:
			DirAccess.remove_absolute(TMP)
		return false
	if _path == TMP and zip != TMP:
		DirAccess.remove_absolute(TMP)
	_path = zip
	_extra.visible = false
	if _extras:
		var x: Dictionary = got.pop_back()
		_extra.text = "%s も引き継ぐ" % x.name
		_extra.visible = x.name != ""
		_extra.button_pressed = _extra.visible
	if not _extras:
		_bytes = PackedByteArray()
	entries = got
	_match()
	if entries.is_empty():
		_say("%s が見つかりました。下のボタンで引き継ぎます。" % _extra.text.trim_suffix(" も引き継ぐ"))
	else:
		_say("%d 台の設定が見つかりました。引き継ぐ乗り物と入れる先を確かめて、下のボタンを押してください。" % entries.size())
	_show()
	panel.tabs.current_tab = panel.tabs.get_tab_idx_from_control(_page())
	return true


## このページ (tabs の直接の子)
func _page() -> Control:
	var c: Node = self
	while c.get_parent() != panel.tabs:
		c = c.get_parent()
	return c


## 入れる先を決める: 前に引き継いだもの → 同じ名前 → 同じモデルの船 (そのモデルの船がどちらにも 1 隻だけのとき) → 新しく足す
func _match() -> void:
	var recs := VehicleLibrary.list()
	var used := {}
	for e: Dictionary in entries:
		e.target = ""
	for how in 3:
		for e: Dictionary in entries:
			if e.target != "":
				continue
			var hit := recs.filter(func(r):
				if Flight.kind_of(r) != e.kind or used.has(r.id):
					return false
				if how == 0:
					return String(r.get("plane", {}).get("from", "") if e.kind != "ship" else r.get("from_sim", "")) == e.name
				if how == 1:
					return String(r.get("name", "")).strip_edges() == String(e.name).strip_edges()
				return _same_model(e, r))
			if hit.is_empty() or (how == 2 and (hit.size() > 1 or entries.filter(func(x): return x.get("id", "") == e.get("id", "")).size() > 1)):
				continue
			e.target = hit[0].id
			used[e.target] = true
	for e: Dictionary in entries:
		e.on = _why_not(e) == ""


## 前のシムのモデルの印は、sha256 の前半
static func _same_model(e: Dictionary, r: Dictionary) -> bool:
	var id := String(e.get("id", ""))
	return id.length() == 32 and String(r.get("model", {}).get("sha256", "")).begins_with(id)


## 引き継げない理由 ("" = できる)
func _why_not(e: Dictionary) -> String:
	if e.kind != "spacecraft" and e.target == "" and e.file == "" and _model_from(e).is_empty():
		return "モデルが入っていません。入れる先を選んでください"
	return ""


## 新しく足すとき、同じモデルを使っている船がもうあれば、そのモデルを使う
func _model_from(e: Dictionary) -> Dictionary:
	for r: Dictionary in VehicleLibrary.list():
		if _same_model(e, r):
			return r["model"]
	return {}


func _show() -> void:
	_pick_card.visible = not entries.is_empty() or _extra.visible
	_part_card.visible = _pick_card.visible
	_go.visible = _pick_card.visible
	for c in _list.get_children():
		c.queue_free()
	var recs := VehicleLibrary.list()
	for e: Dictionary in entries:
		Glyphs.can_show(e.name)
		var c := _check("%s（%s）" % [e.name, VehicleLibrary.KINDS[e.kind]], e.on)
		c.clip_text = true
		c.toggled.connect(func(on):
			e.on = on
			_label())
		_list.add_child(c)
		var o := OptionButton.new()
		o.focus_mode = Control.FOCUS_NONE
		o.mouse_filter = Control.MOUSE_FILTER_PASS
		o.custom_minimum_size = Vector2(0, 36)
		o.clip_text = true
		var ids := [""]
		o.add_item(NEW)
		for r: Dictionary in recs:
			if Flight.kind_of(r) == e.kind:
				ids.append(r.id)
				o.add_item("→「%s」に当てはめる" % r.get("name", ""))
		o.select(maxi(ids.find(e.target), 0))
		_list.add_child(o)
		var why := panel._note(_list, _why_not(e))
		why.visible = why.text != ""
		o.item_selected.connect(func(i):
			e.target = ids[i]
			why.text = _why_not(e)
			why.visible = why.text != ""
			c.button_pressed = why.text == "")
	_label()


func _label() -> void:
	var n := entries.filter(func(e): return e.on).size()
	var more := _extra.visible and _extra.button_pressed
	_go.text = "選んだ %d 台の設定を引き継ぐ" % n if n > 0 or not more else "引き継ぐ"
	_go.disabled = n == 0 and not more or _busy


func _say(t: String) -> void:
	_status.text = t
	_status2.text = t


func parts() -> Array:
	return _checks.keys().filter(func(k): return _checks[k].button_pressed)


## 選んだものを 1 台ずつ引き継ぐ
func run() -> void:
	if _busy:
		return
	_busy = true
	_label()
	var todo := entries.filter(func(e): return e.on)
	var zr: ZIPReader = null
	if _path != "":
		zr = ZIPReader.new()
		if zr.open(_path) != OK:
			_busy = false
			_label()
			_say("ファイルをもう一度開いてください。")
			return
	var use := parts()
	var hold := keep.button_pressed
	var before := []
	var done := 0
	var bad := PackedStringArray()
	for i in todo.size():
		var e: Dictionary = todo[i]
		_say("引き継いでいます… %d / %d「%s」" % [i + 1, todo.size(), e.name])
		var rec := VehicleLibrary.load_record(e.target) if e.target != "" else VehicleLibrary.new_record(e.kind)
		var old := rec.duplicate(true)
		var why: String
		if rec.is_empty():
			why = "入れる先がありません"
		elif e.kind == "plane":
			why = await _plane(e, rec, zr, hold)
		elif e.kind == "spacecraft":
			why = await _space(e, rec, hold)
		else:
			why = await _ship(e, rec, zr, use, hold)
		var ok := not why.begins_with("!") and not rec.is_empty()
		if ok:
			ok = VehicleLibrary.save_record(rec)
			if not ok:
				why = "!保存できませんでした"
		if ok:
			done += 1
			before.append(old if e.target != "" else {"id": rec.id, "added": true})
			e.target = rec.id   # もう一度押しても増えない
			e.on = false
		if why != "":
			bad.append("・%s: %s" % [e.name, why.trim_prefix("!")])
	if zr:
		zr.close()
	var more := ""
	_ports_before = ""
	if _extra.visible and _extra.button_pressed:
		_ports_before = JSON.stringify(SpacePorts.data())
		var b := _bytes
		var x: Dictionary = SpaceSimPack.extras
		var got: int = await panel.sync.threaded(func(): return SpacePorts.take(x.x, b, x.cuts))
		more = "\n宇宙の港と航海の成績も引き継ぎました（港 %d か所）。飛んでいるときの「港」の画面に出ます。" % got
		_extra.button_pressed = false
	_busy = false
	if not before.is_empty() or more != "":
		_before = before
	_undo.visible = not _before.is_empty() or more != ""
	_after(before.map(func(r): return r.id))
	_say("%d 台の設定を引き継いで保存しました。%s%s" % [done, more, "\n" + "\n".join(bad) if not bad.is_empty() else ""])


## 戻り値: 気をつけること。"!" で始まれば引き継げなかった理由
func _plane(e: Dictionary, rec: Dictionary, zr: ZIPReader, hold: bool) -> String:
	var pl: Dictionary = rec.get("plane", {})
	if e.target == "":
		rec["model"] = await panel.sync.threaded(func(): return FlightSimPack.store_from(zr, e.file)) if zr else {}
		if rec["model"].is_empty():
			return "!モデルが読めませんでした"
		rec["name"] = e.name
	elif hold and not (pl.get("build", {}) as Dictionary).is_empty():
		return "!部品の設定がもうあるので、そのまま残しました"
	pl["build"] = FlightSimPack.clean(e.cfg)
	pl["from"] = e.name
	rec["plane"] = pl
	return ""


func _space(e: Dictionary, rec: Dictionary, hold: bool) -> String:
	var pl: Dictionary = rec.get("plane", {})
	var why := ""
	if e.target != "" and hold and not (pl.get("rocket", {}) as Dictionary).is_empty():
		return "!設定がもうあるので、そのまま残しました（下の「そのまま残す」を外すと上書きします）"
	if e.target == "" or e.model is Dictionary:
		var b := _bytes
		var m: Dictionary = await panel.sync.threaded(func(): return SpaceSimPack.store_model(e, b))
		if m.is_empty() and e.target == "":
			if (e.cfg.get("hull", {}) as Dictionary).get("hasModel", false):
				why = "モデルがファイルに入っていないので、同じ大きさの箱で作りました。「モデルだけ差し替える」で入れられます"
			m = SpaceSimPack.store_box(e.cfg)
		if not m.is_empty():
			rec["model"] = m
	if e.target == "":
		rec["name"] = e.name
	rec["kind"] = "spacecraft"
	var made := SpaceSimPack.to_plane(e.cfg)
	pl.erase("build")
	pl.merge(made, true)
	pl["from"] = e.name
	rec["plane"] = pl
	return why


func _ship(e: Dictionary, rec: Dictionary, zr: ZIPReader, use: Array, hold: bool) -> String:
	if e.target == "":
		rec["name"] = e.name
		var m := {}
		if e.file != "" and zr:
			m = await panel.sync.threaded(func(): return FlightSimPack.store_from(zr, e.file))
		if m.is_empty():
			m = _model_from(e).duplicate()
		if m.is_empty():
			return "!モデルが読めませんでした"
		rec["model"] = m
	var p := VehicleLibrary.model_path(rec["model"])
	if p == "":
		p = await panel.sync.download_model(rec["model"])
	if p == "":
		return "!モデルがこのデバイスにありません"
	await get_tree().process_frame
	ColladaLoader.scale_fix = rec.get("dae_scale_fix", [])
	var node := ModelLoader.load_model(p)
	ModelLoader.last_vehicle = {}
	if node == null:
		return "!モデルが読めませんでした"
	var longest := ShipSimPack.longest_side(node)   # 海面の板も入れた大きさ (前のシムと同じ)
	ModelPanel.remove_sea_planes(node)
	var a := HullAnalyzer.from_model(node)
	var is_sub := SubParts.model_is_submarine(node)
	var why: Variant = await panel.sync.threaded(func(): return ShipSimPack.apply(e.cfg, rec, a, longest, use, hold, is_sub))
	node.free()
	if why == null:
		return "!船の形が作れませんでした"
	rec["from_sim"] = e.name
	return why


## 直前の引き継ぎを取り消す
func undo() -> void:
	if _busy or _before.is_empty() and _ports_before == "":
		return
	if _ports_before != "":
		SpacePorts.set_data(JSON.parse_string(_ports_before))
		_ports_before = ""
	var ids := []
	for r: Dictionary in _before:
		ids.append(r.id)
		if r.get("added", false):
			VehicleLibrary.delete_record(r.id)
		else:
			r["rev"] = maxi(int(r.get("rev", 0)), int(VehicleLibrary.load_record(r.id).get("rev", 0)))
			VehicleLibrary.save_record(r)
	_before = []
	_undo.visible = false
	_after(ids)
	_match()
	_show()
	_say("引き継ぐ前の設定に戻しました。")


func _after(ids: Array) -> void:
	_show()
	panel._refresh_list()
	panel.sync.sync()
	panel.records_changed(ids)
