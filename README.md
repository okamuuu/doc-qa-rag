# doc-qa-rag

社内文書（就業規則など）に質問すると、文書の内容にもとづいて出典つきで答えるチャットアプリです。Amazon Bedrock Knowledge Bases を使った RAG の構成を、実際に動くもので経験するための練習用のプロジェクトです。

![画面の操作：評価の質問を選ぶと、回答と根拠の条が出て、規程の本文がその条へ移動する](frontend/demo.gif)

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
| 今ある文書 | 架空の会社の規程 10 こ：就業規則（正社員）、パートタイマー就業規則、契約社員就業規則、旅費規程、育児・介護休業規程、慶弔見舞金規程、在宅勤務規程、情報セキュリティ規程、賃金規程、出向者取扱規程。一覧と狙いは `experiments/corpus.md` |
| 形式 | Markdown |
| 読み取り（パース） | 指定なし（Bedrock の既定）。テキストとして読む |

### チャンク（文書の分け方）

条（`### 第N条（見出し）`）ごとに 1 チャンクにする。

| 項目 | 値 | 意味 |
|---|---|---|
| 分ける場所 | 手元。`make upload` の前に `infra/scripts/split-articles.sh` が、文書を条ごとのファイル（`賃金規程_第8条.md`）に分けて `infra/build/articles/` に置く | |
| 各チャンクの先頭 | 文書の名前、適用範囲の文、章、条の見出し | チャンクだけで、どの文書の誰向けの条かがわかるようにする |
| Bedrock の分け方 | `NONE` | 1 ファイルを 1 チャンクにする |

チャンクの設定を変えるとデータソースが作り直しになるので、データソースの名前（`docs-article`）に設定を入れている。前の設定は Bedrock の既定（`FIXED_SIZE`、300 トークン、重なり 20%、名前は `docs-fixed-300-20`）で、比較用の結果が `experiments/results/` にある。

### ベクトル

| 項目 | 値 | 意味 |
|---|---|---|
| ベクトル化のモデル（埋め込みモデル） | Amazon Titan Text Embeddings V2（`amazon.titan-embed-text-v2:0`） | 文章をベクトルにする |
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

## セットアップ

必要なもの: Go 1.26 以上、Node.js、jq、AWS CLI（東京リージョン `ap-northeast-1` にデプロイできる認証情報）

```sh
npm --prefix infra install      # CDK
npm --prefix frontend install   # 画面
make deploy                     # 1. スタックをデプロイし、エンドポイントの URL を frontend/.env.local に書く
make upload                     # 2. チャンク作り：規程を条ごとに分けて、文書のバケットに置く
make sync                       # 3. ベクトル化：Knowledge Base にチャンクを保存させる
make web                        # 4. 画面を立ち上げる（http://localhost:5173）
```

- デプロイは `make deploy` で行う。`cdk deploy` を直接動かすと `frontend/.env.local` が書かれず、画面から質問を送れない（`VITE_CHAT_URL is not set` と出る）
- スタックを新しく作ったときは、Knowledge Base が空になっている。2 と 3（索引の作り直し）を終えるまで、どの質問にも「規程には記載がありません」と返る
- `infra/sample-docs/` の規程を変えたときも、2 と 3 を行う。画面の規程の一覧と本文は、同じファイルをビルドのときに取り込むので、画面を立ち上げ直すと変わる
- 片付けるときは `make destroy`

## 開発

```sh
make check   # 整形、go vet、テスト（CI と同じ）
make fmt     # Go のコードを整形する
make help    # コマンドの一覧
```
