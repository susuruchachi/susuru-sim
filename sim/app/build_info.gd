class_name BuildInfo
extends RefCounted
## ビルド番号。GitHub Actions がアプリを作るときに書き換える。
## 0 = 手元で動かしている版 (更新の確認はしない)。

const BUILD := 0
const SHA := ""
