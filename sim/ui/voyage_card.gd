class_name VoyageCard
extends PanelContainer
## 航海中の出来事: どうするかを選ぶ札。時間切れになると安全な方になる。

var flight: Flight
var _vb: VBoxContainer
var _bar: ProgressBar
var _shown := ""


func _init(f: Flight) -> void:
	flight = f
	visible = false


func _ready() -> void:
	add_theme_stylebox_override("panel", VoyagePanel.box(VoyagePanel.COL))
	_vb = VBoxContainer.new()
	_vb.add_theme_constant_override("separation", 7)
	add_child(_vb)


func _process(_dt: float) -> void:
	var v := flight.voyage if is_instance_valid(flight.voyage) else null
	var c: Dictionary = v.trip.get("card", {}) if v else {}
	visible = not c.is_empty()
	if c.is_empty():
		_shown = ""
		return
	if _shown != c.id:
		_shown = c.id
		for k in _vb.get_children():
			_vb.remove_child(k)
			k.queue_free()
		VoyagePanel.label(_vb, c.title, VoyagePanel.COL, 17)
		var t := VoyagePanel.label(_vb, c.text, Color(0.85, 0.92, 1.0), 14)
		t.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		t.custom_minimum_size.x = 330
		_bar = ProgressBar.new()
		_bar.show_percentage = false
		_bar.max_value = SpaceVoyage.CHOICE_TIME
		_bar.custom_minimum_size.y = 6
		_vb.add_child(_bar)
		for i in c.options.size():
			VoyagePanel.button(_vb, "%s\n%s" % [c.options[i].label, c.options[i].note], func(): v.choose(i))
	_bar.value = v.trip.left
	reset_size()
	var s := get_parent_area_size()
	position = Vector2((s.x - size.x) * 0.5, maxf(s.y * 0.3 - size.y * 0.3, 60.0))
