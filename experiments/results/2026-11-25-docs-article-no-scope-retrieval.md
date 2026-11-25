# 2026-11-25 docs-article 検索だけの評価

正解は questions.json の `source` の条。そのファイルのチャンクで、条の見出し「第N条（」を含むものを正解とみなす。

## 1. 上位 k 件に正解が入る割合

| k | 割合 |
|---|---|
| 1 | 30 / 44（68%） |
| 5 | 41 / 44（93%） |
| 10 | 44 / 44（100%） |
| 20 | 44 / 44（100%） |

## 2. 5 件がチャンク全体に占める割合

チャンクの数：91（5 件は 5% 以下）

## 3. スコアの広がり

| 値 | 最小 | 中央 | 最大 |
|---|---|---|---|
| 1 位のスコア | 0.59 | 0.726 | 0.85 |
| 差（正解の最高 − 不正解の最高） | -0.065 | 0.014 | 0.153 |

差がプラスなら正解が 1 位。マイナスが大きいほど、不正解に大きく負けている。

## 4. 失敗のしかた（正解が 5 位より下の質問）

| 質問 | 種類 | 正解 | 正解の順位 | 1〜3 位の文書 |
|---|---|---|---|---|
| cross-part-time-paid-leave | 文書をまたがる | パートタイマー就業規則.md 第5条 / 就業規則.md 第5条 | 9 | 就業規則_第6条.md「# 株式会社サンプル 就業規則 ## 第3章 休暇 ### 第6条（有給休暇の申」<br>パートタイマー就業規則_第2条.md「# 株式会社サンプル パートタイマー就業規則 ## 第1章 総則 ### 第2条」<br>情報セキュリティ規程_第10条.md「# 株式会社サンプル 情報セキュリティ規程 ## 第4章 事故の報告 ### 第」 |
| exception-ikukyu-new-hire | 例外を知りたい | 育児・介護休業規程.md 第2条 | 7 | 育児・介護休業規程_第3条.md「# 株式会社サンプル 育児・介護休業規程 ## 第2章 育児休業 ### 第3条」<br>就業規則_第5条.md「# 株式会社サンプル 就業規則 ## 第3章 休暇 ### 第5条（年次有給休暇」<br>パートタイマー就業規則_第5条.md「# 株式会社サンプル パートタイマー就業規則 ## 第3章 休暇 ### 第5条」 |
| procedure-lost-pc | 手順を知りたい | 情報セキュリティ規程.md 第10条 | 6 | 情報セキュリティ規程_第5条.md「# 株式会社サンプル 情報セキュリティ規程 ## 第2章 パソコンとパスワード 」<br>在宅勤務規程_第6条.md「# 株式会社サンプル 在宅勤務規程 ### 第6条（使う機器） 在宅勤務では、会」<br>情報セキュリティ規程_第4条.md「# 株式会社サンプル 情報セキュリティ規程 ## 第2章 パソコンとパスワード 」 |

## 全問

| 質問 | 種類 | 正解の順位 | 差 | 1 位の文書 |
|---|---|---|---|---|
| procedure-paid-leave | 手順を知りたい | 1 | 0.014 | 就業規則_第6条.md |
| number-hotel | 数字を知りたい | 2 | -0.013 | 旅費規程_第11条.md |
| apply-paid-leave-days | 自分の場合に当てはめたい | 1 | 0.028 | 就業規則_第5条.md |
| exception-sudden-sick | 例外を知りたい | 1 | 0.013 | 就業規則_第6条.md |
| allowed-remote-every-day | できるかどうかを知りたい | 3 | -0.01 | 就業規則_第4条.md |
| boundary-green-car | 条件の境目を知りたい | 1 | 0.134 | 旅費規程_第6条.md |
| paraphrase-marriage-leave | 言い方が違う | 1 | 0.017 | 就業規則_第7条.md |
| number-bonus-date | 数字を知りたい | 1 | 0.094 | 賃金規程_第9条.md |
| cross-part-time-paid-leave | 文書をまたがる | 9 | -0.017 | 就業規則_第6条.md |
| near-duplicate-contract-marriage-leave | 雇用形態で違う | 1 | 0.02 | 契約社員就業規則_第8条.md |
| distractor-marriage-money | 紛らわしい | 1 | 0.035 | 慶弔見舞金規程_第2条.md |
| near-duplicate-part-time-marriage-money | 雇用形態で違う | 1 | 0.048 | 慶弔見舞金規程_第2条.md |
| scope-part-time-hotel | 対象者を確かめる | 2 | -0.012 | 旅費規程_第11条.md |
| number-manager-hotel-tokyo | 数字を知りたい | 1 | 0.036 | 旅費規程_第8条.md |
| exception-manager-green-car | 例外を知りたい | 1 | 0.108 | 旅費規程_第6条.md |
| number-overseas-per-diem | 数字を知りたい | 1 | 0.009 | 旅費規程_第11条.md |
| procedure-travel-settlement | 手順を知りたい | 1 | 0.014 | 旅費規程_第5条.md |
| cross-contract-remote | 文書をまたがる | 1 | 0.031 | 契約社員就業規則_第6条.md |
| allowed-remote-cafe | できるかどうかを知りたい | 1 | 0.008 | 在宅勤務規程_第4条.md |
| allowed-remote-own-pc | できるかどうかを知りたい | 1 | 0.061 | 在宅勤務規程_第6条.md |
| number-remote-allowance | 数字を知りたい | 1 | 0.133 | 在宅勤務規程_第7条.md |
| paraphrase-ikukyu | 言い方が違う | 1 | 0.018 | 育児・介護休業規程_第3条.md |
| paraphrase-child-fever | 言い方が違う | 1 | 0.009 | 育児・介護休業規程_第7条.md |
| exception-ikukyu-new-hire | 例外を知りたい | 7 | -0.035 | 育児・介護休業規程_第3条.md |
| paraphrase-papa-leave | 言い方が違う | 3 | -0.045 | 就業規則_第7条.md |
| apply-short-hours | 自分の場合に当てはめたい | 1 | 0.044 | 育児・介護休業規程_第9条.md |
| near-duplicate-contract-carryover | 雇用形態で違う | 1 | 0.01 | 契約社員就業規則_第7条.md |
| cross-part-time-expense-deadline | 文書をまたがる | 1 | 0.03 | 就業規則_第8条.md |
| cross-contract-paid-leave-days | 文書をまたがる | 2 | -0.002 | 契約社員就業規則_第2条.md |
| cross-marriage-leave-and-money | 文書をまたがる | 1 | 0.007 | 就業規則_第7条.md |
| procedure-overtime-pay | 手順を知りたい | 3 | -0.017 | 就業規則_第8条.md |
| cross-contract-bonus | 雇用形態で違う | 4 | -0.02 | 契約社員就業規則_第9条.md |
| scope-part-time-overtime | 対象者を確かめる | 1 | 0.009 | 賃金規程_第8条.md |
| exception-manager-overtime | 例外を知りたい | 2 | -0.007 | 賃金規程_第5条.md |
| apply-family-allowance | 自分の場合に当てはめたい | 1 | 0.153 | 賃金規程_第6条.md |
| number-payday | 数字を知りたい | 1 | 0.04 | 賃金規程_第4条.md |
| distractor-trip-cafe | 紛らわしい | 2 | -0.007 | 在宅勤務規程_第6条.md |
| allowed-usb | できるかどうかを知りたい | 1 | 0.072 | 情報セキュリティ規程_第7条.md |
| paraphrase-generative-ai | 言い方が違う | 2 | -0 | 就業規則_第8条.md |
| procedure-lost-pc | 手順を知りたい | 6 | -0.065 | 情報セキュリティ規程_第5条.md |
| boundary-password-change | 条件の境目を知りたい | 1 | 0.057 | 情報セキュリティ規程_第3条.md |
| scope-secondee-paid-leave | 対象者を確かめる | 3 | -0.006 | 就業規則_第5条.md |
| distractor-remote-days | 紛らわしい | 1 | 0.023 | 在宅勤務規程_第2条.md |
| cross-remote-pc-takeout | 文書をまたがる | 1 | 0.041 | 情報セキュリティ規程_第5条.md |
