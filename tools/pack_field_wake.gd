extends SceneTree
## make_field_wake.py の出力を、ミップマップつきの画像にして assets/space/field_wake.res に入れる


func _initialize() -> void:
	var raw := FileAccess.get_file_as_bytes(OS.get_cmdline_user_args()[0])
	var im := Image.create_from_data(640, 256, false, Image.FORMAT_RGBH, raw)
	im.generate_mipmaps()
	print(ResourceSaver.save(ImageTexture.create_from_image(im), "res://assets/space/field_wake.res", ResourceSaver.FLAG_COMPRESS))
	quit()
