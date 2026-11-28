#!/usr/bin/env bash
# cycle 014: verify and revise the three answers that fail a strict reading, then judge them.
# usage: experiments/cycle-014.sh verify | judge
set -euo pipefail

dir=$(cd "$(dirname "$0")" && pwd)
base=$dir/results/2026-11-28-docs-article-glossary-links-top10-applies-prompt-quote-first-rank-bedrock
out=$base-verify
mkdir -p "$out"

case "${1:?usage: cycle-014.sh verify | judge}" in
  verify)
    PROMPT_FILE=$dir/prompts/quote-first-rank.txt "$dir/verify.sh" "$base/answers.jsonl" \
      boundary-green-car cross-part-time-expense-deadline scope-secondee-paid-leave >"$out/answers.jsonl"
    ;;
  verify-haiku)
    # Reference only: the same three answers verified by Haiku 4.5 instead of Sonnet 4.6.
    PROMPT_FILE=$dir/prompts/quote-first-rank.txt VERIFY_MODEL=jp.anthropic.claude-haiku-4-5-20251001-v1:0 \
      "$dir/verify.sh" "$base/answers.jsonl" \
      boundary-green-car cross-part-time-expense-deadline scope-secondee-paid-leave >"$out/answers-verify-haiku.jsonl"
    ;;
  check-green-car)
    # After the cycle: why did the verifier raise nothing for the green car answer? Verify it again
    # with the same instruction, and with the "when in doubt, do not raise" sentence removed.
    grep -v '^指摘するのは、' "$dir/prompts/verify.txt" >"$out/verify-no-doubt.txt"
    PROMPT_FILE=$dir/prompts/quote-first-rank.txt "$dir/verify.sh" "$base/answers.jsonl" \
      boundary-green-car >"$out/green-car-again.jsonl"
    PROMPT_FILE=$dir/prompts/quote-first-rank.txt VERIFY_PROMPT=$out/verify-no-doubt.txt "$dir/verify.sh" \
      "$base/answers.jsonl" boundary-green-car >"$out/green-car-no-doubt.jsonl"
    ;;
  verify-form)
    # After the cycle: a verifier that checks only the form of the answer (question and answer,
    # no material), with Sonnet 4.6 and with Haiku 4.5.
    PROMPT_FILE=$dir/prompts/quote-first-rank.txt VERIFY_PROMPT=$dir/prompts/verify-form.txt \
      "$dir/verify.sh" "$base/answers.jsonl" \
      boundary-green-car cross-part-time-expense-deadline scope-secondee-paid-leave >"$out/answers-form-sonnet.jsonl"
    PROMPT_FILE=$dir/prompts/quote-first-rank.txt VERIFY_PROMPT=$dir/prompts/verify-form.txt \
      VERIFY_MODEL=jp.anthropic.claude-haiku-4-5-20251001-v1:0 "$dir/verify.sh" "$base/answers.jsonl" \
      boundary-green-car cross-part-time-expense-deadline scope-secondee-paid-leave >"$out/answers-form-haiku.jsonl"
    ;;
  judge)
    JUDGE=claude JUDGE_MODELS="sonnet opus claude-fable-5-2" JUDGE_DOCS=material \
      "$dir/judge.sh" "$out/answers.jsonl" >"$out/judged.jsonl"
    ;;
esac
