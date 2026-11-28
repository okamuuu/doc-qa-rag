#!/usr/bin/env bash
# Warn when the conversation has grown large. Every model call re-reads the whole conversation,
# so the cost of each further step grows with its size.
#
# Reads the hook payload on stdin and the session transcript it names. The conversation size is
# the input of the latest model call (input + cache read + cache write tokens). The total is the
# sum of that input over every model call so far (each message counted once).
#
# Stop: shows the warning to the user (systemMessage).
# UserPromptSubmit: tells Claude, so it proposes wrapping up into the README and starting fresh.
#
# CONTEXT_WARN_TOKENS sets the threshold (default 120000; a new session starts at about 60000).
set -euo pipefail

limit=${CONTEXT_WARN_TOKENS:-120000}
payload=$(cat)
event=$(jq -r '.hook_event_name // ""' <<<"$payload")
transcript=$(jq -r '.transcript_path // ""' <<<"$payload")
[ -n "$transcript" ] && [ -f "$transcript" ] || exit 0

sizes=$(jq -s -c '
  [.[] | select(.type == "assistant" and .message.usage != null)
    | {id: .message.id, n: (.message.usage | .input_tokens + .cache_creation_input_tokens + .cache_read_input_tokens)}]
  | (reduce .[] as $m ({}; .[$m.id] = $m.n)) as $by_id
  | {last: (.[-1].n // 0), total: ($by_id | add // 0), calls: ($by_id | length)}' "$transcript")
last=$(jq -r '.last' <<<"$sizes")
total=$(jq -r '.total' <<<"$sizes")
calls=$(jq -r '.calls' <<<"$sizes")
[ "$last" -ge "$limit" ] || exit 0

k() { echo "$(( $1 / 1000 ))k"; }
msg="会話の長さが $(k "$last") トークンになりました（警告の線は $(k "$limit")）。この会話で読んだ合計は約 $(k "$total") トークン（$calls 回）。区切りのよいところで README に引き継ぎを書いて /clear し、「続き」で再開するのがおすすめです。"

case "$event" in
  Stop)
    jq -nc --arg m "$msg" '{systemMessage: $m}'
    ;;
  UserPromptSubmit)
    jq -nc --arg m "$msg" '{hookSpecificOutput: {hookEventName: "UserPromptSubmit",
      additionalContext: ("Context size warning (from a project hook): " + $m + " In your reply, tell the user this and, at a good stopping point, offer to write the handoff into experiments/README.md and commit so they can /clear.")}}'
    ;;
esac
