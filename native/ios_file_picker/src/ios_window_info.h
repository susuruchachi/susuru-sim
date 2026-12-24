#pragma once

#include <godot_cpp/classes/ref_counted.hpp>

namespace godot {

/// 窓の上の端で、システムの部品 (iPadOS 26 の窓を閉じる・小さくするボタンなど) に隠れる高さを調べる。
class IOSWindowInfo : public RefCounted {
	GDCLASS(IOSWindowInfo, RefCounted);

protected:
	static void _bind_methods();

public:
	/// 上から何ポイント空ければ押しやすいか (何もなければ 0)
	double top_inset() const;
};

} // namespace godot
