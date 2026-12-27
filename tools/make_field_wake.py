"""密度境界面の引き波の高さの表を作る (assets/space/field_wake.res の元)。

細い船の理論 (Michell 1898) の自由波。船体の線の傾き b'(x) を源の並びと見て、
波の向き θ ごとに、その点より前にある源の分だけを足し合わせる:
    ζ(x, y) ∝ Σ_s b'(s) ∫ sin(k sec²θ ((x-s) cosθ + y sinθ)) secθ (1 - e^{-k T sec²θ}) dθ
長さは船体の長さ = 1、x は船首から後ろへ。速さはフルード数 0.34 / 0.27 / 0.21 の 3 枚 (RGB)。

使い方: python3 tools/make_field_wake.py /tmp/wake.bin && godot --headless --path . -s tools/pack_field_wake.gd -- /tmp/wake.bin
"""
import sys
import numpy as np

W, H, X0, X1, Y1 = 640, 256, -0.1, 6.0, 2.4   # gravity_wake.gdshader と同じ範囲
BEAM, DRAFT, NS, NT = 0.12, 0.045, 60, 420

x = np.linspace(X0, X1, W)
y = np.linspace(0.0, Y1, H)
s = (np.arange(NS) + 0.5) / NS
# 前は細く尖り、後ろは少し太く残る (トランサム) 船体の線。後ろの端で水が閉じる分は最後の源に入れる
half = lambda q: 0.5 * BEAM * np.where(q < 0.45, 1 - np.clip(1 - q / 0.45, 0, 1) ** 2.0, 1 - 0.55 * np.clip((q - 0.45) / 0.55, 0, 1) ** 2.4)
db = np.diff(half(np.arange(NS + 1) / NS))
db[-3:] -= half(np.array([1.0])) / 3
out = np.zeros((H, W, 3), np.float32)
for c, fr in enumerate((0.34, 0.27, 0.21)):
    k0 = 1.0 / fr ** 2
    t = np.linspace(-1.5, 1.5, 2 * NT + 1)
    sec = 1.0 / np.cos(t)
    k = k0 * sec ** 2
    w = sec * (1 - np.exp(-k * DRAFT)) * np.exp(-(k / 90.0) ** 2) * (t[1] - t[0])
    # A(θ, x) = Σ b' e^{-i k cosθ s} (x より前の源だけ、出始めはなめらかに)
    on = np.clip((x[:, None] - s[None]) / 0.05, 0, 1)
    on = on * on * (3 - 2 * on)
    a = (on * db) @ np.exp(-1j * np.outer(s, k * np.cos(t)))          # [x, θ]
    ax = a * np.exp(1j * np.outer(x, k * np.cos(t))) * w
    z = np.imag(np.exp(1j * np.outer(y, k * np.sin(t))) @ ax.T)       # [y, x]
    out[..., c] = z
ref = np.abs(out[:, (x > 0.05), 0]).max()
out /= ref
print("最大", [float(np.abs(out[..., c]).max()) for c in range(3)])
out.astype("<f2").tofile(sys.argv[1])
if len(sys.argv) > 2:
    from PIL import Image
    Image.fromarray((np.clip(np.concatenate([out[::-1, :, c] for c in range(3)]) * 0.9 + 0.5, 0, 1) * 255).astype("u1")).save(sys.argv[2])
