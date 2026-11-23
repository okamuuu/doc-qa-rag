package main

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"strings"
	"testing"

	"github.com/aws/aws-lambda-go/events"
	"github.com/aws/aws-sdk-go-v2/aws"
	"github.com/aws/aws-sdk-go-v2/service/bedrockagentruntime"
	"github.com/aws/aws-sdk-go-v2/service/bedrockagentruntime/types"
)

type fakeClient struct {
	out *bedrockagentruntime.RetrieveAndGenerateOutput
	err error
	got *bedrockagentruntime.RetrieveAndGenerateInput
}

func (f *fakeClient) RetrieveAndGenerate(_ context.Context, in *bedrockagentruntime.RetrieveAndGenerateInput, _ ...func(*bedrockagentruntime.Options)) (*bedrockagentruntime.RetrieveAndGenerateOutput, error) {
	f.got = in
	return f.out, f.err
}

func ref(uri string) types.RetrievedReference {
	return types.RetrievedReference{
		Location: &types.RetrievalResultLocation{S3Location: &types.RetrievalResultS3Location{Uri: aws.String(uri)}},
	}
}

func TestHandleReturnsAnswerAndUniqueCitations(t *testing.T) {
	fake := &fakeClient{out: &bedrockagentruntime.RetrieveAndGenerateOutput{
		Output: &types.RetrieveAndGenerateOutput{Text: aws.String("3営業日前までに申請します。")},
		Citations: []types.Citation{
			{RetrievedReferences: []types.RetrievedReference{ref("s3://docs/就業規則.md"), ref("s3://docs/就業規則.md")}},
			{RetrievedReferences: []types.RetrievedReference{ref("s3://docs/経費規程.md")}},
		},
	}}
	h := &handler{client: fake, knowledgeBaseID: "KB1", modelARN: "arn:model"}

	res, err := h.handle(context.Background(), events.APIGatewayV2HTTPRequest{Body: `{"message":" 有給の申請方法は？ "}`})
	if err != nil {
		t.Fatal(err)
	}
	if res.StatusCode != http.StatusOK {
		t.Fatalf("status = %d, body = %s", res.StatusCode, res.Body)
	}

	var got chatResponse
	if err := json.Unmarshal([]byte(res.Body), &got); err != nil {
		t.Fatal(err)
	}
	if got.Answer != "3営業日前までに申請します。" {
		t.Errorf("answer = %q", got.Answer)
	}
	want := []citation{
		{FileName: "就業規則.md", S3URI: "s3://docs/就業規則.md"},
		{FileName: "経費規程.md", S3URI: "s3://docs/経費規程.md"},
	}
	if len(got.Citations) != len(want) {
		t.Fatalf("citations = %+v", got.Citations)
	}
	for i := range want {
		if got.Citations[i] != want[i] {
			t.Errorf("citations[%d] = %+v, want %+v", i, got.Citations[i], want[i])
		}
	}

	if q := aws.ToString(fake.got.Input.Text); q != "有給の申請方法は？" {
		t.Errorf("query sent = %q, want trimmed message", q)
	}
	kb := fake.got.RetrieveAndGenerateConfiguration.KnowledgeBaseConfiguration
	if aws.ToString(kb.KnowledgeBaseId) != "KB1" || aws.ToString(kb.ModelArn) != "arn:model" {
		t.Errorf("knowledge base config = %+v", kb)
	}
}

func TestHandleRejectsBadInput(t *testing.T) {
	tests := map[string]string{
		"not JSON":      `hello`,
		"empty message": `{"message":"   "}`,
		"too long":      `{"message":"` + strings.Repeat("あ", maxMessageLength+1) + `"}`,
	}
	for name, body := range tests {
		t.Run(name, func(t *testing.T) {
			fake := &fakeClient{}
			h := &handler{client: fake}
			res, _ := h.handle(context.Background(), events.APIGatewayV2HTTPRequest{Body: body})
			if res.StatusCode != http.StatusBadRequest {
				t.Errorf("status = %d, want 400", res.StatusCode)
			}
			if fake.got != nil {
				t.Error("Bedrock should not be called for bad input")
			}
		})
	}
}

func TestHandleReturns500WhenBedrockFails(t *testing.T) {
	h := &handler{client: &fakeClient{err: errors.New("boom")}}
	res, _ := h.handle(context.Background(), events.APIGatewayV2HTTPRequest{Body: `{"message":"hi"}`})
	if res.StatusCode != http.StatusInternalServerError {
		t.Errorf("status = %d, want 500", res.StatusCode)
	}
	if strings.Contains(res.Body, "boom") {
		t.Error("internal error details should not leak to the client")
	}
}
