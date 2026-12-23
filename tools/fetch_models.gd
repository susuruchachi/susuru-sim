extends SceneTree
## クラウドの作業環境 (Claude など) から、Supabase に同期した乗り物とモデルを取ってくる。
## 環境変数 SUSURU_EMAIL / SUSURU_PASSWORD (アプリで登録したもの) でログインする。
##   godot --headless --path . -s tools/fetch_models.gd -- [出力先 (既定 /tmp/susuru-models)] [--name=名前の一部]
## 出力: <出力先>/<名前>.<拡張子> (モデル、縮める前の形) と <名前>.json (設定)


func _initialize() -> void:
	_go.call_deferred()


func _go() -> void:
	var out := "/tmp/susuru-models"
	var only := ""
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--name="):
			only = a.trim_prefix("--name=").to_lower()
		else:
			out = a
	var mail := OS.get_environment("SUSURU_EMAIL")
	var pw := OS.get_environment("SUSURU_PASSWORD")
	if mail == "" or pw == "":
		print("環境変数 SUSURU_EMAIL と SUSURU_PASSWORD がありません")
		quit(1)
		return
	var sync := VehicleSync.new()
	root.add_child(sync)
	await process_frame
	var err: String = await sync.client.login(mail, pw)
	if err != "":
		print("ログインできません: ", err)
		quit(1)
		return
	var r: Dictionary = await sync.client.request("GET", "/rest/v1/vehicles?select=data&deleted=eq.false")
	if r["code"] != 200 or not (r["json"] is Array):
		print("一覧を取れません (%d)" % r["code"])
		quit(1)
		return
	DirAccess.make_dir_recursive_absolute(out)
	for row in r["json"]:
		var rec: Dictionary = row["data"]
		var nm := String(rec.get("name", rec["id"])).validate_filename()
		if only != "" and not nm.to_lower().contains(only):
			continue
		var f := FileAccess.open(out.path_join(nm + ".json"), FileAccess.WRITE)
		f.store_string(JSON.stringify(rec, "\t"))
		f.close()
		var m: Dictionary = rec.get("model", {})
		if String(m.get("sha256", "")) == "":
			continue
		var dst := out.path_join(nm + "." + String(m.get("ext", "bin")))
		var got: String = await sync.download_model(m)
		if got != "":
			DirAccess.copy_absolute(got, dst)
			print("%s  %.1f MB  (%s)" % [dst, FileAccess.get_size(dst) / 1048576.0, m.get("name", "")])
		else:
			print("%s: モデルがありません (送れていない形式か 50 MB 超え)" % nm)
	quit()
