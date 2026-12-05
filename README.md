# Susuru Sim

船・飛行機・宇宙船・車を、くわしい物理演算で動かすシミュレーター。
エンジンは [Godot 4.6](https://godotengine.org/)（無料・オープンソース）、物理は Jolt + 自作の乗り物物理。

いまできること（第1段階: 船）
- 波のある海（深海の分散関係 ω² = gk に従う成分波の重ね合わせ、海況 0〜4 は有義波高から決定）
- 船体の三角形ごとの静水圧による浮力（アルキメデスの原理が自然に成り立つ）
- 圧力抵抗・ITTC-1957 摩擦抵抗・造波減衰（近似）、波の水粒子速度との相対速度
- スクリュー推力、舵（揚力面＋失速＋スクリュー後流）
- 実行中の 3D モデル読み込み（.glb / .gltf / .fbx）。ほかの形式は Blender で .glb に変換

## スマホ・タブレットで動かす

main に入るたびに GitHub Actions が自動で作ります。

- **Web 版**（そのままブラウザで）: https://susuruchachi.github.io/susuru-sim/
- **Android**（Xperia など）: [susuru-sim.apk](https://github.com/susuruchachi/susuru-sim/releases/download/latest/susuru-sim.apk) をダウンロードして開く
  （「提供元不明のアプリ」を許可。個人で入れる用の固定キーで署名しているので、更新はそのまま上書きで入る）
- **iPad / iPhone**: [SusuruSim.ipa](https://github.com/susuruchachi/susuru-sim/releases/download/latest/SusuruSim.ipa)（署名なし）を iloader などで入れる

## 動かし方（PC）

1. [Godot 4.6](https://godotengine.org/download/) をダウンロード（.NET 版ではない普通の版）
2. Godot を開いて「インポート」→ このフォルダの `project.godot` を選ぶ
3. F5 で実行

操作（画面は shipsim と同じ: 左下にテレグラフ、右下に舵輪と舵角計、右上に計器）

| | 指・マウス | キーボード |
|---|---|---|
| 機関指令（テレグラフ） | ハンドルをドラッグ、または文字の所をタップ | **W/S** 一段ずつ、**X** 停止、**Q** スタンバイ、**E** 機関終了 |
| 舵輪 | 輪を指で回す（離してもそのまま）。中心をダブルタップで舵中央 | **A/D** 回す、**C** 舵中央 |
| 視点 | 何もない所をドラッグ、2本指でズーム | 右ドラッグ、ホイール |
| 海況 | 左上のボタン | **1〜5** |

指令すると少しして機関室が応答し（赤い針）、それから機関の回転が変わります。舵は舵取機の速さ（20°/秒）で舵輪に追いつきます。

### 自分の 3D モデルを船の見た目にする

```
godot --path . -- --model=C:/path/to/boat.glb
```

.obj .stl .dae .blend などは Blender で変換:

```
blender -b -P tools/convert_with_blender.py -- 入力.obj 出力.glb
```

（いまは見た目だけ差し替わり、浮力の計算は内蔵の船体形状を使います）

## テスト

```
godot --headless --path . --import
godot --headless --path . -s tests/run_tests.gd
```

静水での釣り合い（浮力＝重さ、設計喫水、傾かない）、前進、旋回の向き、荒れた海で壊れない・転覆しない、を確認します。
GitHub Actions でも PR ごとに自動で走ります。

## フォルダ

| 場所 | 中身 |
|---|---|
| `sim/ocean/` | 海面の式（CPU 用 `ocean.gd` とシェーダー `ocean.gdshader` は同じ式） |
| `sim/ship/` | 船体形状、流体力、推進・舵 |
| `sim/io/` | 3D モデル読み込み |
| `sim/camera/`, `sim/ui/` | カメラ、計器表示 |
| `tests/` | ヘッドレス物理テスト |
| `tools/` | Blender 変換スクリプト |
| `assets/fonts/` | 日本語フォント（Noto Sans JP の必要な文字だけ。OFL） |
| `ci/` | Android 用の署名キー（個人で入れる用。秘密ではない） |
| `.github/workflows/build.yml` | Web・Android・iOS の自動ビルドと公開 |

## 今後の予定

1. 船: 読み込んだモデルの形から浮力を計算、波の作り込み（FFT 海面）、航跡、水中の見た目
2. 飛行機・車
3. 丸い惑星 + 倍精度座標 + 浮動原点
4. 宇宙・軌道計算・時間加速
5. 本物の地球データ（無料の標高・OpenStreetMap）
6. ほかの惑星・星系
