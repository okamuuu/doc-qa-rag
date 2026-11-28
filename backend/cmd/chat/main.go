// Command chat is the Lambda behind POST /chat.
// It retrieves articles from the Bedrock knowledge base, adds the linked articles, and has the
// answer model answer from them (see pipeline.go).
package main

import (
	"context"
	"log"
	"os"

	"github.com/aws/aws-lambda-go/lambda"
	"github.com/aws/aws-sdk-go-v2/config"
	"github.com/aws/aws-sdk-go-v2/service/bedrockagentruntime"
	"github.com/aws/aws-sdk-go-v2/service/bedrockruntime"
)

func main() {
	kbID := mustEnv("KNOWLEDGE_BASE_ID")
	modelARN := mustEnv("MODEL_ARN")

	cfg, err := config.LoadDefaultConfig(context.Background())
	if err != nil {
		log.Fatalf("load AWS config: %v", err)
	}

	h := &handler{
		retriever:       bedrockagentruntime.NewFromConfig(cfg),
		converser:       bedrockruntime.NewFromConfig(cfg),
		knowledgeBaseID: kbID,
		modelARN:        modelARN,
	}
	lambda.Start(h.handle)
}

func mustEnv(key string) string {
	v := os.Getenv(key)
	if v == "" {
		log.Fatalf("environment variable %s is required", key)
	}
	return v
}
