import { type FormEvent, type KeyboardEvent, useState } from "react";
import { splitAnswer } from "./answer";
import { docs } from "./docs";
import { questions } from "./questions";

// The chat endpoint of the deployed stack. `make deploy` writes it to frontend/.env.local.
const chatUrl = import.meta.env.VITE_CHAT_URL as string | undefined;

// The reply of POST /chat (backend/cmd/chat/handler.go).
type Reply = {
  answer: string;
  role: string;
  citations: { fileName: string }[] | null;
  needsRole: boolean;
  roles?: string[];
};

// Questions offered as buttons, taken from experiments/questions.json, in two groups: those the
// rules answer, and those they do not (the right answer is "規程には記載がありません").
// In the first group, the first three name no role (the Lambda asks for it), the next two name one.
const sampleGroups = [
  {
    label: "規程にある質問",
    samples: [
      "出張の宿泊費はいくらまで？",
      "入社して2年半だと、有給は何日？",
      "ChatGPTに仕事の資料を貼り付けてもいい？",
      "契約社員は在宅勤務できる？",
      "パートが残業したら時給は上がる？",
    ],
  },
  {
    label: "規程にない質問",
    samples: ["退職金はいくらもらえる？", "副業してもいい？"],
  },
];

// "就業規則_第8条.md" -> { doc: "就業規則", article: "第8条" }
function parseCitation(fileName: string) {
  const base = fileName.replace(/\.md$/, "").normalize("NFC");
  const at = base.lastIndexOf("_");
  return at < 0 ? { doc: base, article: "" } : { doc: base.slice(0, at), article: base.slice(at + 1) };
}

type Props = {
  // Show the cited article in the document pane.
  onOpen: (doc: string, article: string) => void;
};

// The AI question panel: ask, pick a role when the Lambda asks for it, read the answer.
export function Chat({ onOpen }: Props) {
  const [message, setMessage] = useState("");
  // The question the reply on screen belongs to.
  const [asked, setAsked] = useState("");
  const [reply, setReply] = useState<Reply | null>(null);
  const [error, setError] = useState("");
  const [loading, setLoading] = useState(false);

  // Send the question. When the Lambda asks for the role (needsRole), the user picks one and the
  // same question is sent again with it.
  async function ask(question: string, role?: string) {
    setAsked(question);
    setReply(null);
    setError("");
    if (!chatUrl) {
      setError("VITE_CHAT_URL is not set. Run `make deploy` first.");
      return;
    }
    setLoading(true);
    try {
      const res = await fetch(chatUrl, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(role ? { message: question, role } : { message: question }),
      });
      const body = await res.json();
      if (!res.ok) throw new Error(body.error ?? `HTTP ${res.status}`);
      setReply(body as Reply);
      openFirst(body as Reply);
    } catch (e) {
      setError(e instanceof Error ? e.message : String(e));
    } finally {
      setLoading(false);
    }
  }

  // When an answer arrives, show its first cited article (the one the search ranked highest) in
  // the document pane. Not in the one-column layout, where scrolling there would take the
  // answer off the screen.
  function openFirst(r: Reply) {
    if (!window.matchMedia("(min-width: 821px)").matches) return;
    for (const c of r.citations ?? []) {
      const { doc, article } = parseCitation(c.fileName);
      if (docs.some((d) => d.name === doc)) return onOpen(doc, article);
    }
  }

  function submit(e: FormEvent) {
    e.preventDefault();
    if (message.trim() !== "" && !loading) void ask(message.trim());
  }

  // Enter sends, Shift+Enter breaks the line. Enter that confirms a Japanese conversion is ignored.
  function onKeyDown(e: KeyboardEvent<HTMLTextAreaElement>) {
    if (e.key === "Enter" && !e.shiftKey && !e.nativeEvent.isComposing) submit(e);
  }

  // A sample button fills the question and sends it at once.
  function pick(sample: string) {
    setMessage(sample);
    void ask(sample);
  }

  // The answer first, the quoted articles after it.
  const parts = reply && !reply.needsRole ? splitAnswer(reply.answer) : null;

  // The place of the question in the box among the 48 questions of the evaluation, or -1.
  const at = questions.findIndex((q) => q.question === message);
  // What a right answer to the asked question must say, when it is one of the 48.
  const check = questions.find((q) => q.question === asked);

  return (
    <aside className="chat" aria-label="AI 問い合わせ">
      <h2 className="chat-title">AI 問い合わせ</h2>
      <p className="chat-lead">規程の条を根拠にして答えます</p>

      <form className="ask" onSubmit={submit}>
        <div className="ask-box">
          <textarea
            value={message}
            onChange={(e) => setMessage(e.target.value)}
            onKeyDown={onKeyDown}
            rows={2}
            aria-label="質問"
            placeholder="例：出張の宿泊費はいくらまで？"
          />
          <button className="send" type="submit" disabled={loading || message.trim() === ""}>
            質問する
          </button>
        </div>
        {sampleGroups.map((g) => (
          <div className="sample-group" key={g.label}>
            <p className="sample-label">{g.label}</p>
            <div className="samples">
              {g.samples.map((s) => (
                <button className="chip" key={s} type="button" onClick={() => pick(s)} disabled={loading}>
                  {s}
                </button>
              ))}
            </div>
          </div>
        ))}
        <div className="sample-group">
          <p className="sample-label">評価の質問（{questions.length} 問）</p>
          <div className="all-questions">
            <select
              value={at < 0 ? "" : at}
              onChange={(e) => e.target.value !== "" && pick(questions[Number(e.target.value)].question)}
              disabled={loading}
              aria-label="評価の質問"
            >
              <option value="">質問を選ぶ</option>
              {questions.map((q, i) => (
                <option key={q.id} value={i}>
                  {i + 1}. {q.question}
                </option>
              ))}
            </select>
            <button
              className="step"
              type="button"
              onClick={() => pick(questions[at - 1].question)}
              disabled={loading || at < 1}
            >
              前へ
            </button>
            <button
              className="step"
              type="button"
              onClick={() => pick(questions[at + 1].question)}
              disabled={loading || at >= questions.length - 1}
            >
              次へ
            </button>
          </div>
        </div>
      </form>

      {loading && (
        <p className="loading" role="status">
          規程を調べています
        </p>
      )}

      {error && (
        <p className="error" role="alert">
          {error}
        </p>
      )}

      {reply?.needsRole && (
        <section className="result">
          <p className="label">身分の確認</p>
          <div className="sheet">
            <p className="question">{asked}</p>
            <p className="hint">身分によって答えが変わります。どの身分の場合について答えますか？</p>
            <div className="roles">
              {(reply.roles ?? []).map((r) => (
                <button className="role-button" key={r} type="button" onClick={() => void ask(asked, r)}>
                  {r}
                </button>
              ))}
            </div>
          </div>
        </section>
      )}

      {reply && parts && (
        <section className="result">
          <p className="label">回答</p>
          <div className="sheet">
            <p className="question">{asked}</p>
            <span className="role">{reply.role}の場合</span>
            <p className="answer">{parts.conclusion}</p>
            {parts.quotes && (
              <div className="quotes">
                <p className="quotes-label">根拠になる条の文</p>
                <p className="quotes-text">{parts.quotes}</p>
              </div>
            )}
            {reply.citations && reply.citations.length > 0 && (
              <ul className="sources" aria-label="根拠の条">
                {reply.citations.map((c) => {
                  const { doc, article } = parseCitation(c.fileName);
                  const label = article ? `${doc} ${article}` : doc;
                  return (
                    <li key={c.fileName}>
                      {docs.some((d) => d.name === doc) ? (
                        <button type="button" onClick={() => onOpen(doc, article)}>
                          {label}
                        </button>
                      ) : (
                        <span>{label}</span>
                      )}
                    </li>
                  );
                })}
              </ul>
            )}
          </div>
        </section>
      )}

      {reply && check && (
        <section className="result">
          <p className="label">正解（questions.json）</p>
          <dl className="check">
            <dt>種類</dt>
            <dd>{check.category}</dd>
            <dt>対象の身分</dt>
            <dd>{check.role}</dd>
            <dt>必須の要点</dt>
            <dd>
              <ul>
                {check.expected.map((e) => (
                  <li key={e}>{e}</li>
                ))}
              </ul>
            </dd>
            <dt>根拠の条</dt>
            <dd>{check.source ?? "なし（規程に答えがない質問）"}</dd>
            {check.support && (
              <>
                <dt>補足の要点</dt>
                <dd>
                  <ul>
                    {check.support.expected.map((e) => (
                      <li key={e}>{e}</li>
                    ))}
                  </ul>
                </dd>
                {check.support.source && (
                  <>
                    <dt>補足の条</dt>
                    <dd>{check.support.source}</dd>
                  </>
                )}
              </>
            )}
          </dl>
        </section>
      )}
    </aside>
  );
}
