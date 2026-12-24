class_name DynamicResolution
extends Node
## 3D を描く解像度を、FPS に余裕があれば上げ、足りなければ下げる。
## 画質の段階ごとの下限 (GraphicsQuality.apply_resolution で決まる値) から上限 (段階ごとの値、
## スマホ・タブレットは電池の設定でも変わる) までの間で動かす。
## 画素が増えて重くなるのは GPU なので、CPU が足りなくて FPS が出ないときは下限のまま
## (下げても速くならないので、上げる条件 = FPS が画面の更新に追いついていることを満たさない)。

var viewport: Viewport
var floor_scale := 0.5
var ceil_scale := 1.0
var _t := 0.0
var _frames := 0
var _hold := 0.0        # 下げたあと、しばらく上げない
var _bad_scale := 9.0   # 最近 FPS が落ちた解像度 (これより上げない)
var _bad_age := 0.0


func set_range(lo: float, hi: float) -> void:
	floor_scale = lo
	ceil_scale = maxf(hi, lo)
	if viewport:
		viewport.scaling_3d_scale = clampf(viewport.scaling_3d_scale, floor_scale, ceil_scale)


func _process(delta: float) -> void:
	# 海図などで 3D を描いていない間の FPS は、3D の重さと関係ないので見ない
	if viewport == null or viewport.disable_3d:
		_t = 0.0
		_frames = 0
		return
	_t += delta
	_frames += 1
	_hold -= delta
	_bad_age += delta
	if _bad_age > 60.0:
		_bad_scale = 9.0
	if _t < 2.0:
		return
	var fps := _frames / _t
	_t = 0.0
	_frames = 0
	var target := minf(DisplayServer.screen_get_refresh_rate(), 60.0)
	if target <= 0.0:
		target = 60.0
	if Engine.max_fps > 0:
		target = minf(target, Engine.max_fps)
	var s := viewport.scaling_3d_scale
	if fps < target * 0.8 and s > floor_scale + 0.01:
		_bad_scale = s
		_bad_age = 0.0
		viewport.scaling_3d_scale = maxf(floor_scale, s * 0.85)
		_hold = 6.0
	elif fps >= target * 0.95 and _hold <= 0.0 and s < ceil_scale - 0.01:
		var up := minf(ceil_scale, s * 1.1)
		if up < _bad_scale * 0.97:
			viewport.scaling_3d_scale = up
