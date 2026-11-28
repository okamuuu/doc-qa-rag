package main

import (
	"bufio"
	"context"
	"encoding/json"
	"os"
	"testing"

	"github.com/aws/aws-sdk-go-v2/config"
	"github.com/aws/aws-sdk-go-v2/service/bedrockagentruntime"
)

const (
	repoRoot = "../../../"
	// The 48 answers measured on 2026-11-28 (Bedrock, quote-first-rank.txt): the material each
	// question was given, written by retrieval.sh and run.sh.
	measuredAnswers = repoRoot + "experiments/results/2026-11-28-docs-article-glossary-links-top10-applies-prompt-quote-first-rank-bedrock/answers.jsonl"
)

// The embedded files must be the ones the experiment scripts read.
func TestEmbeddedDataMatchesExperiments(t *testing.T) {
	tests := map[string]struct{ embedded, original string }{
		"glossary":      {glossaryTSV, "experiments/glossary.tsv"},
		"applicability": {applicabilityTSV, "infra/scripts/applicability.tsv"},
		"prompt":        {promptTemplate, "experiments/prompts/quote-first-rank.txt"},
	}
	for name, tt := range tests {
		t.Run(name, func(t *testing.T) {
			b, err := os.ReadFile(repoRoot + tt.original)
			if err != nil {
				t.Fatal(err)
			}
			if string(b) != tt.embedded {
				t.Errorf("backend/cmd/chat/data copy differs from %s; copy it again", tt.original)
			}
		})
	}
}

// The role read from the question's words must be the target role of every question
// (questions.json "role"), since the Lambda has no other way to know it.
func TestRoleOfMatchesQuestions(t *testing.T) {
	b, err := os.ReadFile(repoRoot + "experiments/questions.json")
	if err != nil {
		t.Fatal(err)
	}
	var questions []struct{ ID, Question, Role string }
	if err := json.Unmarshal(b, &questions); err != nil {
		t.Fatal(err)
	}
	for _, q := range questions {
		role := roleOf(q.Question)
		if role == "" {
			role = defaultRole
		}
		if role != q.Role {
			t.Errorf("%s: role from the question = %q, questions.json says %q", q.ID, role, q.Role)
		}
	}
}

func TestExpandQuery(t *testing.T) {
	tests := map[string]string{
		"パートが残業したら時給は上がる？":        "パートが残業したら時給は上がる？ 時間外勤務手当",
		"ChatGPTに仕事の資料を貼り付けてもいい？": "ChatGPTに仕事の資料を貼り付けてもいい？ 生成AI",
		"副業してもいい？":                "副業してもいい？",
	}
	for q, want := range tests {
		if got := expandQuery(q); got != want {
			t.Errorf("expandQuery(%q) = %q, want %q", q, got, want)
		}
	}
}

type measuredLine struct {
	ID        string
	Question  string
	Retrieved []struct{ File, Text string }
}

// With KNOWLEDGE_BASE_ID set (and AWS credentials), retrieves every measured question from the
// real knowledge base and checks that the material is the one the experiment scripts built:
// the same articles, in the same order, with the same text.
func TestMaterialMatchesMeasured(t *testing.T) {
	kb := os.Getenv("KNOWLEDGE_BASE_ID")
	if kb == "" {
		t.Skip("KNOWLEDGE_BASE_ID is not set")
	}
	cfg, err := config.LoadDefaultConfig(context.Background(), config.WithRegion("ap-northeast-1"))
	if err != nil {
		t.Fatal(err)
	}
	h := &handler{retriever: bedrockagentruntime.NewFromConfig(cfg), knowledgeBaseID: kb}

	f, err := os.Open(measuredAnswers)
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	scanner := bufio.NewScanner(f)
	scanner.Buffer(nil, 1<<24)
	questions := 0
	for scanner.Scan() {
		var want measuredLine
		if err := json.Unmarshal(scanner.Bytes(), &want); err != nil {
			t.Fatal(err)
		}
		questions++
		got, err := h.material(context.Background(), want.Question, roleOf(want.Question))
		if err != nil {
			t.Fatalf("%s: %v", want.ID, err)
		}
		if len(got) != len(want.Retrieved) {
			t.Errorf("%s: %d chunks, want %d", want.ID, len(got), len(want.Retrieved))
			continue
		}
		for i, w := range want.Retrieved {
			if got[i].File != w.File {
				t.Errorf("%s: rank %d is %s, want %s", want.ID, i+1, got[i].File, w.File)
			} else if got[i].Text != w.Text {
				t.Errorf("%s: rank %d (%s) has a different text:\n%s\nwant:\n%s", want.ID, i+1, w.File, got[i].Text, w.Text)
			}
		}
	}
	if err := scanner.Err(); err != nil {
		t.Fatal(err)
	}
	if questions != 48 {
		t.Errorf("checked %d questions, want 48", questions)
	}
}
