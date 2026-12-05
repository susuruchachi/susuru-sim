class_name OrbitCamera
extends Camera3D
## 対象の周りを回るカメラ。マウス右ドラッグ(またはタッチのドラッグ)で回転、ホイール/ピンチで距離。

@export var target: Node3D
@export var distance := 32.0
var yaw := 0.6
var pitch := -0.35
var _pinch := {}


func _ready() -> void:
	far = 20000.0
	near = 0.1


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and (event.button_mask & MOUSE_BUTTON_MASK_RIGHT):
		_rotate_by(event.relative)
	elif event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			distance = maxf(distance * 0.9, 4.0)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			distance = minf(distance * 1.1, 2000.0)
	elif event is InputEventScreenDrag:
		_pinch[event.index] = event.position
		if _pinch.size() == 1:
			_rotate_by(event.relative)
		elif _pinch.size() == 2:
			var pts: Array = _pinch.values()
			var d: float = (pts[0] as Vector2).distance_to(pts[1])
			var prev: float = ((pts[0] as Vector2) - (event.relative if event.index == 0 else Vector2.ZERO)).distance_to((pts[1] as Vector2) - (event.relative if event.index == 1 else Vector2.ZERO))
			if prev > 1.0:
				distance = clampf(distance * prev / d, 4.0, 2000.0)
	elif event is InputEventScreenTouch and not event.pressed:
		_pinch.erase(event.index)


func _rotate_by(rel: Vector2) -> void:
	yaw -= rel.x * 0.005
	pitch = clampf(pitch - rel.y * 0.005, -1.45, 0.3)


func _process(_delta: float) -> void:
	if target == null:
		return
	var c := target.global_position
	var offset := Vector3(sin(yaw) * cos(pitch), -sin(pitch), cos(yaw) * cos(pitch)) * distance
	global_position = c + offset
	look_at(c, Vector3.UP)
