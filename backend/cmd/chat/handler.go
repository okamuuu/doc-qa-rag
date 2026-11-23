package main

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"log"
	"net/http"
	"path"
	"strings"
	"unicode/utf8"

	"github.com/aws/aws-lambda-go/events"
	"github.com/aws/aws-sdk-go-v2/aws"
	"github.com/aws/aws-sdk-go-v2/service/bedrockagentruntime"
	"github.com/aws/aws-sdk-go-v2/service/bedrockagentruntime/types"
)

const maxMessageLength = 1000

// retrieveAndGenerator is the part of the Bedrock client the handler uses, so tests can fake it.
type retrieveAndGenerator interface {
	RetrieveAndGenerate(ctx context.Context, in *bedrockagentruntime.RetrieveAndGenerateInput, optFns ...func(*bedrockagentruntime.Options)) (*bedrockagentruntime.RetrieveAndGenerateOutput, error)
}

type handler struct {
	client          retrieveAndGenerator
	knowledgeBaseID string
	modelARN        string
}

type chatRequest struct {
	Message string `json:"message"`
}

type citation struct {
	FileName string `json:"fileName"`
	S3URI    string `json:"s3Uri"`
}

type chatResponse struct {
	Answer    string     `json:"answer"`
	Citations []citation `json:"citations"`
}

type errorResponse struct {
	Error string `json:"error"`
}

func (h *handler) handle(ctx context.Context, req events.APIGatewayV2HTTPRequest) (events.APIGatewayV2HTTPResponse, error) {
	body := req.Body
	if req.IsBase64Encoded {
		decoded, err := base64.StdEncoding.DecodeString(body)
		if err != nil {
			return jsonResponse(http.StatusBadRequest, errorResponse{Error: "body is not valid base64"}), nil
		}
		body = string(decoded)
	}

	var in chatRequest
	if err := json.Unmarshal([]byte(body), &in); err != nil {
		return jsonResponse(http.StatusBadRequest, errorResponse{Error: "body must be JSON like {\"message\": \"...\"}"}), nil
	}
	message := strings.TrimSpace(in.Message)
	if message == "" {
		return jsonResponse(http.StatusBadRequest, errorResponse{Error: "message is required"}), nil
	}
	if utf8.RuneCountInString(message) > maxMessageLength {
		return jsonResponse(http.StatusBadRequest, errorResponse{Error: "message must be at most 1000 characters"}), nil
	}

	out, err := h.client.RetrieveAndGenerate(ctx, &bedrockagentruntime.RetrieveAndGenerateInput{
		Input: &types.RetrieveAndGenerateInput{Text: aws.String(message)},
		RetrieveAndGenerateConfiguration: &types.RetrieveAndGenerateConfiguration{
			Type: types.RetrieveAndGenerateTypeKnowledgeBase,
			KnowledgeBaseConfiguration: &types.KnowledgeBaseRetrieveAndGenerateConfiguration{
				KnowledgeBaseId: aws.String(h.knowledgeBaseID),
				ModelArn:        aws.String(h.modelARN),
			},
		},
	})
	if err != nil {
		log.Printf("RetrieveAndGenerate failed: %v", err)
		return jsonResponse(http.StatusInternalServerError, errorResponse{Error: "failed to generate an answer"}), nil
	}

	answer := ""
	if out.Output != nil {
		answer = aws.ToString(out.Output.Text)
	}
	return jsonResponse(http.StatusOK, chatResponse{Answer: answer, Citations: extractCitations(out.Citations)}), nil
}

// extractCitations returns each source file once, in the order it first appears.
func extractCitations(cs []types.Citation) []citation {
	result := []citation{}
	seen := map[string]bool{}
	for _, c := range cs {
		for _, ref := range c.RetrievedReferences {
			if ref.Location == nil || ref.Location.S3Location == nil {
				continue
			}
			uri := aws.ToString(ref.Location.S3Location.Uri)
			if uri == "" || seen[uri] {
				continue
			}
			seen[uri] = true
			result = append(result, citation{FileName: path.Base(uri), S3URI: uri})
		}
	}
	return result
}

func jsonResponse(status int, v any) events.APIGatewayV2HTTPResponse {
	b, err := json.Marshal(v)
	if err != nil {
		status = http.StatusInternalServerError
		b = []byte(`{"error":"failed to encode response"}`)
	}
	return events.APIGatewayV2HTTPResponse{
		StatusCode: status,
		Headers:    map[string]string{"Content-Type": "application/json; charset=utf-8"},
		Body:       string(b),
	}
}
