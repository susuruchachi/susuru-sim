#!/usr/bin/env bash
# gh-pages (Web 版と更新の案内) を書き換える。アプリ版と iPad 版は別々に公開されるので、
# それぞれ自分の分だけを入れ替え、もう一方の分は今あるものを残す。
#
#   ci/publish_pages.sh newer   app|ios <ビルド番号>  … 公開済みより古いビルドなら終了コード 1
#   ci/publish_pages.sh publish app|ios <フォルダ>    … フォルダの中身を公開する
#
#   app: サイト全体と version-app.json (Web / Android / Windows の最新)
#   ios: sidestore.json と version-ios.json (iPad / iPhone の最新)
#   version.json は、端末を見分けずにこれだけを見る前のアプリ用。両方そろった版 (小さい方) にして、
#   iPad 版がまだないのに iPad へ「新しい版があります」と出ないようにする。
set -euo pipefail
mode=$1 kind=$2 arg=$3
case "$kind" in app|ios) ;; *) echo "app か ios を指定" >&2; exit 2;; esac

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

fetch() {
  git fetch -q --depth 1 origin +gh-pages:refs/remotes/origin/gh-pages
  base=$(git rev-parse refs/remotes/origin/gh-pages)
}
# 公開中の version-<app|ios>.json。まだないとき (分ける前) は version.json と同じ
published() {
  git show "$base:version-$1.json" 2>/dev/null || git show "$base:version.json"
}

fetch
if [ "$mode" = newer ]; then
  cur=$(published "$kind" | jq .build)
  echo "公開中の $kind: $cur / このビルド: $arg"
  [ "$arg" -ge "$cur" ]
  exit
fi
[ "$mode" = publish ] || { echo "newer か publish を指定" >&2; exit 2; }

for try in 1 2 3 4 5; do
  site="$tmp/site$try"
  mkdir "$site"
  if [ "$kind" = app ]; then
    published ios > "$site/version-ios.json"
    git show "$base:sidestore.json" > "$site/sidestore.json"
  else
    git archive "$base" | tar -x -C "$site"
    published app > "$site/version-app.json"
  fi
  cp -R "$arg/." "$site/"
  jq -s 'min_by(.build)' "$site/version-app.json" "$site/version-ios.json" > "$site/version.json"

  # 履歴を残さない (Web 版が大きいので、毎回 1 コミットだけにする)
  export GIT_INDEX_FILE="$tmp/index$try"
  git --work-tree="$site" add -A -f .
  tree=$(git write-tree)
  unset GIT_INDEX_FILE
  commit=$(git -c user.name="github-actions[bot]" -c user.email="41898282+github-actions[bot]@users.noreply.github.com" \
    commit-tree "$tree" -m "Publish $kind build $(jq .build "$site/version-$kind.json")")
  # 読んだあとにもう一方が公開していたら、読み直してやり直す
  if git push -q --force-with-lease="refs/heads/gh-pages:$base" origin "$commit:refs/heads/gh-pages"; then
    cp "$site/version.json" "$arg/version.json"
    head "$site"/version*.json
    exit 0
  fi
  sleep $((try * 3))
  fetch
done
echo "gh-pages に公開できませんでした" >&2
exit 1
