#!/usr/bin/env bash
# Run every question in questions.json against the deployed knowledge base and write the
# retrieved chunks and generated answers to results/<date>-<data source name>.md.
set -euo pipefail

region=ap-northeast-1
stack=DocQaRag
model_profile=jp.anthropic.claude-haiku-4-5-20251001-v1:0
results_per_query=5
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
account=$(aws sts get-caller-identity --query Account --output text)
model_arn="arn:aws:bedrock:$region:$account:inference-profile/$model_profile"

ds_json=$(aws bedrock-agent get-data-source --knowledge-base-id "$kb" --data-source-id "$ds" --region "$region")
kb_json=$(aws bedrock-agent get-knowledge-base --knowledge-base-id "$kb" --region "$region")
ds_name=$(jq -r '.dataSource.name' <<<"$ds_json")

# Prompt template file (first argument). Defaults to prompts/base.txt.
prompt_file=${1:-$dir/prompts/base.txt}
prompt_name=$(basename "$prompt_file" .txt)
generation_config=$(jq -nc --rawfile p "$prompt_file" '{promptTemplate: {textPromptTemplate: $p}}')

mkdir -p "$dir/results"
# LABEL (optional) names a variant that the data source name does not show, such as a change
# in how documents are split. It is added to the file name so results are not overwritten.
out="$dir/results/$(date +%Y-%m-%d)-$ds_name${LABEL:+-$LABEL}-prompt-$prompt_name.md"

{
  echo "# $(date +%Y-%m-%d) $ds_name prompt-$prompt_name"
  echo
  echo "## 設定"
  echo
  echo "| 項目 | 値 |"
  echo "|---|---|"
  echo "| データソース | \`$ds_name\` |"
  echo "| チャンク | \`$(jq -c '.dataSource.vectorIngestionConfiguration.chunkingConfiguration' <<<"$ds_json")\` |"
  echo "| 埋め込みモデル | \`$(jq -r '.knowledgeBase.knowledgeBaseConfiguration.vectorKnowledgeBaseConfiguration.embeddingModelArn | split("/")[-1]' <<<"$kb_json")\` |"
  echo "| 次元数 | $(jq -r '.knowledgeBase.knowledgeBaseConfiguration.vectorKnowledgeBaseConfiguration.embeddingModelConfiguration.bedrockEmbeddingModelConfiguration.dimensions' <<<"$kb_json") |"
  echo "| 回答生成のモデル | \`$model_profile\` |"
  echo "| 検索で返す数 | $results_per_query |"
  echo "| プロンプト | \`prompts/$prompt_name.txt\` |"
  echo
  echo '```'
  cat "$prompt_file"
  echo '```'
  echo
} >"$out"

jq -c '.[]' "$dir/questions.json" | while read -r q; do
  id=$(jq -r '.id' <<<"$q")
  text=$(jq -r '.question' <<<"$q")
  echo "running $id" >&2

  retrieved=$(aws bedrock-agent-runtime retrieve --knowledge-base-id "$kb" --region "$region" \
    --retrieval-query "$(jq -nc --arg t "$text" '{text: $t}')" \
    --retrieval-configuration "{\"vectorSearchConfiguration\":{\"numberOfResults\":$results_per_query}}")

  generated=$(aws bedrock-agent-runtime retrieve-and-generate --region "$region" \
    --input "$(jq -nc --arg t "$text" '{text: $t}')" \
    --retrieve-and-generate-configuration "$(jq -nc --arg kb "$kb" --arg m "$model_arn" --argjson g "$generation_config" \
      '{type: "KNOWLEDGE_BASE", knowledgeBaseConfiguration: {knowledgeBaseId: $kb, modelArn: $m, generationConfiguration: $g}}')")

  {
    echo "## ${id}（$(jq -r '.category' <<<"$q")）"
    echo
    echo "- 質問：$text"
    echo "- 期待：$(jq -r '.expected | join(" / ")' <<<"$q")"
    echo "- 根拠：$(jq -r '.source // "（文書にない）"' <<<"$q")"
    echo
    echo "**答え**"
    echo
    jq -r '.output.text' <<<"$generated" | sed 's/^/> /'
    echo
    echo "出典：$(jq -r '[.citations[].retrievedReferences[].location.s3Location.uri | split("/")[-1]] | unique | join(", ") | if . == "" then "なし" else . end' <<<"$generated")"
    echo
    echo "**検索結果**"
    echo
    echo "| 順位 | スコア | 文書 | チャンクの先頭 |"
    echo "|---|---|---|---|"
    jq -r '.retrievalResults | to_entries[] |
      "| \(.key + 1) | \(.value.score * 1000 | round / 1000) | \(.value.location.s3Location.uri | split("/")[-1]) | \(.value.content.text | gsub("[\\n|]"; " ") | .[0:60]) |"' <<<"$retrieved"
    echo
  } >>"$out"
done

echo "wrote $out" >&2
