class_name BgJobs
extends Node
## 重い計算を別スレッドで行い、結果の受け取り (主スレッド) を少しずつ片付ける。
## 速い飛行機では地図のタイルが次々に届く。届いた順にその場で処理すると 1 コマに何枚も重なって画面が止まるので、
## 受け取りは全部の BgJobs を合わせて 1 コマに BUDGET_US までにし、残りは次のコマに回す。

## 1 コマで受け取りに使う時間 [μs] (最後の 1 つは少しはみ出すことがある)
const BUDGET_US := 3000

static var _frame := -1
static var _spent := 0

## 動いている計算: {id, out: [結果], done}
var _running: Array[Dictionary] = []
## 受け取りを待っているもの (順番どおり)
var _ready_q: Array[Callable] = []


## work() を別スレッドで計算し、終わったら主スレッドで done(結果) を呼ぶ。
## work はノードや、主スレッドが同時に書き換えるものに触らないこと
func run(work: Callable, done: Callable) -> void:
	var out := []
	var id := WorkerThreadPool.add_task(func(): out.append(work.call()), false, "bg job")
	_running.append({id = id, out = out, done = done})


## fire で始めて、まだ片付けていない計算
static var _fired := PackedInt64Array()


## work() を別スレッドで計算するだけ (結果は work が call_deferred で返す)。
## WorkerThreadPool.add_task は、終わったあと wait_for_task_completion を呼ぶまで work が抱えたデータ (タイルの中身・画像) を
## 放さない。呼び忘れると飛んだ分だけメモリが増え続けて OS に止められるので、add_task を直に使わずこれを使う
static func fire(work: Callable) -> void:
	_fired.append(WorkerThreadPool.add_task(work))
	var tree := Engine.get_main_loop() as SceneTree
	if tree and not tree.process_frame.is_connected(reap):
		tree.process_frame.connect(reap)
		tree.root.tree_exiting.connect(finish)


## アプリを閉じるとき: 計算の途中で GDScript が片付けられると落ちるので、残りが終わるのを待つ
static func finish() -> void:
	for id in _fired:
		WorkerThreadPool.wait_for_task_completion(id)
	_fired.clear()


## 終わった計算を片付ける。残りの数を返す
static func reap() -> int:
	for i in range(_fired.size() - 1, -1, -1):
		if WorkerThreadPool.is_task_completed(_fired[i]):
			WorkerThreadPool.wait_for_task_completion(_fired[i])
			_fired.remove_at(i)
	return _fired.size()


## 主スレッドで f() を呼ぶ順番に並べる
func later(f: Callable) -> void:
	_ready_q.append(f)


## まだ済んでいない数
func pending() -> int:
	return _running.size() + _ready_q.size()


func _process(_delta: float) -> void:
	var i := 0
	while i < _running.size():
		var j := _running[i]
		if WorkerThreadPool.is_task_completed(j.id):
			WorkerThreadPool.wait_for_task_completion(j.id)
			_running.remove_at(i)
			_ready_q.append((j.done as Callable).bind(j.out[0] if not j.out.is_empty() else null))
		else:
			i += 1
	if _ready_q.is_empty():
		return
	var fr := Engine.get_process_frames()
	if fr != _frame:
		_frame = fr
		_spent = 0
	var n := 0
	while n < _ready_q.size() and _spent < BUDGET_US:
		var t0 := Time.get_ticks_usec()
		var f := _ready_q[n]
		n += 1
		if f.is_valid():
			f.call()
		_spent += Time.get_ticks_usec() - t0
	_ready_q = _ready_q.slice(n)


func _exit_tree() -> void:
	for j in _running:
		WorkerThreadPool.wait_for_task_completion(j.id)
	_running.clear()
	_ready_q.clear()
