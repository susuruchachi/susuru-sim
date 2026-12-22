#!/usr/bin/env bash
# main の最新の build-apps で iPad 版が作れていない (公開できていない) とき、そこだけやり直す。
# GitHub の Mac が混んでいると、15 分待って借りられなかった時点で取り消されるため。
set -euo pipefail
api="repos/$GITHUB_REPOSITORY/actions"
run=$(gh api "$api/workflows/build.yml/runs?branch=main&per_page=10" \
  --jq '[.workflow_runs[] | select(.event != "pull_request")] | max_by(.run_number) | {id, run_number, status, run_attempt}')
echo "$run"
# まだ動いている・順番待ちのものには触らない。新しいビルドがあれば古いものはやり直さない
[ "$(jq -r .status <<<"$run")" = completed ] || exit 0
id=$(jq .id <<<"$run")
job=$(gh api "$api/runs/$id/jobs?per_page=100" \
  --jq '[.jobs[] | select((.name == "ios" or .name == "publish" or .name == "publish-ios") and (.conclusion == "cancelled" or .conclusion == "failure"))] | sort_by(.name) | first // empty | {id, name, conclusion}')
[ -n "$job" ] || { echo "iPad 版は公開済み"; exit 0; }
echo "$job"
# 取り消し = Mac の空き待ち。失敗 = 中身の問題かもしれないので 1 回だけやり直す
max=2
[ "$(jq -r .conclusion <<<"$job")" = failure ] || max=30
if [ "$(jq .run_attempt <<<"$run")" -ge "$max" ]; then
  echo "::warning::iPad 版のやり直しが上限に達しました"
  exit 0
fi
gh api -X POST "$api/jobs/$(jq .id <<<"$job")/rerun"
