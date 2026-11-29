import { useState } from "react";
import "./App.css";
import { Chat } from "./Chat";
import { DocView } from "./DocView";
import { docs } from "./docs";

// Layout: the list of rule documents and the open document on the left, the AI question panel
// on the right.
export function App() {
  // The open document, the article to scroll to ("" for none), and a counter that changes on
  // every request so the same article can be opened again.
  const [view, setView] = useState({ doc: docs[0]?.name ?? "", article: "", seq: 0 });
  const doc = docs.find((d) => d.name === view.doc);

  // Open a document from the list, at its top.
  function select(name: string) {
    setView((v) => ({ doc: name, article: "", seq: v.seq + 1 }));
    window.scrollTo({ top: 0 });
  }

  // Open the article an answer cites.
  function open(name: string, article: string) {
    setView((v) => ({ doc: name, article, seq: v.seq + 1 }));
  }

  return (
    <div className="page">
      <header className="masthead">
        <div className="seal" aria-hidden="true">
          規
        </div>
        <div>
          <h1>社内規程</h1>
          <p>規程を読む、AI に質問する</p>
        </div>
      </header>

      <div className="layout">
        <nav className="doc-list" aria-label="規程の一覧">
          <p className="label">規程の一覧（{docs.length}）</p>
          <ul>
            {docs.map((d) => (
              <li key={d.name}>
                <button
                  type="button"
                  aria-current={d.name === view.doc ? "true" : undefined}
                  onClick={() => select(d.name)}
                >
                  <span className="doc-list-name">{d.name}</span>
                  <span className="doc-list-count">{d.articles} 条</span>
                </button>
              </li>
            ))}
          </ul>
        </nav>

        <main className="doc-pane">{doc && <DocView doc={doc} article={view.article} seq={view.seq} />}</main>

        <Chat onOpen={open} />
      </div>
    </div>
  );
}
