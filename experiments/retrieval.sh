#!/usr/bin/env bash
# Retrieval-only evaluation: for every question with a source in questions.json, call Retrieve
# (no generation) and record where the gold article ranks, and the score margin between the
# best gold chunk and the best non-gold chunk. Writes results/<date>-<data source name>-retrieval.md.
#
# A chunk counts as gold when it comes from the source file and contains the article heading
# "第N条（". With fixed-size chunking, a chunk holding only the middle of an article is missed.
set -euo pipefail

region=ap-northeast-1
stack=DocQaRag
depth=20 # how many results to fetch per question, to find the gold rank beyond the top 5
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
ds_name=$(jq -r '.dataSource.name' <<<"$ds_json")

retrieve() { # query, number of results
  aws bedrock-agent-runtime retrieve --knowledge-base-id "$kb" --region "$region" \
    --retrieval-query "$(jq -nc --arg t "$1" '{text: $t}')" \
    --retrieval-configuration "{\"vectorSearchConfiguration\":{\"numberOfResults\":$2}}"
}

# Retrieve returns at most 100 results, so this counts all chunks while there are fewer than 100.
chunk_count=$(retrieve "規程" 100 | jq '.retrievalResults | length')

rows=$(mktemp)
trap 'rm -f "$rows"' EXIT

jq -c '.[] | select(.source != null)' "$dir/questions.json" | while read -r q; do
  echo "retrieving $(jq -r '.id' <<<"$q")" >&2
  retrieve "$(jq -r '.question' <<<"$q")" "$depth" | jq -c --argjson q "$q" '
    # "a.md 第2条 / 第9条 / b.md 第5条" -> [{file: "a.md", art: "第2条"}, ...]
    ($q.source | split(" / ") | reduce .[] as $p ({file: null, golds: []};
      ($p | capture("^(?:(?<f>\\S+\\.md) )?(?<a>第[0-9]+条)$")) as $c
      | ($c.f // .file) as $f | .file = $f | .golds += [{file: $f, art: $c.a}]) | .golds) as $golds
    | [.retrievalResults[] | {
        file: (.location.s3Location.uri | split("/")[-1]),
        score: .score,
        head: (.content.text | gsub("[\\n|]"; " ") | .[0:40]),
        # Article files are named <document>_第N条.md; compare by the document name.
        gold: ((.location.s3Location.uri | split("/")[-1] | sub("_第[0-9]+条\\.md$"; ".md")) as $f | .content.text as $t
          | any($golds[]; .art as $a | .file == $f and ($t | contains($a + "（")))) }] as $r
    | ([$r | to_entries[] | select(.value.gold) | .key + 1] | first) as $rank
    | ([$r[] | select(.gold) | .score] | max) as $gs
    | ([$r[] | select(.gold | not) | .score] | max) as $ns
    | {id: $q.id, category: $q.category, source: $q.source, rank: $rank,
       top_score: $r[0].score, margin: (if $gs == null then null else $gs - $ns end),
       top: $r[0:3]}' >>"$rows"
done

# LABEL (optional): see run.sh.
out="$dir/results/$(date +%Y-%m-%d)-$ds_name${LABEL:+-$LABEL}-retrieval.md"
mkdir -p "$dir/results"

jq -rs --arg ds "$ds_name" --arg date "$(date +%Y-%m-%d)" --argjson chunks "$chunk_count" --argjson depth "$depth" '
  def r3: . * 1000 | round / 1000;
  def pct(f): (map(select(f)) | length) as $n | "\($n) / \(length)（\($n * 100 / length | round)%）";
  def med: sort | if length == 0 then null else .[length / 2 | floor] end;
  (map(.margin | select(. != null))) as $m
  | (map(.top_score)) as $t
  | "# \($date) \($ds) 検索だけの評価",
    "",
    "正解は questions.json の `source` の条。そのファイルのチャンクで、条の見出し「第N条（」を含むものを正解とみなす。",
    "",
    "## 1. 上位 k 件に正解が入る割合",
    "",
    "| k | 割合 |", "|---|---|",
    "| 1 | \(pct(.rank != null and .rank <= 1)) |",
    "| 5 | \(pct(.rank != null and .rank <= 5)) |",
    "| 10 | \(pct(.rank != null and .rank <= 10)) |",
    "| \($depth) | \(pct(.rank != null)) |",
    "",
    "## 2. 5 件がチャンク全体に占める割合",
    "",
    "チャンクの数：\(if $chunks >= 100 then "100 以上" else $chunks end)（5 件は \(500 / $chunks | round)% 以下）",
    "",
    "## 3. スコアの広がり",
    "",
    "| 値 | 最小 | 中央 | 最大 |", "|---|---|---|---|",
    "| 1 位のスコア | \($t | min | r3) | \($t | med | r3) | \($t | max | r3) |",
    "| 差（正解の最高 − 不正解の最高） | \($m | min | r3) | \($m | med | r3) | \($m | max | r3) |",
    "",
    "差がプラスなら正解が 1 位。マイナスが大きいほど、不正解に大きく負けている。",
    "",
    "## 4. 失敗のしかた（正解が 5 位より下の質問）",
    "",
    "| 質問 | 種類 | 正解 | 正解の順位 | 1〜3 位の文書 |", "|---|---|---|---|---|",
    (.[] | select(.rank == null or .rank > 5)
      | "| \(.id) | \(.category) | \(.source) | \(.rank // "\($depth) 位より下") | \([.top[] | "\(.file)「\(.head)」"] | join("<br>")) |"),
    "",
    "## 全問",
    "",
    "| 質問 | 種類 | 正解の順位 | 差 | 1 位の文書 |", "|---|---|---|---|---|",
    (.[] | "| \(.id) | \(.category) | \(.rank // "-") | \(if .margin == null then "-" else (.margin | r3) end) | \(.top[0].file) |")
' "$rows" >"$out"

echo "wrote $out" >&2
