#!/usr/bin/env bash
# Mark the questions held out from tuning ("holdout": true in questions.json).
#
# From every category with 3 or more questions, pick the one whose sha256 of "<seed>:<id>" is
# smallest. The pick depends only on the seed and the IDs, not on any result, so it cannot be
# steered toward questions that pass or fail. Run once; rerunning gives the same pick.
set -euo pipefail

seed=holdout-2026-11-25
dir=$(cd "$(dirname "$0")" && pwd)
questions="$dir/questions.json"

hashes=$(jq -r '.[].id' "$questions" | while read -r id; do
  printf '%s\t%s\n' "$id" "$(printf '%s:%s' "$seed" "$id" | shasum -a 256 | cut -d' ' -f1)"
done | jq -Rn '[inputs | split("\t") | {(.[0]): .[1]}] | add')

tmp=$(mktemp)
jq --indent 2 --argjson h "$hashes" '
  (group_by(.category) | map(select(length >= 3) | min_by($h[.id]) | .id)) as $picked
  | map(if (.id | IN($picked[])) then . + {holdout: true} else del(.holdout) end)' "$questions" >"$tmp"
mv "$tmp" "$questions"

jq -r '.[] | select(.holdout) | "\(.category)\t\(.id)"' "$questions"
