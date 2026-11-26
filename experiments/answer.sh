#!/usr/bin/env bash
# Answer the chosen questions from the material written by `make retrieval MATERIAL=k`
# (<report>-material.jsonl), with the same prompt and answer model as run.sh, once each.
# Prints one JSON line per question: the material line plus "answer".
#
# usage: experiments/answer.sh <material.jsonl> <question id>...
# PROMPT_FILE picks the prompt (default experiments/prompts/base.txt), MODEL the answer model.
set -euo pipefail

region=ap-northeast-1
dir=$(cd "$(dirname "$0")" && pwd)
model=${MODEL:-jp.anthropic.claude-haiku-4-5-20251001-v1:0}
prompt_file=${PROMPT_FILE:-$dir/prompts/base.txt}
material=${1:?usage: answer.sh <material.jsonl> <question id>...}
shift

for id in "$@"; do
  line=$(jq -c --arg id "$id" 'select(.id == $id)' "$material")
  [ -n "$line" ] || { echo "no material for $id" >&2; exit 1; }
  echo "answering $id" >&2
  system=$(jq -rn --rawfile p "$prompt_file" --argjson r "$(jq -c '.retrieved' <<<"$line")" '
    ($r | map("<検索結果 \(.rank)>\n\(.text)\n</検索結果 \(.rank)>") | join("\n\n")) as $s
    | $p | gsub("\\$search_results\\$"; $s) | gsub("\\$output_format_instructions\\$"; "")')
  answer=$(aws bedrock-runtime converse --region "$region" --model-id "$model" \
    --system "$(jq -nc --arg s "$system" '[{text: $s}]')" \
    --messages "$(jq -nc --arg t "$(jq -r '.question' <<<"$line")" '[{role: "user", content: [{text: $t}]}]')" \
    --inference-config '{"temperature":0,"maxTokens":1024}' \
    --query 'output.message.content[0].text' --output text)
  jq -c --arg a "$answer" --arg m "$model" '. + {answer: $a, answer_model: $m}' <<<"$line"
done
