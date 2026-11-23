# doc-qa-rag

社内文書（就業規則など）に質問すると、文書の内容にもとづいて出典つきで答えるチャットアプリです。Amazon Bedrock Knowledge Bases を使った RAG の構成を、実際に動くもので経験するための練習用のプロジェクトです。

- 要件定義書: [社内文書 Q&A アプリ 要件定義書](https://claude.ai/artifact/8XPXByGCYBwvobVJYxi5PC)
- 構成: React（`frontend/`）、Go の Lambda（`backend/`）、AWS CDK（`infra/`）。検索と回答生成は Bedrock Knowledge Bases、ベクトルストアは S3 Vectors

## 開発

必要なもの: Go 1.24 以上

```sh
make check   # 整形、go vet、テスト（CI と同じ）
make fmt     # Go のコードを整形する
make help    # コマンドの一覧
```
