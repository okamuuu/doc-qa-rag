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
	agenttypes "github.com/aws/aws-sdk-go-v2/service/bedrockagentruntime/types"
	"github.com/aws/aws-sdk-go-v2/service/bedrockruntime"
	runtimetypes "github.com/aws/aws-sdk-go-v2/service/bedrockruntime/types"
)

type fakeRetriever struct {
	out *bedrockagentruntime.RetrieveOutput
	err error
	got *bedrockagentruntime.RetrieveInput
}

func (f *fakeRetriever) Retrieve(_ context.Context, in *bedrockagentruntime.RetrieveInput, _ ...func(*bedrockagentruntime.Options)) (*bedrockagentruntime.RetrieveOutput, error) {
	f.got = in
	return f.out, f.err
}

type fakeConverser struct {
	answer string
	err    error
	got    *bedrockruntime.ConverseInput
}

func (f *fakeConverser) Converse(_ context.Context, in *bedrockruntime.ConverseInput, _ ...func(*bedrockruntime.Options)) (*bedrockruntime.ConverseOutput, error) {
	f.got = in
	if f.err != nil {
		return nil, f.err
	}
	return &bedrockruntime.ConverseOutput{Output: &runtimetypes.ConverseOutputMemberMessage{Value: runtimetypes.Message{
		Role:    runtimetypes.ConversationRoleAssistant,
		Content: []runtimetypes.ContentBlock{&runtimetypes.ContentBlockMemberText{Value: f.answer}},
	}}}, nil
}

func result(file, text string) agenttypes.KnowledgeBaseRetrievalResult {
	return agenttypes.KnowledgeBaseRetrievalResult{
		Content:  &agenttypes.RetrievalResultContent{Text: aws.String(text)},
		Location: &agenttypes.RetrievalResultLocation{S3Location: &agenttypes.RetrievalResultS3Location{Uri: aws.String("s3://docs/" + file)}},
		Score:    aws.Float64(0.5),
	}
}

func TestHandleRetrievesThenAnswers(t *testing.T) {
	r := &fakeRetriever{out: &bedrockagentruntime.RetrieveOutput{RetrievalResults: []agenttypes.KnowledgeBaseRetrievalResult{
		result("就業規則_第8条.md", "# 就業規則\n### 第8条（経費精算）\n支払った日から30日以内に申請する。"),
		result("旅費規程_第6条.md", "# 旅費規程\n### 第6条（交通機関）\n新幹線は、普通車指定席を使う。"),
		result("旅費規程_第3条.md", "# 旅費規程\n### 第3条\n三"),
		result("旅費規程_第4条.md", "# 旅費規程\n### 第4条\n四"),
		result("旅費規程_第5条.md", "# 旅費規程\n### 第5条\n五"),
		// Below the top 5: added only because it is the basis of the first result for a part-timer.
		result("パートタイマー就業規則_第2条.md", "# パートタイマー就業規則\n### 第2条（適用範囲）\n定めがないことは就業規則による。"),
	}}}
	c := &fakeConverser{answer: "「支払った日から30日以内に申請する。」（就業規則 第8条 1項）"}
	h := &handler{retriever: r, converser: c, knowledgeBaseID: "KB1", modelARN: "arn:model"}

	res, err := h.handle(context.Background(), events.APIGatewayV2HTTPRequest{Body: `{"message":" パートの経費精算の期限は？ "}`})
	if err != nil {
		t.Fatal(err)
	}
	if res.StatusCode != http.StatusOK {
		t.Fatalf("status = %d, body = %s", res.StatusCode, res.Body)
	}

	if aws.ToString(r.got.KnowledgeBaseId) != "KB1" {
		t.Errorf("knowledge base = %q", aws.ToString(r.got.KnowledgeBaseId))
	}
	if q := aws.ToString(r.got.RetrievalQuery.Text); q != "パートの経費精算の期限は？" {
		t.Errorf("query = %q, want the trimmed message (no glossary word in it)", q)
	}
	if n := aws.ToInt32(r.got.RetrievalConfiguration.VectorSearchConfiguration.NumberOfResults); n != retrieveDepth {
		t.Errorf("number of results = %d, want %d", n, retrieveDepth)
	}

	if aws.ToString(c.got.ModelId) != "arn:model" {
		t.Errorf("model = %q", aws.ToString(c.got.ModelId))
	}
	if temp := aws.ToFloat32(c.got.InferenceConfig.Temperature); temp != 0 {
		t.Errorf("temperature = %v, want 0", temp)
	}
	system := c.got.System[0].(*runtimetypes.SystemContentBlockMemberText).Value
	for _, want := range []string{
		"対象の身分：パートタイマー\n",
		// The basis article (third result) moves up, right after the article it makes apply.
		"<検索結果 2>\n# パートタイマー就業規則\nこの条が当てはまる身分：パートタイマー（アルバイトを含む）（パートタイマー就業規則 第2条）\n### 第2条（適用範囲）",
		"<検索結果 3>\n# 旅費規程\n",
	} {
		if !strings.Contains(system, want) {
			t.Errorf("system prompt does not contain %q:\n%s", want, system)
		}
	}
	if strings.Contains(system, "$") {
		t.Errorf("system prompt still has a placeholder:\n%s", system)
	}
	if q := c.got.Messages[0].Content[0].(*runtimetypes.ContentBlockMemberText).Value; q != "パートの経費精算の期限は？" {
		t.Errorf("user message = %q", q)
	}

	var got chatResponse
	if err := json.Unmarshal([]byte(res.Body), &got); err != nil {
		t.Fatal(err)
	}
	if got.Answer != c.answer || got.Role != "パートタイマー" {
		t.Errorf("response = %+v", got)
	}
	want := []citation{{FileName: "就業規則_第8条.md", S3URI: "s3://docs/就業規則_第8条.md"}}
	if len(got.Citations) != 1 || got.Citations[0] != want[0] {
		t.Errorf("citations = %+v, want %+v", got.Citations, want)
	}
}

func TestHandleUsesRoleFromRequest(t *testing.T) {
	r := &fakeRetriever{out: &bedrockagentruntime.RetrieveOutput{}}
	c := &fakeConverser{answer: "規程には記載がありません。"}
	h := &handler{retriever: r, converser: c}

	res, _ := h.handle(context.Background(), events.APIGatewayV2HTTPRequest{Body: `{"message":"有給は何日？","role":"契約社員"}`})
	if res.StatusCode != http.StatusOK {
		t.Fatalf("status = %d, body = %s", res.StatusCode, res.Body)
	}
	if q := aws.ToString(r.got.RetrievalQuery.Text); q != "有給は何日？ 年次有給休暇" {
		t.Errorf("query = %q, want the glossary term added", q)
	}
	system := c.got.System[0].(*runtimetypes.SystemContentBlockMemberText).Value
	if !strings.Contains(system, "対象の身分：契約社員\n") {
		t.Errorf("system prompt does not name the role from the request:\n%s", system)
	}
}

func TestHandleAsksForRoleWhenNoneIsNamed(t *testing.T) {
	r := &fakeRetriever{}
	h := &handler{retriever: r, converser: &fakeConverser{}}

	res, _ := h.handle(context.Background(), events.APIGatewayV2HTTPRequest{Body: `{"message":"有給は何日？"}`})
	if res.StatusCode != http.StatusOK {
		t.Fatalf("status = %d, body = %s", res.StatusCode, res.Body)
	}
	var got chatResponse
	if err := json.Unmarshal([]byte(res.Body), &got); err != nil {
		t.Fatal(err)
	}
	if !got.NeedsRole || len(got.Roles) != 4 || got.Answer != "" {
		t.Errorf("response = %+v, want needsRole with the 4 roles and no answer", got)
	}
	if r.got != nil {
		t.Error("Bedrock should not be called before the role is known")
	}
}

func TestHandleRejectsBadInput(t *testing.T) {
	tests := map[string]string{
		"not JSON":      `hello`,
		"empty message": `{"message":"   "}`,
		"too long":      `{"message":"` + strings.Repeat("あ", maxMessageLength+1) + `"}`,
		"unknown role":  `{"message":"hi","role":"役員"}`,
	}
	for name, body := range tests {
		t.Run(name, func(t *testing.T) {
			r := &fakeRetriever{}
			h := &handler{retriever: r, converser: &fakeConverser{}}
			res, _ := h.handle(context.Background(), events.APIGatewayV2HTTPRequest{Body: body})
			if res.StatusCode != http.StatusBadRequest {
				t.Errorf("status = %d, want 400", res.StatusCode)
			}
			if r.got != nil {
				t.Error("Bedrock should not be called for bad input")
			}
		})
	}
}

func TestHandleReturns500WhenBedrockFails(t *testing.T) {
	tests := map[string]*handler{
		"retrieve": {retriever: &fakeRetriever{err: errors.New("boom")}, converser: &fakeConverser{}},
		"converse": {retriever: &fakeRetriever{out: &bedrockagentruntime.RetrieveOutput{}}, converser: &fakeConverser{err: errors.New("boom")}},
	}
	for name, h := range tests {
		t.Run(name, func(t *testing.T) {
			res, _ := h.handle(context.Background(), events.APIGatewayV2HTTPRequest{Body: `{"message":"hi","role":"正社員"}`})
			if res.StatusCode != http.StatusInternalServerError {
				t.Errorf("status = %d, want 500", res.StatusCode)
			}
			if strings.Contains(res.Body, "boom") {
				t.Error("internal error details should not leak to the client")
			}
		})
	}
}
