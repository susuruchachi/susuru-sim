class_name ThinTips
extends RefCounted
## 機体から突き出た、薄い所・細い所の先 (マストの先、安定翼や翼の端) を、機体の形から探す。翼端の雲はここから出す。

const R := 6               # まわりを見る広さ [升]
const LOOSE := 32          # まわり 5×5×5 の升がこれより少ない所だけを調べる
const FEW := 80            # 半径 R の中の升がこれより少なければ、薄い・細い
const LEAN := 0.3          # 先らしさ: 自分とまわりの真ん中とのずれ ÷ R (平らな所や棒の途中では 0)


## 別スレッドで。返り値 [[先の場所, 細いままの長さ m, 目立つ度合い]…]。目立つ順に n 個まで
static func find(tris: PackedVector3Array, n: int) -> Array:
	var at := []
	var sum := EntryShell.cells(tris, at)
	if sum.is_empty():
		return []
	var ball: Array[Vector3i] = []
	for x in range(-R, R + 1):
		for y in range(-R, R + 1):
			for z in range(-R, R + 1):
				if x * x + y * y + z * z <= R * R:
					ball.append(Vector3i(x, y, z))
	var lean := {}
	var mid := Vector3.ZERO
	for c: Vector3i in sum:
		mid += Vector3(c) / sum.size()
		if EntryShell.around(sum, c) >= LOOSE:
			continue
		var m := _mean(sum, ball, c)
		if m.w < FEW and Vector3(m.x, m.y, m.z).length() > LEAN * R:
			# その先には何もないこと
			var to := Vector3(m.x, m.y, m.z)
			if not ball.any(func(o: Vector3i): return Vector3(o).dot(to) < -1.8 * to.length() and sum.has(c + o)):
				lean[c] = to
	var out := []
	for c: Vector3i in lean:
		# まわりでいちばん先らしい升だけを残す
		var to: Vector3 = lean[c]
		var l := to.length()
		var best := true
		for o in ball:
			if not lean.has(c + o):
				continue
			var l2: float = (lean[c + o] as Vector3).length()
			if l2 > l or l2 == l and (c + o) < c:
				best = false
				break
		if not best:
			continue
		# 根元へたどって、細いままの長さを測る
		var far := 1
		while far < 12:
			var m := _mean(sum, ball, c + Vector3i((to / l * R * far).round()))
			if m.w < 3.0 or m.w > FEW:
				break
			far += 1
		var w: Vector4 = sum[c]
		var side := Vector2(c.x - mid.x, c.y - mid.y).length()
		out.append([Vector3(w.x, w.y, w.z) / w.w / float(at[0]) + (at[1] as Vector3), far * R / float(at[0]), far * R + side * 0.5])
	out.sort_custom(func(a, b): return a[2] > b[2])
	return out.slice(0, n)


## c のまわりの升の、c から見た真ん中と数
static func _mean(sum: Dictionary, ball: Array[Vector3i], c: Vector3i) -> Vector4:
	var k := 0
	var m := Vector3i.ZERO
	for o in ball:
		if sum.has(c + o):
			k += 1
			m += o
	var v := Vector3(m) / maxf(k, 1.0)
	return Vector4(v.x, v.y, v.z, k)
