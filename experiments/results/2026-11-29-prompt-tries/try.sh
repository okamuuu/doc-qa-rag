#!/usr/bin/env bash
# Answer the given questions with each trial prompt in this directory (Bedrock Haiku 4.5,
# temperature 0, once each). Writes answers-<prompt>.jsonl next to the prompts. Not judged.
#
# usage: try.sh <material.jsonl> <question id>...
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
material=${1:?usage: try.sh <material.jsonl> <question id>...}
shift

for p in "$here"/prompt-*.txt; do
  name=$(basename "$p" .txt)
  echo "== $name" >&2
  ANSWER=bedrock PROMPT_FILE=$p "$here/../../answer.sh" "$material" "$@" >"$here/answers-$name.jsonl"
done
