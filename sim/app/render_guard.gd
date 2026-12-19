class_name RenderGuard
## Windows の描画方式: GPU が Vulkan に対応していれば Vulkan (Mobile 描画、速い)。
## 対応していなければ Godot が自動で D3D12 → OpenGL (Compatibility) に戻す (Intel HD 520 + 古いドライバなど)。
## Vulkan で起動したのに描けずに落ちた・固まった場合に備え、Vulkan 起動から 15 秒もたずに
## 正常終了以外で終わったら、次の起動で exe の隣に override.cfg を書いて OpenGL に固定し再起動する。
## Vulkan に戻すには exe の隣の override.cfg を消す。

const GUARD := "user://render_guard"
const OVERRIDE := "[rendering]\nrenderer/rendering_method=\"gl_compatibility\"\nrenderer/rendering_method.windows=\"gl_compatibility\"\nrendering_device/driver.windows=\"opengl3\"\n"


static func start(node: Node) -> void:
	if not OS.has_feature("windows") or OS.has_feature("editor"):
		return
	if GraphicsQuality.is_compat():
		_clear()
		return
	if FileAccess.file_exists(GUARD):
		_clear()
		var f := FileAccess.open(OS.get_executable_path().get_base_dir().path_join("override.cfg"), FileAccess.WRITE)
		if f:
			f.store_string(OVERRIDE)
			f.close()
			OS.set_restart_on_exit(true, OS.get_cmdline_args())
			node.get_tree().quit.call_deferred()
		return
	var g := FileAccess.open(GUARD, FileAccess.WRITE)
	if g:
		g.store_string("vulkan")
		g.close()
	node.tree_exiting.connect(_clear)
	await node.get_tree().create_timer(15.0).timeout
	_clear()


static func _clear() -> void:
	if FileAccess.file_exists(GUARD):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(GUARD))
