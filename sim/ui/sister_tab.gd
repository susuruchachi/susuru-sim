class_name SisterTab
extends VBoxContainer
## 乗り物の設定ページの「姉妹船」。ほかの船と、視点・煙突などの設定を共有する (SisterShips)。

var panel: ModelPanel
var _note: Label
var _members: VBoxContainer
var _box: VBoxContainer
var _checks := {}
var _pick_label: Label
var _pick: OptionButton
var _ids: Array = []
var _pull: Button
var _push: Button
var _leave: Button
var _status: Label
var _busy := false
var _armed: Button
var _loading := false


func _init(p: ModelPanel) -> void:
	panel = p
	add_theme_constant_override("separation", 6)
	var card := panel._card(self, "姉妹船と設定を共有")
	_note = panel._note(card, "")
	_members = VBoxContainer.new()
	card.add_child(_members)
	card = panel._card(self, "共有する設定")
	for k: String in SisterShips.PARTS:
		var c := CheckBox.new()
		c.text = SisterShips.PARTS[k][0]
		c.focus_mode = Control.FOCUS_NONE
		c.mouse_filter = Control.MOUSE_FILTER_PASS
		c.button_pressed = SisterShips.PARTS[k][2]
		c.toggled.connect(func(_on): _parts_edited())
		card.add_child(c)
		_checks[k] = c
	card = panel._card(self, "相手の船")
	_box = card
	_pick_label = panel._note(card, "")
	_pick = OptionButton.new()
	_pick.focus_mode = Control.FOCUS_NONE
	_pick.custom_minimum_size = Vector2(0, 40)
	_pick.clip_text = true
	_pick.item_selected.connect(func(_i): _picked())
	card.add_child(_pick)
	_pull = _confirm_button("選んだ船の設定を、この船に写して共有", _do_pull)
	_push = _confirm_button("この船の設定を、選んだ船に写して共有", _do_push)
	_leave = _confirm_button("この船を共有から外す", _do_leave)
	_status = panel._note(self, "")
	move_child(_checks.values()[0].get_parent().get_parent(), -1)  # 相手を選ぶ欄を先に見せる
	# ページを出したとき・別の船を開き終えたとき
	for sig: Signal in [visibility_changed, panel.history_changed]:
		sig.connect(func():
			if is_visible_in_tree() and not _busy:
				refresh())


## 上書きになるので、2 回押して実行する
func _confirm_button(text: String, run: Callable) -> Button:
	var b := panel._button(text)
	b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	b.pressed.connect(func():
		if _busy:
			return
		if _armed != b:
			_disarm()
			_armed = b
			b.set_meta("text", b.text)
			b.text = "もう一度押すと実行します"
			return
		_disarm()
		_busy = true
		await run.call()
		_busy = false)
	_box.add_child(b)
	return b


func _disarm() -> void:
	if _armed:
		_armed.text = _armed.get_meta("text")
	_armed = null


func _parts() -> Array:
	return _checks.keys().filter(func(k): return _checks[k].button_pressed)


func _show_parts(parts: Array) -> void:
	_loading = true
	for k: String in _checks:
		_checks[k].button_pressed = k in parts
	_loading = false


static func _length(r: Dictionary) -> float:
	var l := float(r.get("ship", {}).get("length_m", 0.0))
	return l if l > 0.0 else float(r.get("frame", {}).get("loa", 0.0))


func refresh() -> void:
	_disarm()
	for c in _members.get_children():
		c.queue_free()
	var me := panel._record
	var saved := panel.model != null and panel.spec != null and int(me.get("rev", 0)) > 0
	var mates := SisterShips.others(me) if saved else []
	var grouped := not mates.is_empty()
	_box.get_parent().visible = saved
	for c: Control in [_pick_label, _pick, _push]:
		c.visible = saved
	for k: String in _checks:
		_checks[k].disabled = not saved
	_pull.visible = saved and not grouped
	_leave.visible = grouped
	if not saved:
		_note.text = "姉妹船どうしで、視点や煙突などの設定を共有できます。先に船のモデルを開いて、「保存」で保存してください。"
		return
	if grouped:
		_note.text = "「%s」は次の船と設定を共有しています。どれか 1 隻で変えると、ほかの船も同じになります。" % me.get("name", "")
		for m: Dictionary in mates:
			var b := panel._button(String(m.get("name", "?")))
			b.alignment = HORIZONTAL_ALIGNMENT_LEFT
			b.tooltip_text = "この船を開く"
			b.pressed.connect(func():
				if not _busy:
					panel.open_record(m))
			_members.add_child(b)
		_show_parts(SisterShips.parts_of(me))
	else:
		_note.text = "姉妹船どうしで、視点や煙突などの設定を共有できます。共有したあとは、どちらで変えても両方に反映されます。" \
			+ "位置は船の大きさと向きに合わせて直します。"
	_pick_label.text = "共有に加える船" if grouped else "共有する相手（長さが近い順）"
	var in_group := mates.map(func(m): return m["id"])
	var len := panel.spec.length_overall
	var recs := VehicleLibrary.list().filter(func(r):
		return String(r.get("kind", "ship")) == "ship" and r["id"] != me["id"] and not in_group.has(r["id"]))
	recs.sort_custom(func(a, b): return absf(_length(a) - len) < absf(_length(b) - len))
	var keep: String = _ids[_pick.selected] if _pick.selected >= 0 and _pick.selected < _ids.size() else ""
	_ids = recs.map(func(r): return r["id"])
	_pick.clear()
	for r: Dictionary in recs:
		var l := _length(r)
		_pick.add_item(String(r.get("name", "?")) + ("（%.0f m）" % l if l > 0.0 else ""))
	_pick.select(maxi(_ids.find(keep), 0) if not _ids.is_empty() else -1)
	_pull.disabled = _ids.is_empty()
	_push.disabled = _ids.is_empty()
	if _ids.is_empty():
		_pick_label.text = "ほかに保存した船がありません。" if not grouped else "ほかに加えられる船はありません。"
	_picked()


## 相手がもう別の船と共有しているなら、その組の項目に合わせておく
func _picked() -> void:
	_disarm()
	if _pull.visible and _pick.selected >= 0:
		var o := VehicleLibrary.load_record(_ids[_pick.selected])
		if not SisterShips.others(o).is_empty():
			_show_parts(SisterShips.parts_of(o))


## 使えるようになるまで待つ: 位置を直す手がかり (frame) の無い船は、モデルを読んで形を計算する
func _ready_frames(recs: Array) -> bool:
	for r: Dictionary in recs:
		if SisterShips.has_frame(r):
			continue
		_status.text = "「%s」の形を調べています…" % r.get("name", "")
		var f := await panel.frame_of(r)
		if f.is_empty():
			_status.text = "「%s」のモデルを読めませんでした。一度その船を開いて保存してから、もう一度試してください。" % r.get("name", "")
			return false
		r["frame"] = f
	return true


func _target() -> Dictionary:
	if panel._settling or panel._task >= 0:
		_status.text = "船の形を計算中です。終わってから押してください。"
		return {}
	return VehicleLibrary.load_record(_ids[_pick.selected]) if _pick.selected >= 0 else {}


func _do_pull() -> void:
	var src := _target()
	if src.is_empty():
		return
	var id: String = panel._record["id"]
	var parts := _parts()
	var mates := SisterShips.others(src)
	if not await _ready_frames([src] + mates) or panel._record["id"] != id:
		return
	var me := panel._record.duplicate(true)
	me["frame"] = panel.current_frame()
	SisterShips.share(src, mates + [me], parts)
	VehicleLibrary.save_record(src)
	_status.text = "「%s」の設定を写し、共有を始めました。" % src.get("name", "")
	panel.sync.sync()
	await panel.open_record(me)  # 写した設定で開き直す
	refresh()


func _do_push() -> void:
	var dst := _target()
	if dst.is_empty():
		return
	await _share_mine([dst], "「%s」に設定を写し、共有を始めました。" % dst.get("name", ""))


func _share_mine(more: Array, done: String) -> void:
	var id: String = panel._record["id"]
	var parts := _parts()
	var targets := SisterShips.others(panel._record) + more
	if not await _ready_frames(targets) or panel._record["id"] != id or panel._settling:
		return
	await panel._store_record()  # 画面の今の設定を記録に入れてから写す
	SisterShips.share(panel._record, targets, parts)
	await panel._store_record()
	_status.text = done
	refresh()


## 共有する項目を変えた: 増えた項目は、この船の設定をほかの船に写す
func _parts_edited() -> void:
	if _loading or _busy or SisterShips.others(panel._record).is_empty():
		return
	_busy = true
	await _share_mine([], "共有する設定を変えました。ほかの船は、この船の設定に合わせました。")
	_busy = false


func _do_leave() -> void:
	panel._record.erase("sister")
	await panel._store_record()
	_status.text = "この船を共有から外しました。設定は今のまま残ります。"
	refresh()
