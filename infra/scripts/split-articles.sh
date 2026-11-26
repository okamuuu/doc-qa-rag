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
# With an applicability table (third argument, TSV: document, article or "*", target, related),
# each chunk also gets <file>.metadata.json with a "related" string list: the employee types
# the article says something about (who it applies to, or who it excludes). The row for the
# article is used, or else the document's "*" row. The table is made by reading the rules,
# following references such as "この規則に定めのないことは、就業規則の定めによる".
# With TARGET_HEADER=1 as well, the second line is "対象：<target>" instead of the scope
# sentence (cycle 009).
#
# The output is named <document>_第N条.md. Used with the data source chunking set to NONE,
# so one file becomes one chunk.
set -euo pipefail

# With a category table as well (fourth argument, TSV: document, article or "*", categories), the
# metadata also gets a "categories" string list: the topics the article is about (cycle 015).
src=${1:?usage: split-articles.sh <src dir> <out dir> [applicability.tsv [categories.tsv]]}
out=${2:?usage: split-articles.sh <src dir> <out dir> [applicability.tsv [categories.tsv]]}
table=${3:-}
cattable=${4:-}

rm -rf "$out"
mkdir -p "$out"

for f in "$src"/*.md; do
  base=$(basename "$f" .md)
  # The file is read twice: the first pass finds the scope sentence, the second writes articles.
  awk -v out="$out" -v base="$base" -v table="$table" -v cattable="$cattable" -v target_header="${TARGET_HEADER:-}" '
    BEGIN {
      if (table != "") {
        while ((getline line < table) > 0) {
          split(line, c, "\t")
          if (c[1] != "document") { target[c[1] "\t" c[2]] = c[3]; related[c[1] "\t" c[2]] = c[4] }
        }
        close(table)
      }
      if (cattable != "") {
        while ((getline line < cattable) > 0) {
          split(line, c, "\t")
          if (c[1] != "document") cats[c[1] "\t" c[2]] = c[3]
        }
        close(cattable)
      }
    }
    function lookup(m, k) { return (k in m) ? m[k] : m[base "\t*"] }
    function strlist(s,    n, parts, i, l) {
      n = split(s, parts, ","); l = ""
      for (i = 1; i <= n; i++) l = l (i > 1 ? ", " : "") "\"" parts[i] "\""
      return l
    }
    function flush() {
      if (art == "") return
      path = out "/" base "_" num ".md"
      printf "# %s\n", title > path
      if (table != "") {
        k = base "\t" num
        t = lookup(target, k); r = lookup(related, k)
        if (t == "" || r == "") { print "no applicability row for " base " " num > "/dev/stderr"; exit 1 }
        meta = path ".metadata.json"
        attrs = sprintf("\"related\": {\"value\": {\"type\": \"STRING_LIST\", \"stringListValue\": [%s]}, \"includeForEmbedding\": false}", strlist(r))
        if (cattable != "") {
          cs = lookup(cats, k)
          if (cs == "") { print "no category row for " base " " num > "/dev/stderr"; exit 1 }
          attrs = attrs sprintf(", \"categories\": {\"value\": {\"type\": \"STRING_LIST\", \"stringListValue\": [%s]}, \"includeForEmbedding\": false}", strlist(cs))
        }
        printf "{\"metadataAttributes\": {%s}}\n", attrs > meta
        close(meta)
      }
      if (table != "" && target_header != "") printf "対象：%s\n", t > path
      else if (scope != "") printf "適用範囲：%s\n", scope > path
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

echo "split $(ls "$src"/*.md | wc -l | tr -d ' ') documents into $(ls "$out"/*.md | wc -l | tr -d ' ') articles in $out" >&2
