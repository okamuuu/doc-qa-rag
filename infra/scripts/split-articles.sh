#!/usr/bin/env bash
# Split every document in <src> into one file per article ("### 第N条（見出し）") in <out>.
# Each file starts with a header so the chunk can be understood on its own:
#
#   # <document title>
#   適用範囲：<the scope sentence of the document>
#   ## <chapter>            (when the document has chapters)
#   ### 第N条（見出し）
#   <article body>
#
# With an applicability table (third argument, TSV: document, article or "*", target), the
# second line is instead "対象：<target>", taken from the row for the article, or else the
# document's "*" row. The table says, article by article, who the article applies to after
# following references such as "この規則に定めのないことは、就業規則の定めによる".
#
# The output is named <document>_第N条.md. Used with the data source chunking set to NONE,
# so one file becomes one chunk.
set -euo pipefail

src=${1:?usage: split-articles.sh <src dir> <out dir> [applicability.tsv]}
out=${2:?usage: split-articles.sh <src dir> <out dir> [applicability.tsv]}
table=${3:-}

rm -rf "$out"
mkdir -p "$out"

for f in "$src"/*.md; do
  base=$(basename "$f" .md)
  # The file is read twice: the first pass finds the scope sentence, the second writes articles.
  awk -v out="$out" -v base="$base" -v table="$table" '
    BEGIN {
      if (table != "") {
        while ((getline line < table) > 0) {
          split(line, c, "\t")
          if (c[1] != "document") target[c[1] "\t" c[2]] = c[3]
        }
        close(table)
      }
    }
    function flush() {
      if (art == "") return
      path = out "/" base "_" num ".md"
      printf "# %s\n", title > path
      if (table != "") {
        t = target[base "\t" num]
        if (t == "") t = target[base "\t*"]
        if (t == "") { print "no applicability row for " base " " num > "/dev/stderr"; exit 1 }
        printf "対象：%s\n", t > path
      } else if (scope != "") printf "適用範囲：%s\n", scope > path
      if (art_chapter != "") printf "%s\n", art_chapter > path
      printf "%s\n%s", art, body > path
      close(path)
    }
    FNR == NR {
      if ($0 ~ /^### /) in_scope = ($0 ~ /適用範囲/)
      else if (in_scope && scope == "" && $0 ~ /適用/) { scope = $0; sub(/^[0-9]+\. /, "", scope) }
      next
    }
    /^# / { title = substr($0, 3); sub(/（架空）$/, "", title); next }
    /^## / { chapter = $0; next }
    /^### / {
      flush()
      art = $0; art_chapter = chapter; body = ""
      num = $0; sub(/^### /, "", num); sub(/（.*$/, "", num)
      next
    }
    art != "" && $0 != "" { body = body $0 "\n" }
    END { flush() }
  ' "$f" "$f"
done

echo "split $(ls "$src"/*.md | wc -l | tr -d ' ') documents into $(ls "$out" | wc -l | tr -d ' ') articles in $out" >&2
