#!/usr/bin/env bash
# Start a knowledge base ingestion job, wait for it to finish, and print its statistics.
set -euo pipefail

region=ap-northeast-1
stack=DocQaRag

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

job=$(aws bedrock-agent start-ingestion-job --knowledge-base-id "$kb" --data-source-id "$ds" \
  --region "$region" --query ingestionJob.ingestionJobId --output text)
echo "ingestion job $job started"

while true; do
  status=$(aws bedrock-agent get-ingestion-job --knowledge-base-id "$kb" --data-source-id "$ds" \
    --ingestion-job-id "$job" --region "$region" --query ingestionJob.status --output text)
  case "$status" in
    COMPLETE | FAILED | STOPPED) break ;;
  esac
  sleep 5
done

aws bedrock-agent get-ingestion-job --knowledge-base-id "$kb" --data-source-id "$ds" \
  --ingestion-job-id "$job" --region "$region" \
  --query "ingestionJob.{status:status,statistics:statistics,failureReasons:failureReasons}"

[ "$status" = COMPLETE ]
