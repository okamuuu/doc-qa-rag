// The answer model writes the quoted articles first and the answer after them (the order the
// prompt asks for). The screen shows the answer first, so the text is split at the heading of
// the answer part.

// A line that is the heading of the answer part: "答え：", "**答え**", "2. 答え", "## 回答",
// or the heading followed by the first line of the answer ("答え：できます。").
const answerHeading =
  /^[\s#]*(?:\d+[.．]\s*)?\**\s*(?:質問への)?(?:答え|回答|結論)\s*\**\s*(?:[:：]\s*\**\s*(.*))?$/;

// A line that is the heading of the quote part: "根拠になる条の文：", "1. **根拠になる条の文**".
const quoteHeading = /^[\s#]*(?:\d+[.．]\s*)?\**\s*根拠[^「」]*$/;

export type AnswerParts = {
  // The answer to the question.
  conclusion: string;
  // The quoted articles, or "" when the text could not be split.
  quotes: string;
};

// Some answers start with the quote heading but have no answer heading. There, the answer is
// the paragraphs at the end that quote nothing (no 「」).
function splitWithoutHeading(answer: string): AnswerParts {
  const whole = { conclusion: answer.trim(), quotes: "" };
  const paragraphs = answer.trim().split(/\n\s*\n/);
  if (!quoteHeading.test(paragraphs[0].split("\n")[0])) return whole;
  let from = paragraphs.length;
  while (from > 1 && !paragraphs[from - 1].includes("「")) from--;
  // The first paragraph may be the heading alone or the heading with the first quote under it.
  const rest = paragraphs[0].split("\n").slice(1).join("\n").trim();
  const quotes = [rest, ...paragraphs.slice(1, from)].filter((p) => p !== "").join("\n\n");
  const conclusion = paragraphs.slice(from).join("\n\n");
  return conclusion === "" || quotes === "" ? whole : { conclusion, quotes };
}

export function splitAnswer(raw: string): AnswerParts {
  // The screen shows plain text, so the marks of bold ("**") and headings ("## ") are dropped.
  const answer = raw.replace(/\*\*/g, "").replace(/^#+ /gm, "");
  const lines = answer.split("\n");
  const at = lines.findIndex((l) => answerHeading.test(l));
  if (at < 0) return splitWithoutHeading(answer);
  if (at === 0) return { conclusion: answer.trim(), quotes: "" };

  const first = answerHeading.exec(lines[at])?.[1] ?? "";
  const conclusion = [first, ...lines.slice(at + 1)].join("\n").trim();
  const before = lines.slice(0, at);
  const head = before.findIndex((l) => l.trim() !== "");
  if (head >= 0 && quoteHeading.test(before[head])) before.splice(0, head + 1);
  const quotes = before.join("\n").trim();
  if (conclusion === "" || quotes === "") return { conclusion: answer.trim(), quotes: "" };
  return { conclusion, quotes };
}
