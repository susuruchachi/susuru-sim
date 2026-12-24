// 遠くからでも PLATEAU の本物で出すランドマーク (Plateau._update_marks)。
// plateau_marks = 横 16 x 縦 1 の浮動小数の画像: (中心 x, z, 半径, 1 = 本物のタイルが出ている)
global uniform sampler2D plateau_marks : filter_nearest;
global uniform int plateau_marks_n;

// 点 p (世界の xz) にランドマークがあるか: 0 なし / 1 あり (本物はまだ) / 2 本物が出ている
int mark_at(vec2 p) {
	for (int i = 0; i < plateau_marks_n; i++) {
		vec4 m = texelFetch(plateau_marks, ivec2(i, 0), 0);
		if (distance(p, m.xy) < m.z) {
			return m.w > 0.5 ? 2 : 1;
		}
	}
	return 0;
}
