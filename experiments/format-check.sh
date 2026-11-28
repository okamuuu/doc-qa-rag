#!/usr/bin/env bash
# Format check, re-answer and abstention, all with the local Claude Code (`claude -p`); no AWS.
#
# For each answer line (as written by answer.sh: question, role, retrieved, answer):
#   1. the check model looks at the question and the answer only, and lists where the answer does
#      not follow the form (prompts/format-check.txt). It does not see the chunks and does not
#      check whether the answer is correct.
#   2. no issues: the answer is kept.
#   3. issues: the answer model rewrites the answer once (prompts/re-answer.txt), and the check
#      model checks the rewritten answer.
#   4. still issues: the answer is replaced by the abstention message.
# Prints the line with these fields added or changed:
#   first_answer   the answer before the format check
#   format_check   {model, issues} of the first answer ({error, raw} when the reply was not JSON)
#   re_answered    true when the answer model was asked to rewrite
#   second_answer  the rewritten answer (only when re_answered)
#   format_check_2 {model, issues} of the rewritten answer (only when re_answered)
#   abstained      true when the rewritten answer still had issues
#   answer         the answer to return: first answer, rewritten answer or the abstention message
#
# usage: experiments/format-check.sh <answers.jsonl> [question id...]   (no ids: every line)
# PROMPT_FILE is the answer prompt the answers were written with (required). MODEL is the answer
# model, CHECK_MODEL the check model (Claude Code model names).
set -euo pipefail

dir=$(cd "$(dirname "$0")" && pwd)
model=${MODEL:-claude-sonnet-4-6}
check_model=${CHECK_MODEL:-claude-haiku-4-5-20251001}
prompt_file=${PROMPT_FILE:?PROMPT_FILE must be the prompt the answers were written with}
check_prompt=${CHECK_PROMPT:-$dir/prompts/format-check.txt}
re_answer_prompt=${RE_ANSWER_PROMPT:-$dir/prompts/re-answer.txt}
abstention='申し訳ありません。この質問の答えを、規程から見つけられませんでした。'
answers=${1:?usage: format-check.sh <answers.jsonl> [question id...]}
shift
[ $# -gt 0 ] || set -- $(jq -r '.id' "$answers")

# One call of Claude Code from an empty temporary directory, no tools: model ($1), system prompt
# ($2), user message ($3). Prints the reply text.
ask() {
  local work reply
  work=$(mktemp -d)
  reply=$(cd "$work" && claude -p --safe-mode --model "$1" --tools "" --strict-mcp-config \
    --no-session-persistence --system-prompt "$2" --output-format json "$3" | jq -r '.result')
  rmdir "$work"
  printf '%s' "$reply"
}

# Format check of an answer ($2) to a question ($1). Prints {model, issues}, or {error, raw} when
# the reply cannot be read.
check() {
  local raw body
  raw=$(ask "$check_model" "$(cat "$check_prompt")" "$(printf '質問：%s\n\n答え：\n%s' "$1" "$2")")
  # Take the text from the first "{" to the last "}" (the model sometimes adds a code fence).
  body=${raw#*\{}
  body="{${body%\}*}}"
  jq -c --arg m "$check_model" 'if (.issues | type) == "array" then {model: $m, issues}
    else error("not a check object") end' <<<"$body" 2>/dev/null ||
    jq -nc --arg raw "$raw" '{error: "check model did not return JSON", raw: $raw}'
}

for id in "$@"; do
  line=$(jq -cn --arg id "$id" 'first(inputs | select(.id == $id))' "$answers")
  [ -n "$line" ] || { echo "no answer for $id" >&2; exit 1; }
  question=$(jq -r '.question' <<<"$line")
  first=$(jq -r '.answer' <<<"$line")

  echo "checking $id" >&2
  check1=$(check "$question" "$first")
  # Keep the first answer when there are no issues, or when the check reply cannot be read.
  if [ "$(jq '(.issues // []) | length' <<<"$check1")" -eq 0 ]; then
    jq -c --arg f "$first" --argjson c "$check1" \
      '. + {first_answer: $f, format_check: $c, re_answered: false, abstained: false}' <<<"$line"
    continue
  fi

  echo "re-answering $id" >&2
  issues=$(jq -r '[.issues[] | "- \(.kind)：\(.fix)" + (if (.where // "") != "" then "\n  直す文：\(.where)" else "" end)
      + (if (.evidence // "") != "" then "\n  もとになる引用：\(.evidence)" else "" end)] | join("\n")' <<<"$check1")
  system=$(jq -rn --rawfile p "$prompt_file" --argjson l "$line" '
    ($l.retrieved | map("<検索結果 \(.rank)>\n\(.text)\n</検索結果 \(.rank)>") | join("\n\n")) as $s
    | $p | gsub("\\$search_results\\$"; $s) | gsub("\\$role\\$"; $l.role // "正社員")
    | gsub("\\$output_format_instructions\\$"; "")')
  message=$(jq -rn --rawfile p "$re_answer_prompt" --arg q "$question" --arg a "$first" --arg i "$issues" \
    '$p | gsub("\\$question\\$"; $q) | gsub("\\$answer\\$"; $a) | gsub("\\$issues\\$"; $i)')
  second=$(ask "$model" "$system" "$message")

  echo "checking $id again" >&2
  check2=$(check "$question" "$second")
  if [ "$(jq '(.issues // []) | length' <<<"$check2")" -eq 0 ]; then
    final=$second
    abstained=false
  else
    final=$abstention
    abstained=true
  fi
  jq -c --arg f "$first" --arg s "$second" --arg a "$final" --argjson c1 "$check1" --argjson c2 "$check2" \
      --argjson ab "$abstained" \
    '. + {first_answer: $f, format_check: $c1, re_answered: true, second_answer: $s, format_check_2: $c2,
          abstained: $ab, answer: $a}' <<<"$line"
done
