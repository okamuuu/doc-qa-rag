# 2026-11-25 docs-article 検索だけの評価

正解は questions.json の `source` の条。そのファイルのチャンクで、条の見出し「第N条（」を含むものを正解とみなす。

## 1. 上位 k 件に正解が入る割合

| k | 割合 |
|---|---|
| 1 | 32 / 44（73%） |
| 5 | 42 / 44（95%） |
| 10 | 43 / 44（98%） |
| 20 | 44 / 44（100%） |

## 2. 5 件がチャンク全体に占める割合

チャンクの数：91（5 件は 5% 以下）

## 3. スコアの広がり

| 値 | 最小 | 中央 | 最大 |
|---|---|---|---|
| 1 位のスコア | 0.578 | 0.707 | 0.85 |
| 差（正解の最高 − 不正解の最高） | -0.062 | 0.014 | 0.145 |

差がプラスなら正解が 1 位。マイナスが大きいほど、不正解に大きく負けている。

## 4. 失敗のしかた（正解が 5 位より下の質問）

| 質問 | 種類 | 正解 | 正解の順位 | 1〜3 位の文書 |
|---|---|---|---|---|
| cross-part-time-paid-leave | 文書をまたがる | パートタイマー就業規則.md 第5条 / 就業規則.md 第5条 | 10 | 育児・介護休業規程_第12条.md「# 株式会社サンプル 育児・介護休業規程 適用範囲：この規程は、正社員、契約社員」<br>在宅勤務規程_第5条.md「# 株式会社サンプル 在宅勤務規程 ### 第5条（勤務時間と連絡） 1. 在宅」<br>就業規則_第6条.md「# 株式会社サンプル 就業規則 適用範囲：この規則は、会社に雇用されるすべての正」 |
| exception-ikukyu-new-hire | 例外を知りたい | 育児・介護休業規程.md 第2条 | 14 | 育児・介護休業規程_第3条.md「# 株式会社サンプル 育児・介護休業規程 適用範囲：この規程は、正社員、契約社員」<br>育児・介護休業規程_第4条.md「# 株式会社サンプル 育児・介護休業規程 適用範囲：この規程は、正社員、契約社員」<br>育児・介護休業規程_第5条.md「# 株式会社サンプル 育児・介護休業規程 適用範囲：この規程は、正社員、契約社員」 |

## 全問

| 質問 | 種類 | 正解の順位 | 差 | 1 位の文書 |
|---|---|---|---|---|
| procedure-paid-leave | 手順を知りたい | 1 | 0.011 | 就業規則_第6条.md |
| number-hotel | 数字を知りたい | 1 | 0.01 | 旅費規程_第8条.md |
| apply-paid-leave-days | 自分の場合に当てはめたい | 1 | 0.016 | 就業規則_第5条.md |
| exception-sudden-sick | 例外を知りたい | 1 | 0.012 | 就業規則_第6条.md |
| allowed-remote-every-day | できるかどうかを知りたい | 1 | 0.004 | 在宅勤務規程_第2条.md |
| boundary-green-car | 条件の境目を知りたい | 1 | 0.103 | 旅費規程_第6条.md |
| paraphrase-marriage-leave | 言い方が違う | 1 | 0.007 | 就業規則_第7条.md |
| number-bonus-date | 数字を知りたい | 1 | 0.068 | 賃金規程_第9条.md |
| cross-part-time-paid-leave | 文書をまたがる | 10 | -0.013 | 育児・介護休業規程_第12条.md |
| near-duplicate-contract-marriage-leave | 雇用形態で違う | 1 | 0.019 | 契約社員就業規則_第8条.md |
| distractor-marriage-money | 紛らわしい | 1 | 0.014 | 慶弔見舞金規程_第2条.md |
| near-duplicate-part-time-marriage-money | 雇用形態で違う | 1 | 0.027 | 慶弔見舞金規程_第2条.md |
| scope-part-time-hotel | 対象者を確かめる | 1 | 0.014 | 旅費規程_第8条.md |
| number-manager-hotel-tokyo | 数字を知りたい | 1 | 0.035 | 旅費規程_第8条.md |
| exception-manager-green-car | 例外を知りたい | 1 | 0.097 | 旅費規程_第6条.md |
| number-overseas-per-diem | 数字を知りたい | 2 | -0.002 | 旅費規程_第9条.md |
| procedure-travel-settlement | 手順を知りたい | 2 | -0.005 | 旅費規程_第4条.md |
| cross-contract-remote | 文書をまたがる | 1 | 0.043 | 契約社員就業規則_第6条.md |
| allowed-remote-cafe | できるかどうかを知りたい | 1 | 0.03 | 在宅勤務規程_第4条.md |
| allowed-remote-own-pc | できるかどうかを知りたい | 1 | 0.061 | 在宅勤務規程_第6条.md |
| number-remote-allowance | 数字を知りたい | 1 | 0.145 | 在宅勤務規程_第7条.md |
| paraphrase-ikukyu | 言い方が違う | 1 | 0.004 | 育児・介護休業規程_第3条.md |
| paraphrase-child-fever | 言い方が違う | 1 | 0.013 | 育児・介護休業規程_第7条.md |
| exception-ikukyu-new-hire | 例外を知りたい | 14 | -0.062 | 育児・介護休業規程_第3条.md |
| paraphrase-papa-leave | 言い方が違う | 3 | -0.024 | 就業規則_第7条.md |
| apply-short-hours | 自分の場合に当てはめたい | 1 | 0.021 | 育児・介護休業規程_第9条.md |
| near-duplicate-contract-carryover | 雇用形態で違う | 1 | 0.005 | 契約社員就業規則_第7条.md |
| cross-part-time-expense-deadline | 文書をまたがる | 2 | -0.01 | パートタイマー就業規則_第7条.md |
| cross-contract-paid-leave-days | 文書をまたがる | 3 | -0.004 | 契約社員就業規則_第4条.md |
| cross-marriage-leave-and-money | 文書をまたがる | 1 | 0.015 | 慶弔見舞金規程_第2条.md |
| procedure-overtime-pay | 手順を知りたい | 2 | -0.001 | 就業規則_第8条.md |
| cross-contract-bonus | 雇用形態で違う | 4 | -0.025 | 契約社員就業規則_第10条.md |
| scope-part-time-overtime | 対象者を確かめる | 1 | 0.01 | 賃金規程_第8条.md |
| exception-manager-overtime | 例外を知りたい | 2 | -0.005 | 賃金規程_第5条.md |
| apply-family-allowance | 自分の場合に当てはめたい | 1 | 0.123 | 賃金規程_第6条.md |
| number-payday | 数字を知りたい | 1 | 0.05 | 賃金規程_第4条.md |
| distractor-trip-cafe | 紛らわしい | 2 | -0.016 | 在宅勤務規程_第6条.md |
| allowed-usb | できるかどうかを知りたい | 1 | 0.058 | 情報セキュリティ規程_第7条.md |
| paraphrase-generative-ai | 言い方が違う | 1 | 0.006 | 情報セキュリティ規程_第9条.md |
| procedure-lost-pc | 手順を知りたい | 5 | -0.046 | 在宅勤務規程_第6条.md |
| boundary-password-change | 条件の境目を知りたい | 1 | 0.029 | 情報セキュリティ規程_第3条.md |
| scope-secondee-paid-leave | 対象者を確かめる | 1 | 0.015 | 出向者取扱規程_第3条.md |
| distractor-remote-days | 紛らわしい | 1 | 0.036 | 在宅勤務規程_第2条.md |
| cross-remote-pc-takeout | 文書をまたがる | 1 | 0.03 | 情報セキュリティ規程_第5条.md |
