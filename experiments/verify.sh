#!/usr/bin/env bash
# Verify answers with a second model and, when it raises issues, let the answer model revise once.
# Reads answer lines (as written by answer.sh / run.sh: question, role, retrieved, answer) and
# prints, for each chosen question, the line with these fields added or changed:
#   first_answer  the answer before verification
#   verify        {model, issues, quotes_missing, seconds} (or {error, raw} when the reply was not JSON)
#   revised       true when the answer model was asked to revise
#   answer        the revised answer, or the first answer when there were no issues
#   revise_seconds
#
# usage: experiments/verify.sh <answers.jsonl> <question id>...
# PROMPT_FILE is the answer prompt the answers were written with (required), MODEL the answer
# model, VERIFY_MODEL the verifying model, VERIFY_PROMPT / REVISE_PROMPT the two instructions.
set -euo pipefail

region=ap-northeast-1
dir=$(cd "$(dirname "$0")" && pwd)
model=${MODEL:-jp.anthropic.claude-haiku-4-5-20251001-v1:0}
verify_model=${VERIFY_MODEL:-jp.anthropic.claude-sonnet-4-6}
prompt_file=${PROMPT_FILE:?PROMPT_FILE must be the prompt the answers were written with}
verify_prompt=${VERIFY_PROMPT:-$dir/prompts/verify.txt}
revise_prompt=${REVISE_PROMPT:-$dir/prompts/revise.txt}
answers=${1:?usage: verify.sh <answers.jsonl> <question id>...}
shift

# Fill $search_results$ and $role$ in a prompt file ($1) for one line ($2).
fill() {
  jq -rn --rawfile p "$1" --argjson l "$2" '
    ($l.retrieved | map("<検索結果 \(.rank)>\n\(.text)\n</検索結果 \(.rank)>") | join("\n\n")) as $s
    | $p | gsub("\\$search_results\\$"; $s) | gsub("\\$role\\$"; $l.role // "正社員")
    | gsub("\\$output_format_instructions\\$"; "")'
}

# Converse once: model ($1), system text ($2), messages JSON ($3). Prints the reply text.
converse() {
  aws bedrock-runtime converse --region "$region" --model-id "$1" \
    --system "$(jq -nc --arg s "$2" '[{text: $s}]')" --messages "$3" \
    --inference-config '{"temperature":0,"maxTokens":1024}' \
    --query 'output.message.content[0].text' --output text
}

# Quotes in an answer ($1, 12 characters or more inside 「」) that are not in the material of the
# line ($2). The "この条が当てはまる身分：" line is added by run.sh and is not rule text.
quotes_missing() {
  jq -cn --arg a "$1" --argjson l "$2" '
    ($l.retrieved | map(.text | split("\n") | map(select(startswith("この条が当てはまる身分：") | not)) | join("\n")) | join("\n")) as $m
    | [$a | scan("「([^」]{12,})」") | .[0] | select(. as $q | $m | contains($q) | not)]'
}

for id in "$@"; do
  line=$(jq -cn --arg id "$id" 'first(inputs | select(.id == $id))' "$answers")
  [ -n "$line" ] || { echo "no answer for $id" >&2; exit 1; }
  question=$(jq -r '.question' <<<"$line")
  first=$(jq -r '.answer' <<<"$line")

  echo "verifying $id" >&2
  start=$SECONDS
  raw=$(converse "$verify_model" "$(fill "$verify_prompt" "$line")" \
    "$(jq -nc --arg q "$question" --arg a "$first" '[{role: "user", content: [{text: "質問：\($q)\n\n答え：\n\($a)"}]}]')")
  verify_seconds=$((SECONDS - start))
  # Take the text from the first "{" to the last "}" (the model sometimes adds a code fence).
  body=${raw#*\{}
  body="{${body%\}*}}"
  missing=$(quotes_missing "$first" "$line")
  if ! verify=$(jq -c --arg m "$verify_model" --argjson s "$verify_seconds" --argjson q "$missing" \
      'if (.issues | type) == "array" then {model: $m, issues, quotes_missing: $q, seconds: $s}
       else error("not a verify object") end' <<<"$body" 2>/dev/null); then
    # Keep the first answer when the verifier's reply cannot be read.
    jq -c --arg raw "$raw" --arg f "$first" \
      '. + {first_answer: $f, verify: {error: "verifier did not return JSON", raw: $raw}, revised: false}' <<<"$line"
    continue
  fi

  # The issues given to the answer model: the verifier's, then quotes that are not in the material.
  issues=$(jq -r '
    [(.issues[] | "- \(.kind)：\(.fix)" + (if (.where // "") != "" then "\n  直す文：\(.where)" else "" end)
        + (if (.evidence // "") != "" then "\n  根拠：\(.evidence)" else "" end)),
     (.quotes_missing[] | "- 引用が検索結果の文と違う：「\(.)」。検索結果の文を、そのまま引用する")]
    | join("\n")' <<<"$verify")
  if [ -z "$issues" ]; then
    jq -c --arg f "$first" --argjson v "$verify" '. + {first_answer: $f, verify: $v, revised: false}' <<<"$line"
    continue
  fi

  echo "revising $id" >&2
  start=$SECONDS
  revised=$(converse "$model" "$(fill "$prompt_file" "$line")" \
    "$(jq -nc --arg q "$question" --arg a "$first" --rawfile p "$revise_prompt" --arg i "$issues" \
      '[{role: "user", content: [{text: $q}]}, {role: "assistant", content: [{text: $a}]},
        {role: "user", content: [{text: ($p | gsub("\\$issues\\$"; $i))}]}]')")
  revise_seconds=$((SECONDS - start))
  jq -c --arg f "$first" --arg a "$revised" --argjson v "$verify" --argjson s "$revise_seconds" \
      --argjson q "$(quotes_missing "$revised" "$line")" \
    '. + {first_answer: $f, verify: $v, revised: true, answer: $a, revise_seconds: $s, revised_quotes_missing: $q}' <<<"$line"
done
