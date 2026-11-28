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
# How many results to fetch per question, to find the gold rank beyond the top 5. DEPTH=100
# fetches every chunk (there are fewer than 100), so every gold article gets a rank.
depth=${DEPTH:-20}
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

# GLOSSARY=1 appends to the query the rule terms (experiments/glossary.tsv) whose everyday words
# appear in the question, e.g. "パートが残業したら時給は上がる？ 時間外勤務手当". The question
# itself is kept. The expanded queries are written to <report>-queries.tsv.
glossary=$(awk -F'\t' 'NR > 1 { print $1 "\t" $2 }' "$dir/glossary.tsv" |
  jq -R -s -c 'split("\n") | map(select(. != "") | split("\t") | {term: .[0], words: (.[1] | split(","))})')
expand_query() { # question -> question plus matching rule terms
  jq -r -n --arg q "$1" --argjson g "$glossary" '
    [$g[] | select(.words | any(. as $w | $q | contains($w))) | .term] as $t
    | if ($t | length) == 0 then $q else "\($q) \($t | join(" "))" end'
}
queries=$(mktemp)

# The employee type named in the question, read from its words only (empty when none).
role_of() { # question -> employee type or empty
  case "$1" in
    *パート* | *アルバイト*) echo パートタイマー ;;
    *契約社員*) echo 契約社員 ;;
    *出向*) echo 出向者 ;;
    *正社員*) echo 正社員 ;;
    *) echo "" ;;
  esac
}

# LINKS=1 adds, right after each of the top LINKS_TOP (default 5) results, the articles linked to
# it, wherever they rank: (1) articles its text refers to by name ("就業規則 第5条"), and (2) for
# a question naming an employee type, the article that makes it apply to that type (the "basis"
# column of infra/scripts/applicability.tsv, e.g. 賃金規程 第2条 for 賃金規程 第8条 and a
# part-timer). What was added per question is written to <report>-links.tsv.
# LINKS_SKIP_NAMED=1 does not add (2) when the article body (without the chunk header) already
# names the employee type, e.g. 賃金規程 第9条 "契約社員…には支給しない" for a contract employee.
# LINKS_NO_BASIS=1 does not add (2) at all, so the table is not used.
# LINKS_MERGE=1 does not insert a linked article as a result of its own: it is attached to the
# result that links to it (in "linked"), and taken out of its own rank. It does not use up one of
# the top k, and it counts as retrieved at the rank of the result it is attached to.
links_top=${LINKS_TOP:-5}
basis=$(awk -F'\t' 'NR > 1 && $5 != "-" { print $1 "\t" $2 "\t" $5 }' "$dir/../infra/scripts/applicability.tsv" |
  jq -R -s -c 'split("\n") | map(select(. != "") | split("\t")) | map({key: "\(.[0])\t\(.[1])",
    value: (.[2] | split(";") | map(split(":") | {key: .[0], value: (.[1] | sub(" "; "_") + ".md")}) | from_entries)}) | from_entries')
links=$(mktemp)
add_links() { # employee type, id; reads a Retrieve response on stdin
  local out
  out=$(jq -c --arg role "$1" --argjson basis "$basis" --argjson n "$links_top" \
    --argjson skip_named "$([ -n "${LINKS_SKIP_NAMED:-}" ] && echo true || echo false)" \
    --argjson no_basis "$([ -n "${LINKS_NO_BASIS:-}" ] && echo true || echo false)" \
    --argjson merge "$([ -n "${LINKS_MERGE:-}" ] && echo true || echo false)" '
    def file: .location.s3Location.uri | split("/")[-1];
    def doc_art: file | capture("^(?<d>.+)_(?<a>第[0-9]+条)\\.md$");
    def refs: [.content.text | scan("(パートタイマー就業規則|契約社員就業規則|育児・介護休業規程|情報セキュリティ規程|慶弔見舞金規程|出向者取扱規程|在宅勤務規程|就業規則|賃金規程|旅費規程) (第[0-9]+条)") | "\(.[0])_\(.[1]).md"];
    # The article text without the chunk header (title, scope, chapter, article heading lines).
    def body: (.content.text | split("\n")) as $l | ([$l | to_entries[] | select(.value | startswith("### ")) | .key] | first) as $h
      | if $h == null then .content.text else $l[($h + 1):] | join("\n") end;
    def based: if $no_basis or $role == "" then []
      elif $skip_named and (body | contains($role)) then []
      else doc_art as $x
      | [($basis["\($x.d)\t\($x.a)"] // $basis["\($x.d)\t*"] // {})[$role] // empty] end;
    (.retrievalResults | map({key: file, value: .}) | from_entries) as $by
    | .retrievalResults as $r
    | ($r[0:$n] | map(file)) as $top
    | (reduce ($r[0:$n][]) as $c ({out: [], seen: $top, added: []};
        ([$c | refs[], based[]] | map(select(. as $f | $by[$f] != null))) as $l
        | .out += [$c]
        | reduce $l[] as $f (.; if (.seen | index($f)) then . else
            (if $merge then .out[-1].linked += [$by[$f]] else .out += [$by[$f]] end)
            | .seen += [$f] | .added += [$f] end))) as $acc
    | {retrievalResults: ($acc.out + [$r[$n:][] | select(file as $f | $acc.added | index($f) | not)]), added: $acc.added}')
  jq -r --arg id "$2" '"\($id)\t\(.added | join(","))"' <<<"$out" >>"$links"
  jq -c '{retrievalResults}' <<<"$out"
}
maybe_links() { # employee type, id
  if [ -n "${LINKS:-}" ]; then add_links "$1" "$2"; else cat; fi
}

# Retrieve returns at most 100 results, so this counts all chunks while there are fewer than 100.
chunk_count=$(retrieve "規程" 100 | jq '.retrievalResults | length')

rows=$(mktemp)
material=$(mktemp)
trap 'rm -f "$rows" "$queries" "$links" "$material"' EXIT

# With MATERIAL, questions without a source are retrieved too (for their material), but not scored.
jq -c '.[] | select(.source != null or (env.MATERIAL // "") != "")' "$dir/questions.json" | while read -r q; do
  echo "retrieving $(jq -r '.id' <<<"$q")" >&2
  query=$(jq -r '.question' <<<"$q")
  if [ -n "${GLOSSARY:-}" ]; then
    query=$(expand_query "$query")
    printf '%s\t%s\t%s\n' "$(jq -r '.id' <<<"$q")" "$(jq -r '.question' <<<"$q")" "$query" >>"$queries"
  fi
  final=$(retrieve "$query" "$depth" | maybe_links "$(role_of "$(jq -r '.question' <<<"$q")")" "$(jq -r '.id' <<<"$q")")
  # MATERIAL=k writes each question's final top k chunks (what an answer model would be given)
  # to <report>-material.jsonl, for experiments/answer.sh and run.sh (MATERIAL_FILE).
  if [ -n "${MATERIAL:-}" ]; then
    jq -c --argjson q "$q" --argjson k "$MATERIAL" '$q + {retrieved: [.retrievalResults[0:$k] | to_entries[]
      | {rank: (.key + 1), score: .value.score, file: (.value.location.s3Location.uri | split("/")[-1]), text: .value.content.text}
        + (if .value.linked then {linked: [.value.linked[] | {score, file: (.location.s3Location.uri | split("/")[-1]), text: .content.text}]} else {} end)]}' \
      <<<"$final" >>"$material"
  fi
  [ "$(jq -r '.source' <<<"$q")" = null ] && continue
  jq -c --argjson q "$q" '
    # "a.md 第2条 / 第9条 / b.md 第5条" -> [{file: "a.md", art: "第2条"}, ...]
    ($q.source | split(" / ") | reduce .[] as $p ({file: null, golds: []};
      ($p | capture("^(?:(?<f>\\S+\\.md) )?(?<a>第[0-9]+条)$")) as $c
      | ($c.f // .file) as $f | .file = $f | .golds += [{file: $f, art: $c.a}]) | .golds) as $golds
    | [.retrievalResults[] | {
        file: (.location.s3Location.uri | split("/")[-1]),
        score: .score,
        head: (.content.text | gsub("[\\n|]"; " ") | .[0:40]),
        # Indices of the gold articles this chunk holds. Article files are named
        # <document>_第N条.md; compare by the document name. Articles attached to this chunk
        # (LINKS_MERGE) count as held by it.
        hits: ([., (.linked // [])[]] as $parts
          | [$golds | to_entries[] | .value as $g
             | select(any($parts[]; (.location.s3Location.uri | split("/")[-1] | sub("_第[0-9]+条\\.md$"; ".md")) == $g.file
                                    and (.content.text | contains($g.art + "（")))) | .key]) }
      | .gold = (.hits | length > 0)] as $r
    # Rank of each gold article (null when it is not in the results).
    | [range($golds | length) as $i | [$r | to_entries[] | select(.value.hits | index($i)) | .key + 1] | first] as $ranks
    | ([$ranks[] | select(. != null)] | min) as $rank
    | (if any($ranks[]; . == null) then null else ($ranks | max) end) as $all_rank
    | ([$r[] | select(.gold) | .score] | max) as $gs
    | ([$r[] | select(.gold | not) | .score] | max) as $ns
    | {id: $q.id, category: $q.category, source: $q.source, rank: $rank, all_rank: $all_rank,
       ranks: $ranks, top_score: $r[0].score, margin: (if $gs == null or $ns == null then null else $gs - $ns end),
       top: $r[0:3]}' <<<"$final" >>"$rows"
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
    "正解は根拠の条（questions.json の `source`）。そのファイルのチャンクで、条の見出し「第N条（」を含むものを正解とみなす。答えが文書にない質問は数えない。",
    "",
    "## 0. 根拠の条が全部そろうまでに要る件数",
    "",
    "質問ごとに、根拠の条が全部見つかるまでに、検索で上から何件取る必要があるか。すべての質問で全部そろうのに要る件数は、その最大。",
    "",
    "すべての質問で全部そろうのに要る件数：**\(if any(.[]; .all_rank == null) then "\($depth) より多い" else (map(.all_rank) | max) end)**（調べた深さ \($depth) 件）",
    "",
    "| 質問 | 要る件数 |", "|---|---|",
    (sort_by(-(.all_rank // 1000)) | .[] | select(.all_rank == null or .all_rank > 5)
      | "| \(.id) | \(.all_rank // "\($depth) より多い") |"),
    "",
    "## 1. 上位 k 件に正解が入る割合",
    "",
    "「どれか 1 つ」は、根拠の条のどれか 1 つが入った質問。「全部」は、根拠の条がすべて入った質問（根拠が 1 つの質問では同じ）。",
    "",
    "| k | どれか 1 つ | 全部 |", "|---|---|---|",
    "| 1 | \(pct(.rank != null and .rank <= 1)) | - |",
    "| 5 | \(pct(.rank != null and .rank <= 5)) | \(pct(.all_rank != null and .all_rank <= 5)) |",
    "| 10 | \(pct(.rank != null and .rank <= 10)) | \(pct(.all_rank != null and .all_rank <= 10)) |",
    "| \($depth) | \(pct(.rank != null)) | \(pct(.all_rank != null)) |",
    "",
    "## 2. 5 件がチャンク全体に占める割合",
    "",
    "チャンクの数：\(if $chunks >= 100 then "100 以上" else $chunks end)（5 件は \(500 / $chunks | round)% 以下）",
    "",
    "## 3. 似ている度合い（スコア）の広がり",
    "",
    "| 値 | 最小 | 中央値 | 最大 |", "|---|---|---|---|",
    "| 1 位の似ている度合い | \($t | min | r3) | \($t | med | r3) | \($t | max | r3) |",
    "| 正解との差（正解の最高 − 不正解の最高） | \($m | min | r3) | \($m | med | r3) | \($m | max | r3) |",
    "",
    "正解との差がプラスなら正解が 1 位。マイナスが大きいほど、不正解に大きく負けている。",
    "",
    "## 4. 失敗のしかた（根拠の条のどれかが 5 位より下の質問）",
    "",
    "| 質問 | 種類 | 正解 | 条ごとの順位 | 1〜3 位の文書 |", "|---|---|---|---|---|",
    (.[] | select(.all_rank == null or .all_rank > 5)
      | "| \(.id) | \(.category) | \(.source) | \(.ranks | map(. // "\($depth) 位より下" | tostring) | join(", ")) | \([.top[] | "\(.file)「\(.head)」"] | join("<br>")) |"),
    "",
    "## 全問",
    "",
    "条ごとの順位は、`source` に書いた順。",
    "",
    "| 質問 | 種類 | 条ごとの順位 | 正解との差 | 1 位の文書 |", "|---|---|---|---|---|",
    (.[] | "| \(.id) | \(.category) | \(.ranks | map(. // "-" | tostring) | join(", ")) | \(if .margin == null then "-" else (.margin | r3) end) | \(.top[0].file) |")
' "$rows" >"$out"

if [ -n "${GLOSSARY:-}" ]; then
  { printf 'id\tquestion\trewritten\n'; cat "$queries"; } >"${out%.md}-queries.tsv"
fi
if [ -n "${LINKS:-}" ]; then
  { printf 'id\tadded\n'; cat "$links"; } >"${out%.md}-links.tsv"
fi
if [ -n "${MATERIAL:-}" ]; then
  cp "$material" "${out%.md}-material.jsonl"
fi

echo "wrote $out" >&2
