// The 48 questions of the evaluation (experiments/questions.json), bundled at build time, so the
// screen offers the same questions the experiments measure, with what a right answer must say.
import raw from "../../experiments/questions.json";

export type Question = {
  id: string;
  category: string;
  question: string;
  // The role the question asks about. The Lambda asks for it when the question names none.
  role: string;
  // What the answer must say.
  expected: string[];
  // The articles the required facts come from; null when the rules do not answer the question.
  source: string | null;
  // What the answer may say in addition, and the articles it comes from.
  support?: { source?: string; expected: string[] };
};

export const questions: Question[] = raw;
