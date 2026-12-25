#pragma once

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/string.hpp>

namespace godot {

/// 画像か動画 (.mp4) のファイルを写真 App に足す。終わると saved(ok) を返す (許可されなかったときは ok = false)。
class IOSPhotoSaver : public RefCounted {
	GDCLASS(IOSPhotoSaver, RefCounted);

protected:
	static void _bind_methods();

public:
	/// 読めない画像・動画や、使い道の説明が Info.plist に無い版では何もせず false
	bool save(const String &p_path);
	void notify_saved(bool p_ok);
};

} // namespace godot
