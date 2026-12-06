#pragma once

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/packed_string_array.hpp>

namespace godot {

/// iOS のファイル App の選択画面 (UIDocumentPickerViewController) を出す。
/// 選んだファイルはアプリの一時フォルダにまとめてコピーし、そのパスを files_picked で返す
/// (OBJ と一緒に .mtl や画像を選べば同じフォルダに並ぶ)。
class IOSFilePicker : public RefCounted {
	GDCLASS(IOSFilePicker, RefCounted);

	void *delegate = nullptr;

protected:
	static void _bind_methods();

public:
	bool pick(bool p_allow_multiple);
	void notify_picked(const PackedStringArray &p_paths);
	void notify_canceled();

	~IOSFilePicker();
};

} // namespace godot
