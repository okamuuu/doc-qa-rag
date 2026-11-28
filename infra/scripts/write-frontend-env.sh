#!/usr/bin/env bash
# Write frontend/.env.local with the chat endpoint of the deployed stack, read from the outputs
# file that `cdk deploy --outputs-file` wrote. Vite reads the file when it starts.
# usage: write-frontend-env.sh <cdk outputs json>
set -euo pipefail

outputs=${1:?usage: write-frontend-env.sh <cdk outputs json>}
dir=$(cd "$(dirname "$0")" && pwd)
url=$(jq -r '.DocQaRag.ChatUrl // empty' "$outputs")
[ -n "$url" ] || { echo "ChatUrl not found in $outputs" >&2; exit 1; }
echo "VITE_CHAT_URL=$url" >"$dir/../../frontend/.env.local"
echo "wrote frontend/.env.local (VITE_CHAT_URL=$url)" >&2
