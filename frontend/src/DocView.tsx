import { useEffect } from "react";
import type { Doc } from "./docs";

type Props = {
  doc: Doc;
  // The article to scroll to and mark ("第8条"), or "" for none.
  article: string;
  // Changes on every request to open, so the same article can be scrolled to again.
  seq: number;
};

// One rule document, shown as a sheet of paper.
export function DocView({ doc, article, seq }: Props) {
  useEffect(() => {
    if (article) document.getElementById(`art-${article}`)?.scrollIntoView({ block: "start" });
  }, [doc.name, article, seq]);

  return (
    <article className="doc" aria-label={doc.name}>
      <h2 className="doc-title">{doc.title}</h2>
      {doc.blocks.map((b, i) => {
        switch (b.kind) {
          case "chapter":
            return (
              <h3 className="doc-chapter" key={i}>
                {b.text}
              </h3>
            );
          case "article":
            return (
              <h4
                className={b.id === article ? "doc-article cited" : "doc-article"}
                id={`art-${b.id}`}
                key={i}
              >
                <span className="doc-article-num">{b.id}</span>
                {b.caption}
              </h4>
            );
          case "p":
            return <p key={i}>{b.text}</p>;
          case "ol":
            return (
              <ol key={i}>
                {b.items.map((t, j) => (
                  <li key={j}>{t}</li>
                ))}
              </ol>
            );
          case "ul":
            return (
              <ul key={i}>
                {b.items.map((t, j) => (
                  <li key={j}>{t}</li>
                ))}
              </ul>
            );
        }
      })}
    </article>
  );
}
