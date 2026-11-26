#!/usr/bin/env bash
# Print how close each text is to a base text, as the cosine similarity of their vectors from
# the embedding model the Knowledge Base uses (Titan Text Embeddings V2, 512 dims, normalized).
# An argument that is a path to an existing file is replaced by the file's contents, so chunk
# files (infra/build/articles/*.md) can be compared too.
#
# usage: similarity.sh <base text> <text or file>...
# example: similarity.sh 残業 時間外勤務手当 infra/build/articles/賃金規程_第2条.md
# DIMS=256|512|1024 picks the number of dimensions (default 512, as the Knowledge Base).
#
# The values are raw cosine similarities, not the Knowledge Base's relevance scores (which are
# on a different scale, about 0.6-0.7 here); compare them only with each other.
set -euo pipefail
region=ap-northeast-1
dims=${DIMS:-512}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

text_of() { if [ -f "$1" ]; then cat "$1"; else printf '%s' "$1"; fi; }
embed() { # text -> JSON array
  aws bedrock-runtime invoke-model --region "$region" --model-id amazon.titan-embed-text-v2:0 \
    --cli-binary-format raw-in-base64-out \
    --body "$(jq -nc --arg t "$1" --argjson d "$dims" '{inputText: $t, dimensions: $d, normalize: true}')" \
    "$work/out.json" >/dev/null
  jq -c '.embedding' "$work/out.json"
}

base=$(embed "$(text_of "$1")")
echo "基準：$1"
shift
for t in "$@"; do
  v=$(embed "$(text_of "$t")")
  jq -n -r --argjson a "$base" --argjson b "$v" --arg t "$t" \
    '[range($a | length) as $i | $a[$i] * $b[$i]] | add | "\(. * 1000 | round / 1000)\t\($t)"'
done
