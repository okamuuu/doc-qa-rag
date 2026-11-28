.PHONY: help fmt fmt-check vet test check deploy web upload sync experiment retrieval destroy

# go vet and go test fail when backend/ has no packages yet, so skip them until it does
HAS_GO_PACKAGES := $(shell go -C backend list ./... 2>/dev/null)

help: ## コマンドの一覧を表示する
	@grep -E '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  %-10s %s\n", $$1, $$2}'

fmt: ## Go のコードを整形する
	gofmt -w backend

fmt-check: ## Go のコードが整形済みか確かめる
	@test -z "$$(gofmt -l backend)" || (echo "gofmt が必要なファイル:"; gofmt -l backend; exit 1)

vet: ## go vet で怪しい書き方を見つける
ifneq ($(HAS_GO_PACKAGES),)
	go -C backend vet ./...
else
	@echo "go vet: backend/ にまだパッケージがないので飛ばす"
endif

test: ## テストを実行する
ifneq ($(HAS_GO_PACKAGES),)
	go -C backend test ./...
else
	@echo "go test: backend/ にまだパッケージがないので飛ばす"
endif

check: fmt-check vet test ## CI と同じチェックをまとめて行う

deploy: ## スタックをデプロイし、エンドポイントの URL を frontend/.env.local に書く
	npm --prefix infra run cdk -- deploy --require-approval never --outputs-file cdk-outputs.json
	infra/scripts/write-frontend-env.sh infra/cdk-outputs.json

web: ## 手元で画面を立ち上げる（http://localhost:5173）。先に make deploy で URL を書いておく
	npm --prefix frontend run dev

upload: ## チャンク作り：infra/sample-docs を条ごとのチャンクに分け、文書のバケットにそろえる（消したファイルはバケットからも消す）
	npm --prefix infra run upload

sync: ## ベクトル化：文書のバケットのチャンクを Knowledge Base にベクトルにして保存させ、終わるまで待つ（upload と sync の両方で、索引の作り直し）
	npm --prefix infra run sync

experiment: ## experiments/questions.json の質問に RUNS 回（既定 3）答えさせて採点し、結果を experiments/results に書く（PROMPT_FILE=ファイル でプロンプトを変える。既定は experiments/prompts/base.txt。K=数 で回答のモデルに渡すチャンクの数を変える。既定は 5。JUDGE=claude で Claude Code に採点させる。既定は bedrock。MODEL=モデルID で回答のモデルを変える。既定は Haiku 4.5。ORACLE=1 で検索を使わず、根拠の条のチャンクだけを渡す。MATERIAL_FILE=ファイル で検索を使わず、make retrieval MATERIAL=数 が書き出したチャンクを渡す。APPLIES=1 で各チャンクに、その条が当てはまる身分の 1 行を足す。JUDGE_DOCS=material で採点のモデルに、規程の全文ではなく、回答に使うチャンクの条と根拠の条だけを渡す。ROLE_FILTER=数 で MATERIAL_FILE のチャンクから、対象の身分に関係しない条を外し、残りの上から 数 件を渡す）
	LABEL=$(LABEL) RUNS=$(RUNS) K=$(K) JUDGE=$(JUDGE) MODEL=$(MODEL) ORACLE=$(ORACLE) MATERIAL_FILE=$(MATERIAL_FILE) APPLIES=$(APPLIES) JUDGE_DOCS=$(JUDGE_DOCS) ROLE_FILTER=$(ROLE_FILTER) experiments/run.sh $(PROMPT_FILE)

retrieval: ## 回答は作らず検索だけを試し、根拠の条の順位と正解との差を experiments/results に書く（experiment と retrieval は LABEL=名前 で結果のファイル名に名前を足す。DEPTH=数 で調べる深さを変える。既定は 20、全部なら 100。MATERIAL=数 で上位の中身を書き出す。GLOSSARY=1 で用語集の規程の言葉を質問に足してから検索する。LINKS=1 で上位のチャンクに、つながっている条を足す。LINKS_NO_BASIS=1 で applicability.tsv の basis の列の条は足さない。LINKS_MERGE=1 で、足す条を別のチャンクにせず、指した条のチャンクに繋げる）
	LABEL=$(LABEL) DEPTH=$(DEPTH) MATERIAL=$(MATERIAL) GLOSSARY=$(GLOSSARY) LINKS=$(LINKS) LINKS_TOP=$(LINKS_TOP) LINKS_SKIP_NAMED=$(LINKS_SKIP_NAMED) LINKS_NO_BASIS=$(LINKS_NO_BASIS) LINKS_MERGE=$(LINKS_MERGE) experiments/retrieval.sh

# The Lambda that CDK creates for autoDeleteObjects makes its own log group at run time,
# outside the stack, so cdk destroy leaves it behind. Delete it here too.
destroy: ## スタックを消し、残る Lambda のロググループも消す
	npm --prefix infra run cdk -- destroy --force
	aws logs describe-log-groups --region ap-northeast-1 \
	  --log-group-name-prefix "/aws/lambda/DocQaRag-CustomS3AutoDeleteObjects" \
	  --query "logGroups[].logGroupName" --output text \
	| tr '\t' '\n' \
	| xargs -I {} aws logs delete-log-group --region ap-northeast-1 --log-group-name {}
