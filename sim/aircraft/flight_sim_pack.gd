class_name FlightSimPack
extends RefCounted
## 前に作ったフライトシム (susuru-airplane-sim) が書き出したファイルを読む。
## - ZIP (「設定をダウンロード」「まとめてZIP」): どこかの階層にある config.json を 1 機ずつ拾い、同じフォルダのモデルと組にする
## - 設定だけの .json: 今選んでいる自分の機体に当てはめる (Flight.apply_config)
## 読んだ機体は「乗り物」の記録 (種類 = 飛行機) になり、部品の設定は plane.build にそのままの形で入る。

const DROP := ["parts_backup", "modelBuffer", "modelFile", "modelNameHint", "formatVersion", "exportedAppVersion", "kind", "modelFileType", "savedAt"]


static func configs_in(zr: ZIPReader) -> Array:
	var out := []
	for f in zr.get_files():
		if f.get_extension().to_lower() != "json" or f.contains("__MACOSX/") or f.get_file().begins_with("._"):
			continue
		var d = JSON.parse_string(zr.read_file(f).get_string_from_utf8())
		if PlaneConfig.is_config(d):
			out.append([f, d])
	return out


static func is_pack(path: String) -> bool:
	var zr := ZIPReader.new()
	if zr.open(path) != OK:
		return false
	var yes := not configs_in(zr).is_empty()
	zr.close()
	return yes


## 部品の設定として残すものだけ
static func clean(d: Dictionary) -> Dictionary:
	var c := {}
	for k: String in d:
		if not k in DROP:
			c[k] = d[k]
	return c


## 読んで「乗り物」に保存する。同じ名前で前に読み込んだものがあれば置き換える。
## 戻り値 {records: [記録], skipped: [読めなかった名前]}
static func import_zip(path: String) -> Dictionary:
	var out := {"records": [], "skipped": []}
	var zr := ZIPReader.new()
	if zr.open(path) != OK:
		return out
	var files := zr.get_files()
	var have := VehicleLibrary.list()
	for it: Array in configs_in(zr):
		var d: Dictionary = it[1]
		var dir: String = String(it[0]).get_base_dir()
		var pre := dir + "/" if dir != "" else ""
		var nm := String(d.get("name", "")) if String(d.get("name", "")) != "" else dir.get_file()
		var mf := pre + String(d.get("modelFile", ""))
		if not files.has(mf):
			mf = ""
			for f in files:
				if f.get_base_dir() == dir and f.get_extension().to_lower() in ["glb", "gltf"]:
					mf = f
		var bytes := zr.read_file(mf) if mf != "" else PackedByteArray()
		if bytes.is_empty():
			out.skipped.append(nm)
			continue
		var rec := VehicleLibrary.new_record("plane")
		for r: Dictionary in have:
			if r.get("kind") == "plane" and String(r.get("plane", {}).get("from", "")) == nm:
				rec = r
		rec["name"] = nm
		var file := mf.get_file()
		if bytes.slice(0, 4).get_string_from_ascii() == "glTF" and file.get_extension().to_lower() != "glb":
			file = file.get_basename() + ".glb"
		rec["model"] = VehicleLibrary.store_model(file, "", bytes)
		rec["plane"] = {"from": nm, "build": clean(d)}
		if VehicleLibrary.save_record(rec):
			out.records.append(rec)
		else:
			out.skipped.append(nm)
	zr.close()
	return out
