.PHONY: help fmt fmt-check vet test check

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
