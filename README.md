# doc-qa-rag

社内文書（就業規則など）に質問すると、文書の内容にもとづいて出典つきで答えるチャットアプリです。Amazon Bedrock Knowledge Bases を使った RAG の構成を、実際に動くもので経験するための練習用のプロジェクトです。

- 構成: React（`frontend/`）、Go の Lambda（`backend/`）、AWS CDK（`infra/`）。検索と回答生成は Bedrock Knowledge Bases、ベクトルストアは S3 Vectors

## RAG の設定

どんな文書を、どんな条件でベクトルにし、どう探して答えるかをまとめる。値はすべて `infra/lib/doc-qa-rag-stack.ts` と `backend/cmd/chat/handler.go` から取っている。

### 流れ

```
文書（S3） ─同期→ チャンクに分ける ─→ Titan V2 でベクトルにする ─→ S3 Vectors に保存
質問 ─→ Titan V2 でベクトルにする ─→ 近いチャンクを探す ─→ Haiku 4.5 が答えを書く ─→ 答え + 出典
```

### 文書

| 項目 | 内容 |
|---|---|
| 置き場所 | `infra/sample-docs/`。`make upload` で文書の S3 バケットと同じ中身にする |
| 今ある文書 | 架空の会社の規程 7 つ：就業規則（正社員）、パートタイマー就業規則、契約社員就業規則、旅費規程、育児・介護休業規程、慶弔見舞金規程、在宅勤務規程。一覧と狙いは `experiments/corpus.md` |
| 形式 | Markdown |
| 読み取り（パース） | 指定なし（Bedrock の既定）。テキストとして読む |

### チャンク（文書の分け方）

| 項目 | 値 | 意味 |
|---|---|---|
| 分け方 | `FIXED_SIZE` | 決まった大きさで分ける。文の途中では切らない |
| 大きさ | 300 トークン | 1 チャンクの上限 |
| 重なり | 20% | となりのチャンクと重ねる割合。切れ目にまたがる内容を拾うため |

この値は Bedrock の既定と同じだが、見えるようにコードに書いている。変えるとデータソースが作り直しになるので、データソースの名前（`docs-fixed-300-20`）に設定を入れている。

### ベクトル

| 項目 | 値 | 意味 |
|---|---|---|
| 埋め込みモデル | Amazon Titan Text Embeddings V2（`amazon.titan-embed-text-v2:0`） | 文章をベクトルにする |
| 次元数 | 512 | 1 件のベクトルの数字の個数。Titan V2 は 256、512、1024 から選べる |
| 数字の形式 | float32 | |
| 保存先 | S3 Vectors のインデックス | |
| 近さの測り方 | cosine | ベクトルの向きで比べる |
| 絞り込みに使わないメタデータ | `AMAZON_BEDROCK_TEXT`（チャンクの本文）、`AMAZON_BEDROCK_METADATA`（出典など） | 絞り込み用メタデータのサイズ上限に数えないため |

次元数、近さの測り方、絞り込みに使わないメタデータは、インデックスを作ったあとには変えられない。

### 検索と回答

| 項目 | 値 |
|---|---|
| 呼び出し | `RetrieveAndGenerate` を 1 回（`backend/cmd/chat/handler.go`） |
| 返すチャンクの数 | 指定なし（Bedrock の既定） |
| 回答生成のモデル | Claude Haiku 4.5。推論プロファイル `jp.anthropic.claude-haiku-4-5-20251001-v1:0` で呼び、東京か大阪で処理する |
| プロンプト | 指定なし（Bedrock の既定） |
| 出典 | 答えのもとになったチャンクの S3 の URI から、ファイル名を重複なしで返す |

## 開発

必要なもの: Go 1.26 以上

```sh
make check   # 整形、go vet、テスト（CI と同じ）
make fmt     # Go のコードを整形する
make help    # コマンドの一覧
```
