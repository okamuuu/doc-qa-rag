# 2026-11-26 docs-article 検索だけの評価

正解は根拠の条（questions.json の `source`）。そのファイルのチャンクで、条の見出し「第N条（」を含むものを正解とみなす。答えが文書にない質問は数えない。

## 0. 根拠の条が全部そろうまでに要る件数

質問ごとに、根拠の条が全部見つかるまでに、検索で上から何件取る必要があるか。すべての質問で全部そろうのに要る件数は、その最大。

すべての質問で全部そろうのに要る件数：**7**（調べた深さ 100 件）

| 質問 | 要る件数 |
|---|---|
| exception-ikukyu-new-hire | 7 |
| cross-remote-pc-takeout | 7 |

## 1. 上位 k 件に正解が入る割合

「どれか 1 つ」は、根拠の条のどれか 1 つが入った質問。「全部」は、根拠の条がすべて入った質問（根拠が 1 つの質問では同じ）。

| k | どれか 1 つ | 全部 |
|---|---|---|
| 1 | 36 / 44（82%） | - |
| 5 | 43 / 44（98%） | 42 / 44（95%） |
| 10 | 44 / 44（100%） | 44 / 44（100%） |
| 100 | 44 / 44（100%） | 44 / 44（100%） |

## 2. 5 件がチャンク全体に占める割合

チャンクの数：91（5 件は 5% 以下）

## 3. 似ている度合い（スコア）の広がり

| 値 | 最小 | 中央値 | 最大 |
|---|---|---|---|
| 1 位の似ている度合い | 0.611 | 0.732 | 0.85 |
| 正解との差（正解の最高 − 不正解の最高） | -0.085 | 0.03 | 0.157 |

正解との差がプラスなら正解が 1 位。マイナスが大きいほど、不正解に大きく負けている。

## 4. 失敗のしかた（根拠の条のどれかが 5 位より下の質問）

| 質問 | 種類 | 正解 | 条ごとの順位 | 1〜3 位の文書 |
|---|---|---|---|---|
| exception-ikukyu-new-hire | 例外を知りたい | 育児・介護休業規程.md 第2条 | 7 | 育児・介護休業規程_第3条.md「# 株式会社サンプル 育児・介護休業規程 適用範囲：この規程は、正社員、契約社員」<br>育児・介護休業規程_第4条.md「# 株式会社サンプル 育児・介護休業規程 適用範囲：この規程は、正社員、契約社員」<br>育児・介護休業規程_第5条.md「# 株式会社サンプル 育児・介護休業規程 適用範囲：この規程は、正社員、契約社員」 |
| cross-remote-pc-takeout | 文書をまたがる | 情報セキュリティ規程.md 第5条 / 在宅勤務規程.md 第3条 | 1, 7 | 情報セキュリティ規程_第5条.md「# 株式会社サンプル 情報セキュリティ規程 適用範囲：この規程は、正社員、契約社」<br>情報セキュリティ規程_第8条.md「# 株式会社サンプル 情報セキュリティ規程 適用範囲：この規程は、正社員、契約社」<br>在宅勤務規程_第4条.md「# 株式会社サンプル 在宅勤務規程 ### 第4条（勤務する場所） 在宅勤務は、」 |

## 全問

条ごとの順位は、`source` に書いた順。

| 質問 | 種類 | 条ごとの順位 | 正解との差 | 1 位の文書 |
|---|---|---|---|---|
| procedure-paid-leave | 手順を知りたい | 1 | 0.022 | 就業規則_第6条.md |
| number-hotel | 数字を知りたい | 1 | 0.01 | 旅費規程_第8条.md |
| apply-paid-leave-days | 自分の場合に当てはめたい | 1 | 0.015 | 就業規則_第5条.md |
| exception-sudden-sick | 例外を知りたい | 1 | 0.016 | 就業規則_第6条.md |
| allowed-remote-every-day | できるかどうかを知りたい | 1 | 0.004 | 在宅勤務規程_第2条.md |
| boundary-green-car | 条件の境目を知りたい | 1 | 0.118 | 旅費規程_第6条.md |
| paraphrase-marriage-leave | 言い方が違う | 1 | 0.007 | 就業規則_第7条.md |
| number-bonus-date | 数字を知りたい | 1 | 0.068 | 賃金規程_第9条.md |
| cross-part-time-paid-leave | 文書をまたがる | 2 | -0.001 | 就業規則_第5条.md |
| near-duplicate-contract-marriage-leave | 雇用形態で違う | 1 | 0.035 | 契約社員就業規則_第8条.md |
| distractor-marriage-money | 紛らわしい | 1 | 0.022 | 慶弔見舞金規程_第2条.md |
| near-duplicate-part-time-marriage-money | 雇用形態で違う | 3, 1 | 0.027 | 慶弔見舞金規程_第2条.md |
| scope-part-time-hotel | 対象者を確かめる | 2, 1 | 0.014 | 旅費規程_第8条.md |
| number-manager-hotel-tokyo | 数字を知りたい | 1 | 0.05 | 旅費規程_第8条.md |
| exception-manager-green-car | 例外を知りたい | 1 | 0.129 | 旅費規程_第6条.md |
| number-overseas-per-diem | 数字を知りたい | 1 | 0.119 | 旅費規程_第11条.md |
| procedure-travel-settlement | 手順を知りたい | 1 | 0.072 | 旅費規程_第5条.md |
| cross-contract-remote | 文書をまたがる | 1, 4 | 0.043 | 契約社員就業規則_第6条.md |
| allowed-remote-cafe | できるかどうかを知りたい | 1 | 0.044 | 在宅勤務規程_第4条.md |
| allowed-remote-own-pc | できるかどうかを知りたい | 1 | 0.061 | 在宅勤務規程_第6条.md |
| number-remote-allowance | 数字を知りたい | 1 | 0.15 | 在宅勤務規程_第7条.md |
| paraphrase-ikukyu | 言い方が違う | 3 | -0.004 | 育児・介護休業規程_第7条.md |
| paraphrase-child-fever | 言い方が違う | 1, 2 | 0.019 | 育児・介護休業規程_第7条.md |
| exception-ikukyu-new-hire | 例外を知りたい | 7 | -0.085 | 育児・介護休業規程_第3条.md |
| paraphrase-papa-leave | 言い方が違う | 3 | -0.024 | 就業規則_第7条.md |
| apply-short-hours | 自分の場合に当てはめたい | 1 | 0.025 | 育児・介護休業規程_第9条.md |
| near-duplicate-contract-carryover | 雇用形態で違う | 1 | 0.049 | 契約社員就業規則_第7条.md |
| cross-part-time-expense-deadline | 文書をまたがる | 5, 2 | -0.01 | パートタイマー就業規則_第7条.md |
| cross-contract-paid-leave-days | 文書をまたがる | 2, 1 | 0.016 | 就業規則_第5条.md |
| cross-marriage-leave-and-money | 文書をまたがる | 5, 1 | 0.021 | 慶弔見舞金規程_第2条.md |
| procedure-overtime-pay | 手順を知りたい | 1 | 0.091 | 賃金規程_第8条.md |
| cross-contract-bonus | 雇用形態で違う | 1 | 0.003 | 賃金規程_第9条.md |
| scope-part-time-overtime | 対象者を確かめる | 2, 1 | 0.083 | 賃金規程_第8条.md |
| exception-manager-overtime | 例外を知りたい | 1 | 0.108 | 賃金規程_第8条.md |
| apply-family-allowance | 自分の場合に当てはめたい | 1 | 0.157 | 賃金規程_第6条.md |
| number-payday | 数字を知りたい | 1 | 0.059 | 賃金規程_第4条.md |
| distractor-trip-cafe | 紛らわしい | 2 | -0.016 | 在宅勤務規程_第6条.md |
| allowed-usb | できるかどうかを知りたい | 1 | 0.144 | 情報セキュリティ規程_第7条.md |
| paraphrase-generative-ai | 言い方が違う | 1 | 0.047 | 情報セキュリティ規程_第9条.md |
| procedure-lost-pc | 手順を知りたい | 4 | -0.046 | 在宅勤務規程_第6条.md |
| boundary-password-change | 条件の境目を知りたい | 1 | 0.083 | 情報セキュリティ規程_第3条.md |
| scope-secondee-paid-leave | 対象者を確かめる | 2 | -0.027 | 就業規則_第5条.md |
| distractor-remote-days | 紛らわしい | 1 | 0.036 | 在宅勤務規程_第2条.md |
| cross-remote-pc-takeout | 文書をまたがる | 1, 7 | 0.03 | 情報セキュリティ規程_第5条.md |
