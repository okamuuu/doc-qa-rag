#!/usr/bin/env bash
# Write prompts/rewrite-hr.txt: the rewriting instruction with an HR-staff role and the list of
# every article heading in the rules (infra/sample-docs), made from the documents only.
# usage: experiments/make-rewrite-hr-prompt.sh   (run from the repository root)
set -euo pipefail
out=experiments/prompts/rewrite-hr.txt
{
  echo "あなたは株式会社サンプルの人事担当者で、社内規程をすべて読んでいます。社内規程の条の見出しは、次のとおりです。"
  echo
  for f in infra/sample-docs/*.md; do
    doc=$(basename "$f" .md)
    grep '^### ' "$f" | sed "s/^### /- ${doc} /"
  done
  echo
  echo "社員の質問を、この見出しで使われている言葉で言い換えてください。"
  echo
  echo "- 質問の中身は変えず、足しも削りもしないでください。"
  echo "- 書き換えた文だけを 1 行で出力してください。説明は付けないでください。"
} >"$out"
echo "wrote $out ($(grep -c '^- .* 第' "$out") headings)" >&2
