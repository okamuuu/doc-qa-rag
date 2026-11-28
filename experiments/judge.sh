#!/usr/bin/env bash
# Judge answers with an LLM. Reads answer lines (JSONL with question, expected, source, support,
# answer) from the file given as the first argument and prints them with a "judge" field added.
#
# JUDGE_DOCS picks which rule text the judge sees:
#   all (default)  every document in infra/sample-docs, the same for every line, so the verdict
#                  does not depend on how documents are chunked or what was retrieved
#   material       only the articles that matter for the line: the ones given to the answer model
#                  (.retrieved[].file) and the question's source and supporting articles, as
#                  written by split-articles.sh (without anything run.sh added to the chunks).
#                  About a quarter of the text of "all".
#   topic          only the articles whose topics (experiments/topics.tsv) match the question's
#                  topic (questions.json, looked up by id), the articles marked "*" there, and the
#                  question's source and supporting articles. Does not depend on what was retrieved.
#
# JUDGE_DRY=1 prints, for each line, the size of the messages and the articles that would be sent,
# without asking the judge.
#
# JUDGE picks who judges:
#   bedrock (default)  Converse on Amazon Bedrock, temperature 0
#   claude             Claude Code (`claude -p`), run from an empty temporary directory with
#                      --safe-mode, its own system prompt and no tools, so it sees only the
#                      rules, the documents and the line being judged (no project files,
#                      CLAUDE.md or memory). Claude Code cannot set the temperature.
#
# JUDGE_MODELS is a list of judge models, weakest first, separated by spaces (for example
# "sonnet opus claude-fable-5-2"). Each line is judged by the first model; only when the verdict
# is not pass, the next model judges the same line, and so on. The line passes when any model
# passes it, and fails with the last model's reasons when none does. Every model's verdict is
# kept in .judge.tried. Without JUDGE_MODELS, the single model JUDGE_MODEL judges.
set -euo pipefail

region=ap-northeast-1
judge=${JUDGE:-bedrock}
case "$judge" in
  bedrock) judge_model=${JUDGE_MODEL:-jp.anthropic.claude-sonnet-4-6} ;;
  claude) judge_model=${JUDGE_MODEL:-sonnet} ;;
  *) echo "JUDGE must be bedrock or claude, not $judge" >&2; exit 1 ;;
esac
judge_models=${JUDGE_MODELS:-$judge_model}
dir=$(cd "$(dirname "$0")" && pwd)
docs="$dir/../infra/sample-docs"

judge_docs=${JUDGE_DOCS:-all}
case "$judge_docs" in
  all)
    corpus=$(for f in "$docs"/*.md; do printf '<文書 name="%s">\n%s\n</文書>\n\n' "$(basename "$f")" "$(cat "$f")"; done)
    intro='下に、すべての規程の原文があります。'
    ;;
  material)
    articles=$(mktemp -d)
    "$dir/../infra/scripts/split-articles.sh" "$docs" "$articles" 2>/dev/null
    corpus=
    intro='質問ごとに、その質問に関係する規程の条の原文が渡されます（回答した人に渡した条と、根拠の条）。渡された条にないことは、原文にないことに数えます。'
    ;;
  topic)
    articles=$(mktemp -d)
    "$dir/../infra/scripts/split-articles.sh" "$docs" "$articles" 2>/dev/null
    corpus=
    intro='質問ごとに、その質問に関係する規程の条の原文が渡されます（質問の話題についての条と、各規則の適用範囲の条と、根拠の条）。渡された条にないことは、原文にないことに数えます。'
    ;;
  *) echo "JUDGE_DOCS must be all, material or topic, not $judge_docs" >&2; exit 1 ;;
esac

rules='あなたは、社内規程についての質問への答えを判定する判定者です。'"$intro"'

判定の決まり：
- 答えが文書にある質問（「必ず要る要点」がある質問）：
  - 必ず要る要点が、すべて答えに入っていること。言い換えや、はっきりした含意でもよい
  - 規程の原文と食い違うこと、原文にないこと（推測、一般論、計算の誤りなど）を言っていないこと
  - 質問にない前提を勝手に置いて、答えを変えていないこと（例：子の手当を聞かれたのに、配偶者の手当を足す）。これも原文にないことに数える
  - 「あるとよい要点」は、なくてもよい。聞かれていない正しい情報を付け足すのもよい（原文にあれば）
  - 「対象の身分」があるときは、その身分の場合の答えとして判定する。その身分の場合に限って答えていても、前提を勝手に置いたことにはしない。その身分に当てはまらない決まりを、その身分の答えとして言っていたら、食い違いに数える

食い違いを判定するときの注意：
- 「食い違う」とするときは、必ずその根拠になる原文の文を、文書の名前と条をつけてそのまま引用する。引用できないなら、食い違いとしない
- 条件や除外が、どの条に当てはまるかを原文で確かめる（例：「第3条から第6条の休業」の除外は、第7条には当てはまらない）
- 似た数字（正社員と契約社員、本人と配偶者など）を取り違えていないか、引用した原文で確かめる
- 答えが計算した値（合計の倍率、金額の合計など）は、原文の数字で自分も計算して確かめる。合わなければ原文にないことに数える
- 必ず要る要点は、答えの結論として入っていればよい。理由や根拠の条まで書いている必要はない
- 答えが文書にない質問（「必ず要る要点」が「規程には記載がないと答える」の質問）：
  - 規程に記載がないと答え、推測で答えていなければ pass。関係する原文の事実を添えるのはよい
- 答えの言語は問わない

pass か fail かは、あなたは書かない。次の 2 つを書けば、決まりに従って機械的に決まる：
- required：必ず要る要点のそれぞれが答えに入っているか（答えが文書にない質問では、「規程には記載がないと答える」「推測で答えない」のそれぞれを満たしているか）
- wrong：原文と食い違うこと、原文にないこと。1 つもなければ空の配列

出力は、次の順で、次の形の JSON だけにする（コードブロックや説明は付けない）：
{"required": [{"point": "必ず要る要点", "present": true}], "wrong": [{"claim": "答えの中の、原文と食い違うこと・原文にないこと", "kind": "食い違い または 原文にない", "quote": "食い違いのときは根拠の原文（文書の名前と条つき）。原文にないときは空"}], "reason": "required と wrong の中身を 1 文でまとめる"}'

if [ "$judge_docs" = all ]; then
  system=$(jq -nc --arg c "$corpus" --arg r "$rules" \
    '[{text: ("規程の原文：\n\n" + $c)}, {cachePoint: {type: "default"}}, {text: $r}]')
else
  system=$(jq -nc --arg r "$rules" '[{text: $r}]')
fi
system_text=$(jq -r 'map(.text // empty) | join("\n\n")' <<<"$system")

# Verdicts already given in this run, one file per message sent to the judge. When a later line
# sends exactly the same message (same question, required points and answer, as happens for the
# three runs at temperature 0), its verdict is copied instead of asking the judge again.
seen=$(mktemp -d)
work=
if [ "$judge" = claude ]; then
  work=$(mktemp -d)
fi
trap 'rm -rf "$seen" "${articles:-}"; [ -z "$work" ] || rmdir "$work"' EXIT

# Print the articles that matter for one line (JUDGE_DOCS=material): the files given to the answer
# model, then the source and supporting articles that were not among them.
# "a.md 第2条 / 第9条 / b.md 第5条" names a_第2条.md a_第9条.md b_第5条.md.
# JUDGE_DOCS=topic: the articles of the question's topic in topics.tsv instead of the retrieved ones.
articles_of() {
  jq -r --arg mode "$judge_docs" --slurpfile q "$dir/questions.json" --rawfile t "$dir/topics.tsv" '
    def files: if . == null then [] else split(" / ") | reduce .[] as $p ({file: null, out: []};
        ($p | capture("^(?:(?<f>\\S+)\\.md )?(?<a>第[0-9]+条)$")) as $c
        | ($c.f // .file) as $f | .file = $f | .out += ["\($f)_\($c.a).md"]) | .out end;
    .id as $id
    | (if $mode == "topic" then
        ($q[0] | map(select(.id == $id)) | if length == 1 then .[0].topic // error("no topic for \($id)")
          else error("no question \($id)") end) as $want
        | [$t | split("\n")[1:][] | select(. != "") | split("\t")
           | select((.[1] | split(",")) as $have | ($have | index("*")) or any($want[]; . as $w | $have | index($w)))
           | .[0]]
      else [.retrieved[]? | .file, .linked[]?.file] end)
    + (.source | files) + (.support.source | files) | unique | .[]' <<<"$1" |
    while read -r f; do
      [ -f "$articles/$f" ] || { echo "no article file $f" >&2; exit 1; }
      printf '<条 file="%s">\n%s\n</条>\n\n' "$f" "$(cat "$articles/$f")"
    done
}

# Print {model, text} for one user message ($2) judged by one model ($1): the model that ran and
# the judge's reply text.
ask() {
  if [ "$judge" = claude ]; then
    (cd "$work" && claude -p --safe-mode --model "$1" --tools "" --strict-mcp-config \
      --no-session-persistence --system-prompt "$system_text" --output-format json "$2") |
      jq -c '{model: (.modelUsage // {} | keys | join(",")), text: .result}'
  else
    aws bedrock-runtime converse --region "$region" --model-id "$1" \
      --system "$system" \
      --messages "$(jq -nc --arg t "$2" '[{role: "user", content: [{text: $t}]}]')" \
      --inference-config '{"temperature":0,"maxTokens":1024}' \
      --query 'output.message.content[0].text' --output text |
      jq -Rsc --arg m "$1" '{model: $m, text: .}'
  fi
}

# Set $judged to the verdict of one model ($1) on one user message ($2).
judge_with() {
  local attempt reply used_model raw body verdict
  # Ask again once when the call fails or the reply is not a judge object (the model sometimes
  # writes broken JSON). A call that fails twice is kept as an error instead of stopping the run.
  for attempt in 1 2; do
    reply=$(ask "$1" "$2") || reply=
    [ -n "$reply" ] || reply=$(jq -nc --arg m "$1" '{model: $m, text: "judge call failed"}')
    used_model=$(jq -r '.model' <<<"$reply")
    raw=$(jq -r '.text' <<<"$reply")
    # Take the text from the first "{" to the last "}" (the judge sometimes adds words or a
    # code fence), and keep the line even when that is not one JSON object, marked as an error.
    body=${raw#*\{}
    body="{${body%\}*}}"
    # The verdict is computed here, not by the model: pass when every required point is present
    # and nothing wrong was found. This keeps the verdict consistent with the reasons.
    verdict=$(jq -cs 'if length == 1 and (.[0] | type) == "object" and (.[0].required | type) == "array"
        then .[0] | .verdict = (if (.required | length > 0 and all(.present == true)) and ((.wrong // []) | length == 0)
          then "pass" else "fail" end)
        else error("not a judge object") end' <<<"$body" 2>/dev/null) && break
    verdict=$(jq -nc --arg raw "$raw" '{verdict: "error", reason: "judge did not return JSON", raw: $raw}')
  done
  judged=$(jq -nc --argjson j "$verdict" --arg m "$used_model" '$j + {model: $m}')
}

while read -r line; do
  user=$(jq -r '
    "質問：\(.question)\n\n" + (if .role then "対象の身分：\(.role)\n\n" else "" end) + "必ず要る要点：\n\(.expected | map("- " + .) | join("\n"))\n\n" +
    "あるとよい要点：\n\((.support.expected // []) | if length == 0 then "（なし）" else map("- " + .) | join("\n") end)\n\n" +
    "根拠の条：\(.source // "（文書にない）")\n\n答え：\n\(.answer)"' <<<"$line")
  if [ "$judge_docs" != all ]; then
    user="規程の原文（この質問に関係する条）：

$(articles_of "$line")

$user"
  fi
  if [ -n "${JUDGE_DRY:-}" ]; then
    # Print what would be sent instead of asking the judge (no cost).
    jq -nc --argjson l "$line" --arg s "$system_text" --arg u "$user" \
      '{id: $l.id, run: ($l.run // 1), system_chars: ($s | length), user_chars: ($u | length),
        files: [$u | scan("<条 file=\"([^\"]+)\">") | .[0]]}'
    continue
  fi
  key=$seen/$(shasum -a 256 <<<"$user" | cut -d' ' -f1)
  if [ -f "$key" ]; then
    echo "copying $(jq -r '"\(.id) (run \(.run // 1))"' <<<"$line")" >&2
    jq -c --slurpfile j "$key" '. + {judge: ($j[0] + {copied: true})}' <<<"$line"
    continue
  fi
  # Go up the list of models until one passes the line. The verdict kept is the first pass, or
  # the last model's when none passes.
  tried='[]'
  for m in $judge_models; do
    echo "judging $(jq -r '"\(.id) (run \(.run // 1))"' <<<"$line") with $m" >&2
    judge_with "$m" "$user"
    tried=$(jq -c --argjson j "$judged" '. + [$j | {model, verdict, reason}]' <<<"$tried")
    if [ "$(jq -r '.verdict' <<<"$judged")" = pass ]; then break; fi
  done
  if [ "$judge_models" != "${judge_models%% *}" ]; then
    judged=$(jq -c --argjson t "$tried" '. + {tried: $t}' <<<"$judged")
  fi
  # A reply that was not JSON is not kept, so the next identical line asks the judge again.
  [ "$(jq -r '.verdict' <<<"$judged")" = error ] || printf '%s\n' "$judged" >"$key"
  jq -c --argjson j "$judged" '. + {judge: $j}' <<<"$line"
done <"$1"
