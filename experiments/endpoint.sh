#!/usr/bin/env bash
# Ask the deployed endpoint (POST /chat, the Lambda in backend/cmd/chat) every question of a
# measured answers.jsonl, and print the same lines with "answer" replaced by the endpoint's
# answer, so judge.sh can judge them. The endpoint does not return its material; the lines keep
# the material of the measured file (backend's TestMaterialMatchesMeasured checks they are equal).
# The question is sent first without a role, as a user would; when the Lambda asks for the role
# (needsRole: the question names none), it is sent again with the line's target role ("role").
# "asked_role" is whether the Lambda asked, "endpoint_role" the role it used, "same_answer"
# whether the answer is identical.
#
# usage: experiments/endpoint.sh <answers.jsonl>
set -euo pipefail

region=ap-northeast-1
stack=DocQaRag
measured=${1:?usage: endpoint.sh <answers.jsonl>}

url=$(aws cloudformation describe-stacks --stack-name "$stack" --region "$region" \
  --query "Stacks[0].Outputs[?OutputKey=='ChatUrl'].OutputValue" --output text)
[ -n "$url" ] || { echo "stack output ChatUrl not found; is the stack deployed?" >&2; exit 1; }

while read -r line; do
  echo "asking $(jq -r '.id' <<<"$line")" >&2
  # The API allows 1 request per second.
  sleep 1
  reply=$(curl -sS --fail-with-body -X POST "$url" -H 'Content-Type: application/json' \
    --data "$(jq -c '{message: .question}' <<<"$line")")
  asked=$(jq -r '.needsRole // false' <<<"$reply")
  if [ "$asked" = true ]; then
    sleep 1
    reply=$(curl -sS --fail-with-body -X POST "$url" -H 'Content-Type: application/json' \
      --data "$(jq -c '{message: .question, role: .role}' <<<"$line")")
  fi
  jq -c --argjson r "$reply" --argjson asked "$asked" '(.answer == $r.answer) as $same
    | . + {answer: $r.answer, asked_role: $asked, endpoint_role: $r.role, citations: $r.citations, same_answer: $same}
    | del(.answer_model)' <<<"$line"
done <"$measured"
