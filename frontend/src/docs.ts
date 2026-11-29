// The rule documents in infra/sample-docs, bundled as text at build time. These are the same
// files `make upload` splits into chunks, so the screen shows what the Knowledge Base holds.
const files = import.meta.glob<string>("../../infra/sample-docs/*.md", {
  query: "?raw",
  import: "default",
  eager: true,
});

export type Block =
  | { kind: "chapter"; text: string }
  // id is the article number ("第8条"), the same as in the chunk file name "就業規則_第8条.md".
  | { kind: "article"; id: string; caption: string }
  | { kind: "p"; text: string }
  | { kind: "ol" | "ul"; items: string[] };

export type Doc = {
  // File name without ".md" ("就業規則"). Chunk file names start with it.
  name: string;
  title: string;
  articles: number;
  blocks: Block[];
};

// The documents use only "# ", "## ", "### ", "1. " and "- " lines; every other line is a paragraph.
function parse(name: string, text: string): Doc {
  let title = name;
  const blocks: Block[] = [];
  for (const line of text.split("\n")) {
    const last = blocks[blocks.length - 1];
    const item = /^(?:(\d+)\. |- )(.*)$/.exec(line);
    // "施行日：..." is kept in the files for later use as metadata (experiments/corpus.md); it is
    // not shown.
    if (line.trim() === "" || line.startsWith("施行日：")) continue;
    if (line.startsWith("# ")) title = line.slice(2);
    else if (line.startsWith("## ")) blocks.push({ kind: "chapter", text: line.slice(3) });
    else if (line.startsWith("### ")) {
      const heading = line.slice(4);
      const at = heading.indexOf("（");
      blocks.push({
        kind: "article",
        id: at < 0 ? heading : heading.slice(0, at),
        caption: at < 0 ? "" : heading.slice(at),
      });
    } else if (item) {
      const kind = item[1] ? "ol" : "ul";
      if (last?.kind === kind) last.items.push(item[2]);
      else blocks.push({ kind, items: [item[2]] });
    } else blocks.push({ kind: "p", text: line });
  }
  return { name, title, articles: blocks.filter((b) => b.kind === "article").length, blocks };
}

// 就業規則 first (the other documents refer to it), then by name.
export const docs: Doc[] = Object.entries(files)
  .map(([path, text]) => parse(path.split("/").pop()!.replace(/\.md$/, "").normalize("NFC"), text))
  .sort((a, b) =>
    a.name === "就業規則" ? -1 : b.name === "就業規則" ? 1 : a.name.localeCompare(b.name, "ja"),
  );
