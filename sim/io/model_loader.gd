class_name ModelLoader
extends RefCounted
## 実行中に3Dモデルを読み込む。
## - .glb / .gltf : Godot 標準の GLTFDocument
## - .fbx         : Godot 4.3 以降の FBXDocument (ufbx)
## - それ以外 (.obj .stl .dae .3ds .ply .usd .blend ...) は tools/convert_with_blender.py で
##   Blender を使って .glb に変換してから読み込む (Blender で扱える形式は全部対応できる)。


static func load_model(path: String) -> Node3D:
	var ext := path.get_extension().to_lower()
	var doc: GLTFDocument
	match ext:
		"glb", "gltf":
			doc = GLTFDocument.new()
		"fbx":
			doc = FBXDocument.new()
		_:
			push_error("未対応の形式です: %s (Blender で .glb に変換してください)" % ext)
			return null
	var state := GLTFState.new() if ext != "fbx" else FBXState.new()
	var err := doc.append_from_file(path, state)
	if err != OK:
		push_error("読み込み失敗: %s (%s)" % [path, error_string(err)])
		return null
	var scene := doc.generate_scene(state)
	return scene as Node3D


## モデルを船の大きさ (全長) に合わせ、船首が -Z を向くように置く
static func fit_to_length(model: Node3D, length: float) -> void:
	var aabb := _aabb(model, Transform3D.IDENTITY)
	var longest := maxf(aabb.size.x, aabb.size.z)
	if longest <= 0.0:
		return
	var s := length / longest
	model.scale = Vector3.ONE * s
	var center := aabb.get_center()
	model.position = -center * s


static func _aabb(node: Node, xf: Transform3D) -> AABB:
	var result := AABB()
	var first := true
	var t := xf
	if node is Node3D:
		t = xf * (node as Node3D).transform
	if node is VisualInstance3D:
		var box := t * (node as VisualInstance3D).get_aabb()
		result = box
		first = false
	for child in node.get_children():
		var cb := _aabb(child, t)
		if cb.size != Vector3.ZERO:
			result = cb if first else result.merge(cb)
			first = false
	return result
