package main

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"log"
	"net/http"
	"path"
	"strings"
	"unicode/utf8"

	"github.com/aws/aws-lambda-go/events"
	"github.com/aws/aws-sdk-go-v2/aws"
	"github.com/aws/aws-sdk-go-v2/service/bedrockagentruntime"
	agenttypes "github.com/aws/aws-sdk-go-v2/service/bedrockagentruntime/types"
	"github.com/aws/aws-sdk-go-v2/service/bedrockruntime"
	runtimetypes "github.com/aws/aws-sdk-go-v2/service/bedrockruntime/types"
)

const (
	maxMessageLength = 1000
	maxAnswerTokens  = 1024
)

// retriever and converser are the parts of the Bedrock clients the handler uses, so tests can
// fake them.
type retriever interface {
	Retrieve(ctx context.Context, in *bedrockagentruntime.RetrieveInput, optFns ...func(*bedrockagentruntime.Options)) (*bedrockagentruntime.RetrieveOutput, error)
}

type converser interface {
	Converse(ctx context.Context, in *bedrockruntime.ConverseInput, optFns ...func(*bedrockruntime.Options)) (*bedrockruntime.ConverseOutput, error)
}

type handler struct {
	retriever       retriever
	converser       converser
	knowledgeBaseID string
	modelARN        string
}

// chatRequest is the body of POST /chat. Role is the employee type the answer is for. Without
// it, the type is read from the words of the message; when none is named there, the response
// asks for it (needsRole).
type chatRequest struct {
	Message string `json:"message"`
	Role    string `json:"role"`
}

type citation struct {
	FileName string `json:"fileName"`
	S3URI    string `json:"s3Uri"`
}

// chatResponse is the answer, or, when NeedsRole is true, a request to send the same message
// again with "role" set to one of Roles.
type chatResponse struct {
	Answer    string     `json:"answer"`
	Role      string     `json:"role"`
	Citations []citation `json:"citations"`
	NeedsRole bool       `json:"needsRole"`
	Roles     []string   `json:"roles,omitempty"`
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
	if in.Role != "" && !validRole(in.Role) {
		return jsonResponse(http.StatusBadRequest, errorResponse{Error: "role must be one of 正社員, 契約社員, パートタイマー, 出向者"}), nil
	}

	// The target role is the one in the request, or else the one named in the message. When
	// neither names one, ask the user to choose instead of answering for an assumed role.
	role := in.Role
	if role == "" {
		role = roleOf(message)
	}
	if role == "" {
		return jsonResponse(http.StatusOK, chatResponse{NeedsRole: true, Roles: roles, Citations: []citation{}}), nil
	}

	material, err := h.material(ctx, message, role)
	if err != nil {
		log.Printf("Retrieve failed: %v", err)
		return jsonResponse(http.StatusInternalServerError, errorResponse{Error: "failed to generate an answer"}), nil
	}
	answer, err := h.answer(ctx, message, buildSystem(material, role))
	if err != nil {
		log.Printf("Converse failed: %v", err)
		return jsonResponse(http.StatusInternalServerError, errorResponse{Error: "failed to generate an answer"}), nil
	}

	citations := []citation{}
	for _, c := range citedChunks(material, answer) {
		citations = append(citations, citation{FileName: c.File, S3URI: c.URI})
	}
	return jsonResponse(http.StatusOK, chatResponse{Answer: answer, Role: role, Citations: citations}), nil
}

// material retrieves with the expanded query and returns the chunks for the answer model.
func (h *handler) material(ctx context.Context, question, namedRole string) ([]chunk, error) {
	out, err := h.retriever.Retrieve(ctx, &bedrockagentruntime.RetrieveInput{
		KnowledgeBaseId: aws.String(h.knowledgeBaseID),
		RetrievalQuery:  &agenttypes.KnowledgeBaseQuery{Text: aws.String(expandQuery(question))},
		RetrievalConfiguration: &agenttypes.KnowledgeBaseRetrievalConfiguration{
			VectorSearchConfiguration: &agenttypes.KnowledgeBaseVectorSearchConfiguration{
				NumberOfResults: aws.Int32(retrieveDepth),
			},
		},
	})
	if err != nil {
		return nil, err
	}
	results := make([]chunk, 0, len(out.RetrievalResults))
	for _, r := range out.RetrievalResults {
		if r.Content == nil || r.Location == nil || r.Location.S3Location == nil {
			continue
		}
		uri := aws.ToString(r.Location.S3Location.Uri)
		results = append(results, chunk{File: path.Base(uri), URI: uri, Text: aws.ToString(r.Content.Text), Score: aws.ToFloat64(r.Score)})
	}
	return buildMaterial(results, namedRole), nil
}

// answer asks the answer model, at temperature 0, with the material in the system prompt.
func (h *handler) answer(ctx context.Context, question, system string) (string, error) {
	out, err := h.converser.Converse(ctx, &bedrockruntime.ConverseInput{
		ModelId: aws.String(h.modelARN),
		System:  []runtimetypes.SystemContentBlock{&runtimetypes.SystemContentBlockMemberText{Value: system}},
		Messages: []runtimetypes.Message{{
			Role:    runtimetypes.ConversationRoleUser,
			Content: []runtimetypes.ContentBlock{&runtimetypes.ContentBlockMemberText{Value: question}},
		}},
		InferenceConfig: &runtimetypes.InferenceConfiguration{
			Temperature: aws.Float32(0),
			MaxTokens:   aws.Int32(maxAnswerTokens),
		},
	})
	if err != nil {
		return "", err
	}
	msg, ok := out.Output.(*runtimetypes.ConverseOutputMemberMessage)
	if !ok {
		return "", errors.New("converse output has no message")
	}
	for _, block := range msg.Value.Content {
		if text, ok := block.(*runtimetypes.ContentBlockMemberText); ok {
			return text.Value, nil
		}
	}
	return "", errors.New("converse output has no text")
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
