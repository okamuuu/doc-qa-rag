import { type FormEvent, type KeyboardEvent, useState } from "react";
import "./App.css";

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

// Questions offered as buttons, taken from experiments/questions.json. The first three name no
// role (the Lambda asks for it), the next two name one, and the last has no answer in the rules.
const samples = [
  "出張の宿泊費はいくらまで？",
  "入社して2年半だと、有給は何日？",
  "ChatGPTに仕事の資料を貼り付けてもいい？",
  "契約社員は在宅勤務できる？",
  "パートが残業したら時給は上がる？",
  "退職金はいくらもらえる？",
];

// "就業規則_第8条.md" -> "就業規則 第8条"
function articleName(fileName: string) {
  return fileName.replace(/\.md$/, "").replace("_", " ");
}

export function App() {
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
    } catch (e) {
      setError(e instanceof Error ? e.message : String(e));
    } finally {
      setLoading(false);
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

  return (
    <main className="page">
      <header className="masthead">
        <div className="seal" aria-hidden="true">
          規
        </div>
        <div>
          <h1>社内規程 Q&amp;A</h1>
          <p>規程の条を根拠にして答えます</p>
        </div>
      </header>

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
        <div className="samples">
          {samples.map((s) => (
            <button className="chip" key={s} type="button" onClick={() => pick(s)} disabled={loading}>
              {s}
            </button>
          ))}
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

      {reply && !reply.needsRole && (
        <section className="result">
          <p className="label">回答</p>
          <div className="sheet">
            <p className="question">{asked}</p>
            <span className="role">{reply.role}の場合</span>
            <p className="answer">{reply.answer}</p>
            {reply.citations && reply.citations.length > 0 && (
              <ul className="sources" aria-label="根拠の条">
                {reply.citations.map((c) => (
                  <li key={c.fileName}>{articleName(c.fileName)}</li>
                ))}
              </ul>
            )}
          </div>
        </section>
      )}
    </main>
  );
}
