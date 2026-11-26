#!/usr/bin/env bash
# Embed every chunk in infra/build/articles and every question with a source in
# experiments/questions.json, with Titan Text Embeddings V2 at the given dimensions
# (normalized), and save one JSON vector per file under <out dir>/<dims>/.
# usage: local-embed.sh <out dir> <dims>   (run from the repository root)
# Then rank with: python3 experiments/local-ranks.py <out dir>/<dims> .
# This imitates the Knowledge Base search without changing infra/: at 512 dims it gives the
# same gold ranks as the Knowledge Base (checked in cycle 011). Vectors already saved are
# reused, so the out dir should be a scratch directory.
set -euo pipefail
region=ap-northeast-1
out=$1/$2
mkdir -p "$out/chunks" "$out/questions"
embed() { # text, output file
  [ -s "$2" ] && return 0
  aws bedrock-runtime invoke-model --region "$region" --model-id amazon.titan-embed-text-v2:0 \
    --cli-binary-format raw-in-base64-out \
    --body "$(jq -nc --arg t "$1" --argjson d "$3" '{inputText: $t, dimensions: $d, normalize: true}')" \
    "$2.raw" >/dev/null
  jq -c '.embedding' "$2.raw" >"$2"
  rm -f "$2.raw"
}
for f in infra/build/articles/*.md; do
  embed "$(cat "$f")" "$out/chunks/$(basename "$f" .md).json" "$2"
done
jq -c '.[] | select(.source != null) | {id, question}' experiments/questions.json | while read -r q; do
  embed "$(jq -r '.question' <<<"$q")" "$out/questions/$(jq -r '.id' <<<"$q").json" "$2"
done
echo "embedded $(ls "$out/chunks" | wc -l | tr -d ' ') chunks and $(ls "$out/questions" | wc -l | tr -d ' ') questions at $2 dims" >&2
