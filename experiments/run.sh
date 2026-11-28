#!/usr/bin/env bash
# Answer every question in questions.json RUNS times and judge the answers.
#
# For each question: Retrieve once (retrieval is deterministic), then pass exactly those chunks
# to the answer model with Converse at temperature 0. Calling the two steps ourselves, instead of
# RetrieveAndGenerate, records the material the model actually received.
#
# Writes results/<date>-<data source name>[-LABEL]-prompt-<name>/:
#   answers.jsonl  one line per question and run: question, retrieved chunks, answer
#   judged.jsonl   the same lines with the judge's verdict (judge.sh)
#   report.md      pass counts per question (report.sh)
set -euo pipefail

region=ap-northeast-1
stack=DocQaRag
model=${MODEL:-jp.anthropic.claude-haiku-4-5-20251001-v1:0} # the answer model
results_per_query=${K:-5} # how many retrieved chunks are passed to the answer model
temperature=0
runs=${RUNS:-3}
dir=$(cd "$(dirname "$0")" && pwd)

output() {
  aws cloudformation describe-stacks --stack-name "$stack" --region "$region" \
    --query "Stacks[0].Outputs[?OutputKey=='$1'].OutputValue" --output text
}

kb=$(output KnowledgeBaseId)
ds=$(output DataSourceId)
if [ -z "$kb" ] || [ -z "$ds" ]; then
  echo "stack outputs KnowledgeBaseId / DataSourceId not found; is the stack deployed?" >&2
  exit 1
fi
ds_json=$(aws bedrock-agent get-data-source --knowledge-base-id "$kb" --data-source-id "$ds" --region "$region")
kb_json=$(aws bedrock-agent get-knowledge-base --knowledge-base-id "$kb" --region "$region")
ds_name=$(jq -r '.dataSource.name' <<<"$ds_json")

# Prompt template file (first argument). Defaults to prompts/base.txt. $search_results$ is
# replaced with the retrieved chunks; $output_format_instructions$ (a RetrieveAndGenerate
# placeholder for citations) is removed; $role$ is replaced with the question's "role" (the
# employee type the answer is for).
prompt_file=${1:-$dir/prompts/base.txt}
prompt_name=$(basename "$prompt_file" .txt)

# ORACLE=1 measures generation alone: instead of Retrieve, each question gets exactly the chunks
# of its source articles (questions.json "source"), in that order, built with the current
# split-articles.sh. Questions without a source are skipped. Results go to a "-oracle" directory.
oracle=${ORACLE:-}
if [ -n "$oracle" ]; then
  articles=$(mktemp -d)
  trap 'rm -rf "$articles"' EXIT
  "$dir/../infra/scripts/split-articles.sh" "$dir/../infra/sample-docs" "$articles" 2>/dev/null
fi

# MATERIAL_FILE=<file> passes, instead of Retrieve, the chunks written by
# `make retrieval MATERIAL=k` (<report>-material.jsonl), so retrieval variants such as GLOSSARY
# and LINKS can be answered. Every question must be in the file. K is then only recorded.
material_file=${MATERIAL_FILE:-}
if [ -n "$material_file" ]; then
  results_per_query=$(jq -s 'map(.retrieved | length) | max' "$material_file")
fi

# ROLE_FILTER=n drops, from the chunks of MATERIAL_FILE, the articles that do not concern the
# question's "role" (the "related" column of infra/scripts/applicability.tsv: the article's own
# row, or else the document's "*" row), then keeps the first n of what is left and renumbers them.
# Give it a material file deeper than n, so lower chunks can move up.
role_filter=${ROLE_FILTER:-}
if [ -n "$role_filter" ]; then
  [ -n "$material_file" ] || { echo "ROLE_FILTER needs MATERIAL_FILE" >&2; exit 1; }
  results_per_query=$role_filter
fi

# LABEL (optional) names a variant that the data source name does not show, such as a change
# in how documents are split. It is added to the directory name so results are not overwritten.
out="$dir/results/$(date +%Y-%m-%d)-$ds_name${LABEL:+-$LABEL}${oracle:+-oracle}-prompt-$prompt_name"
mkdir -p "$out"
answers="$out/answers.jsonl"
: >"$answers"

jq -n --arg ds "$ds_name" --arg model "$model" --arg prompt "prompts/$prompt_name.txt" \
  --argjson k "$results_per_query" --argjson t "$temperature" --argjson runs "$runs" \
  --argjson chunking "$(jq -c '.dataSource.vectorIngestionConfiguration.chunkingConfiguration' <<<"$ds_json")" \
  --arg embedding "$(jq -r '.knowledgeBase.knowledgeBaseConfiguration.vectorKnowledgeBaseConfiguration.embeddingModelArn | split("/")[-1]' <<<"$kb_json")" \
  '{date: (now | strftime("%Y-%m-%d")), data_source: $ds, chunking: $chunking, embedding: $embedding,
    answer_model: $model, results_per_query: $k, temperature: $t, runs: $runs, prompt: $prompt, label: env.LABEL,
    oracle: (env.ORACLE // "" | length > 0), material_file: (env.MATERIAL_FILE // null),
    applies: (env.APPLIES // "" | length > 0), role_filter: (env.ROLE_FILTER // null)}' \
  >"$out/settings.json"

# ONLY="id id ..." answers only those questions (a quick look at a few answers, not a measurement).
# NO_JUDGE=1 stops after the answers, without judge.sh and report.sh.
jq -c --arg only "${ONLY:-}" '($only | split(" ") | map(select(length > 0))) as $ids
  | .[] | select(($ids | length) == 0 or (.id | IN($ids[])))' "$dir/questions.json" | while read -r q; do
  id=$(jq -r '.id' <<<"$q")
  text=$(jq -r '.question' <<<"$q")

  if [ -n "$material_file" ]; then
    retrieved=$(jq -c --arg id "$id" 'select(.id == $id) | .retrieved' "$material_file")
    [ -n "$retrieved" ] || { echo "no material for $id in $material_file" >&2; exit 1; }
  elif [ -n "$oracle" ]; then
    [ "$(jq -r '.source' <<<"$q")" = null ] && continue
    # "a.md 第2条 / 第9条 / b.md 第5条" -> a_第2条.md a_第9条.md b_第5条.md
    files=$(jq -r '.source | split(" / ") | reduce .[] as $p ({file: null, out: []};
      ($p | capture("^(?:(?<f>\\S+)\\.md )?(?<a>第[0-9]+条)$")) as $c
      | ($c.f // .file) as $f | .file = $f | .out += ["\($f)_\($c.a).md"]) | .out[]' <<<"$q")
    retrieved=$(for f in $files; do jq -n --arg f "$f" --rawfile t "$articles/$f" '{file: $f, text: $t}'; done |
      jq -sc 'to_entries | map({rank: (.key + 1), score: null, file: .value.file, text: .value.text})')
  else
    retrieved=$(aws bedrock-agent-runtime retrieve --knowledge-base-id "$kb" --region "$region" \
      --retrieval-query "$(jq -nc --arg t "$text" '{text: $t}')" \
      --retrieval-configuration "{\"vectorSearchConfiguration\":{\"numberOfResults\":$results_per_query}}" |
      jq -c '[.retrievalResults | to_entries[] | {rank: (.key + 1), score: .value.score,
        file: (.value.location.s3Location.uri | split("/")[-1]), text: .value.content.text}]')
  fi

  if [ -n "$role_filter" ]; then
    retrieved=$(jq -c --rawfile tsv "$dir/../infra/scripts/applicability.tsv" --argjson n "$role_filter" \
      --arg role "$(jq -r '.role // ""' <<<"$q")" '
      ($tsv | split("\n")[1:] | map(select(length > 0) | split("\t") | {key: "\(.[0])_\(.[1])", value: (.[3] | split(","))}) | from_entries) as $rel
      | [.[] | select((.file | rtrimstr(".md") | split("_")) as $f
          | ($rel["\($f[0])_\($f[1])"] // $rel["\($f[0])_*"] // []) | index($role))][:$n]
      | to_entries | map(.value + {rank: (.key + 1)})' <<<"$retrieved")
  fi

  # APPLIES=1 adds to each chunk, just above its article heading, one line saying which employee
  # types the article applies to and why (the "target" column of infra/scripts/applicability.tsv:
  # the article's own row, or else the document's "*" row). Vectors and retrieval are untouched.
  if [ -n "${APPLIES:-}" ]; then
    retrieved=$(jq -c --rawfile tsv "$dir/../infra/scripts/applicability.tsv" '
      ($tsv | split("\n")[1:] | map(select(length > 0) | split("\t") | {key: "\(.[0])_\(.[1])", value: .[2]}) | from_entries) as $t
      | def applies: (.file | rtrimstr(".md") | split("_")) as $f
        | ($t["\($f[0])_\($f[1])"] // $t["\($f[0])_*"]) as $target
        | if $target then .text |= (split("\n") as $l | ($l | map(startswith("### ")) | index(true)) as $i
            | if $i then $l[:$i] + ["この条が当てはまる身分：\($target)"] + $l[$i:] | join("\n") else . end)
          else . end;
      map(applies | if .linked then .linked |= map(applies) else . end)' <<<"$retrieved")
  fi

  # A chunk with "linked" articles (retrieval.sh LINKS_MERGE) is given as one search result: its
  # own text, then each article it refers to under a line saying so.
  system=$(jq -rn --rawfile p "$prompt_file" --argjson r "$retrieved" --arg role "$(jq -r '.role // ""' <<<"$q")" '
    ($r | map("<検索結果 \(.rank)>\n\(.text)\((.linked // []) | map("\n\n【上の条が指している条】\n" + .text) | join(""))\n</検索結果 \(.rank)>") | join("\n\n")) as $s
    | $p | gsub("\\$search_results\\$"; $s) | gsub("\\$output_format_instructions\\$"; "")
    | gsub("\\$role\\$"; $role)')

  for run in $(seq 1 "$runs"); do
    echo "answering $id (run $run)" >&2
    answer=$(aws bedrock-runtime converse --region "$region" --model-id "$model" \
      --system "$(jq -nc --arg s "$system" '[{text: $s}]')" \
      --messages "$(jq -nc --arg t "$text" '[{role: "user", content: [{text: $t}]}]')" \
      --inference-config "{\"temperature\":$temperature,\"maxTokens\":1024}" \
      --query 'output.message.content[0].text' --output text)
    jq -c --argjson run "$run" --argjson r "$retrieved" --arg a "$answer" \
      '. + {run: $run, retrieved: $r, answer: $a}' <<<"$q" >>"$answers"
  done
done

if [ -n "${NO_JUDGE:-}" ]; then
  echo "wrote $answers (not judged)" >&2
  exit 0
fi
"$dir/judge.sh" "$answers" >"$out/judged.jsonl"
"$dir/report.sh" "$out" >"$out/report.md"
echo "wrote $out" >&2
