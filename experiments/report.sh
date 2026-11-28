#!/usr/bin/env bash
# Print a Markdown report for a run directory written by run.sh (settings.json, judged.jsonl):
# how many runs each question passed, then each question's answers, verdicts and retrieved chunks.
set -euo pipefail

out=${1:?usage: report.sh <run directory>}

jq -rs --slurpfile s "$out/settings.json" --slurpfile q "$(dirname "$0")/questions.json" \
  --rawfile prompt "$(dirname "$0")/$(jq -r '.prompt' "$out/settings.json")" '
  $s[0] as $s
  # The held-out set is read from the current questions.json.
  | [$q[0][] | select(.holdout) | .id] as $holdout
  | group_by(.id) as $byq
  | [$byq[] | {id: .[0].id, category: .[0].category, n: length, holdout: (.[0].id | IN($holdout[])),
      pass: (map(select(.judge.verdict == "pass")) | length), lines: .}] as $qs
  # keep the order of questions.json
  | ([.[] | .id] | reduce .[] as $i ([]; if index([$i]) then . else . + [$i] end)) as $order
  | ($qs | INDEX(.id)) as $qi
  | [$order[] | $qi[.]] as $qs
  | "# \($s.date) \($s.data_source)\(if ($s.label // "") != "" then "-" + $s.label else "" end) prompt-\($s.prompt | split("/")[-1] | sub("\\.txt$"; ""))",
    "",
    "## 設定",
    "",
    "| 項目 | 値 |", "|---|---|",
    "| データソース | `\($s.data_source)` |",
    "| チャンク | `\($s.chunking | tojson)` |",
    "| ベクトル化のモデル | `\($s.embedding)` |",
    "| 回答のモデル | `\($s.answer_model)`（温度 \($s.temperature)） |",
    "| 検索で返す数 | \($s.results_per_query) |",
    "| 実行の回数 | \($s.runs) |",
    "| 採点のモデル | `\($qs[0].lines[0].judge.model)` |",
    "| プロンプト | `\($s.prompt)` |",
    "",
    "```", ($prompt | rtrimstr("\n")), "```",
    "",
    "## 結果",
    "",
    "調整用の質問と、確認用の質問（`questions.json` の `holdout`）に分けて数える。数は採点のモデルの pass で、人手で確かめる前の値。",
    "",
    "| pass の回数 | 調整用 | 確認用 |", "|---|---|---|",
    ([range($s.runs; -1; -1)] | map(. as $k | "| \($k) / \($s.runs) | \($qs | map(select(.pass == $k and (.holdout | not))) | length) | \($qs | map(select(.pass == $k and .holdout)) | length) |") | .[]),
    "",
    "実行ごとの合計（調整用）：\([range(1; $s.runs + 1) as $r | [$qs[] | select(.holdout | not) | .lines[] | select(.run == $r and .judge.verdict == "pass")] | length | "\(.)/\($qs | map(select(.holdout | not)) | length)"] | join("、"))",
    "",
    "実行ごとの合計（確認用）：\([range(1; $s.runs + 1) as $r | [$qs[] | select(.holdout) | .lines[] | select(.run == $r and .judge.verdict == "pass")] | length | "\(.)/\($qs | map(select(.holdout)) | length)"] | join("、"))",
    "",
    "| 質問 | 種類 | 確認用 | pass の回数 | fail の理由（採点） |", "|---|---|---|---|---|",
    ($qs[] | "| \(.id) | \(.category) | \(if .holdout then "○" else "" end) | \(.pass) / \(.n) | \([.lines[] | select(.judge.verdict != "pass") | "run \(.run)：\(.judge.reason // .judge.verdict)"] | unique | join("<br>") | gsub("\\|"; "／")) |"),
    "",
    ($qs[] |
      "## \(.id)（\(.category)）",
      "",
      "- 質問：\(.lines[0].question)",
      "- 必須の要点：\(.lines[0].expected | join(" / "))",
      "- 根拠の条：\(.lines[0].source // "（文書にない）")",
      (if .lines[0].support then "- 補足の要点：\((.lines[0].support.expected // []) | join(" / "))（\(.lines[0].support.source // "")）" else empty end),
      "",
      (.lines | group_by(.answer)[] |
        "**答え（run \(map(.run | tostring) | join(", "))）**：採点 \(map(.judge.verdict) | unique | join(" / "))。\(.[0].judge.reason // "")",
        "",
        (.[0].answer | split("\n") | map("> " + .) | join("\n")),
        ""),
      "**材料（回答のモデルに渡したチャンク）**",
      "",
      "| 順位 | 似ている度合い | チャンク | 先頭の 60 文字 |", "|---|---|---|---|",
      (.lines[0].retrieved[] | "| \(.rank) | \(if .score == null then "-" else .score * 1000 | round / 1000 end) | \(.file)\((.linked // []) | map("<br>＋ " + .file) | join("")) | \(.text | gsub("[\\n|]"; " ") | .[0:60]) |"),
      "")
' "$out/judged.jsonl"
