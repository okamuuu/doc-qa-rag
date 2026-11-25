#!/usr/bin/env bash
# Split every document in <src> into one file per article ("### 第N条（見出し）") in <out>.
# Each file starts with a header so the chunk can be understood on its own:
#
#   # <document title>
#   適用範囲：<every item of the document's scope article, joined on one line>
#   ## <chapter>            (when the document has chapters)
#   ### 第N条（見出し）
#   <article body>
#
# The output is named <document>_第N条.md. Used with the data source chunking set to NONE,
# so one file becomes one chunk.
set -euo pipefail

src=${1:?usage: split-articles.sh <src dir> <out dir>}
out=${2:?usage: split-articles.sh <src dir> <out dir>}

rm -rf "$out"
mkdir -p "$out"

for f in "$src"/*.md; do
  base=$(basename "$f" .md)
  # The file is read twice: the first pass collects the scope article, the second writes articles.
  # The whole article is kept, not only its first sentence, because exclusions in later items
  # (e.g. "入社1年未満は取れない") are what an answer needs and would otherwise be lost.
  awk -v out="$out" -v base="$base" '
    function flush() {
      if (art == "") return
      path = out "/" base "_" num ".md"
      printf "# %s\n", title > path
      if (scope != "") printf "適用範囲：%s\n", scope > path
      if (art_chapter != "") printf "%s\n", art_chapter > path
      printf "%s\n%s", art, body > path
      close(path)
    }
    FNR == NR {
      if ($0 ~ /^#/) in_scope = ($0 ~ /^### .*適用範囲/)
      else if (in_scope && $0 != "") { scope = (scope == "" ? "" : scope " ") $0 }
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
