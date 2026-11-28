#!/usr/bin/env bash
# Answer the chosen questions from the material written by `make retrieval MATERIAL=k`
# (<report>-material.jsonl), with the same prompt and answer model as run.sh, once each.
# Prints one JSON line per question: the material line plus "answer".
#
# usage: experiments/answer.sh <material.jsonl> <question id>...
# PROMPT_FILE picks the prompt (default experiments/prompts/base.txt), MODEL the answer model.
# The answer comes from the local Claude Code (`claude -p`), so no AWS is called; MODEL is a Claude
# Code model name (default claude-sonnet-4-6). ANSWER=bedrock answers with Bedrock instead; MODEL
# is then a Bedrock model id (default Haiku 4.5).
set -euo pipefail

region=ap-northeast-1
dir=$(cd "$(dirname "$0")" && pwd)
if [ "${ANSWER:-claude}" = claude ]; then
  model=${MODEL:-claude-sonnet-4-6}
else
  model=${MODEL:-jp.anthropic.claude-haiku-4-5-20251001-v1:0}
fi
prompt_file=${PROMPT_FILE:-$dir/prompts/base.txt}
material=${1:?usage: answer.sh <material.jsonl> <question id>...}
shift

for id in "$@"; do
  # First match only: an answers.jsonl with several runs per question can be used as the material.
  line=$(jq -cn --arg id "$id" 'first(inputs | select(.id == $id))' "$material")
  [ -n "$line" ] || { echo "no material for $id" >&2; exit 1; }
  echo "answering $id" >&2
  # $role$ is the target role: from the material line, or from questions.json when the line has none.
  role=$(jq -r --arg id "$id" --argjson l "$line" '$l.role // (.[] | select(.id == $id) | .role) // "正社員"' "$dir/questions.json")
  system=$(jq -rn --rawfile p "$prompt_file" --arg role "$role" --argjson r "$(jq -c '.retrieved' <<<"$line")" '
    ($r | map("<検索結果 \(.rank)>\n\(.text)\n</検索結果 \(.rank)>") | join("\n\n")) as $s
    | $p | gsub("\\$search_results\\$"; $s) | gsub("\\$role\\$"; $role) | gsub("\\$output_format_instructions\\$"; "")')
  if [ "${ANSWER:-claude}" = claude ]; then
    # Claude Code (`claude -p`) from an empty temporary directory, no tools. Temperature cannot be set.
    work=$(mktemp -d)
    answer=$(cd "$work" && claude -p --safe-mode --model "$model" --tools "" --strict-mcp-config \
      --no-session-persistence --system-prompt "$system" --output-format json \
      "$(jq -r '.question' <<<"$line")" | jq -r '.result')
    rmdir "$work"
  else
    answer=$(aws bedrock-runtime converse --region "$region" --model-id "$model" \
      --system "$(jq -nc --arg s "$system" '[{text: $s}]')" \
      --messages "$(jq -nc --arg t "$(jq -r '.question' <<<"$line")" '[{role: "user", content: [{text: $t}]}]')" \
      --inference-config '{"temperature":0,"maxTokens":1024}' \
      --query 'output.message.content[0].text' --output text)
  fi
  jq -c --arg a "$answer" --arg m "$model" '. + {answer: $a, answer_model: $m}' <<<"$line"
done
