# 同期先の設定

- `setup.sql`: 乗り物の設定 (テーブル) と Supabase Storage。SQL Editor に貼って 1 回 Run する。
- `functions/model-store/index.ts`: モデルのファイルを Backblaze B2 (10 GB まで無料) に置くための受付。

## B2 を使う

1. Backblaze で、B2 が使えるアカウントを作る。
2. Application Keys > Add a New Application Key。バケットは All、Read and Write。バケットは受付が自分で作る。
3. Supabase の Edge Functions > Secrets に `B2_KEY_ID` (keyID) と `B2_APP_KEY` (applicationKey) を入れる。鍵はほかのどこにも書かない。
4. Edge Functions > Deploy a new function > Via Editor。名前は `model-store`、中身は `index.ts` を丸ごと貼る。
   「Verify JWT (with legacy secret)」があればオフにする (ログインの確認は関数の中でしている)。

使えるのは `index.ts` の `OWNERS` にあるユーザーだけ。ほかのアカウントと、受付が無いときは Supabase Storage を使う。

## 引っ越し

`python3 tools/migrate_models.py` (環境変数 `SUSURU_EMAIL` / `SUSURU_PASSWORD`)。
Storage にあって B2 に無いものを写し、B2 から読み戻して中身が同じか確かめる。元のファイルは消さない。
