"""Rank all chunks for each question by cosine similarity of saved vectors, and report the
rank of each gold article, the count needed for all gold articles, and the same after
filtering by the employee type named in the question (chunk metadata "related").

usage: python3 local-ranks.py <vectors dir>/<dims> <repo root>
"""
import json
import os
import re
import sys

vec_dir, repo = sys.argv[1], sys.argv[2]
articles = os.path.join(repo, "infra/build/articles")


def load(path):
    with open(path) as f:
        return json.load(f)


chunks = {}
for name in os.listdir(os.path.join(vec_dir, "chunks")):
    chunks[name[:-5]] = load(os.path.join(vec_dir, "chunks", name))

related = {}
for name in chunks:
    meta = os.path.join(articles, name + ".md.metadata.json")
    related[name] = load(meta)["metadataAttributes"]["related"]["value"]["stringListValue"]


def role_of(q):
    if "パート" in q or "アルバイト" in q:
        return "パートタイマー"
    if "契約社員" in q:
        return "契約社員"
    if "出向" in q:
        return "出向者"
    if "正社員" in q:
        return "正社員"
    return ""


def golds(source):
    out, doc = [], None
    for part in source.split(" / "):
        m = re.match(r"^(?:(\S+)\.md )?(第[0-9]+条)$", part)
        doc = m.group(1) or doc
        out.append(f"{doc}_{m.group(2)}")
    return out


questions = load(os.path.join(repo, "experiments/questions.json"))
rows = []
for q in questions:
    if q["source"] is None:
        continue
    qv = load(os.path.join(vec_dir, "questions", q["id"] + ".json"))
    order = sorted(chunks, key=lambda c: -sum(a * b for a, b in zip(qv, chunks[c])))
    role = role_of(q["question"])
    filtered = [c for c in order if not role or role in related[c]]
    g = golds(q["source"])
    ranks = [order.index(x) + 1 for x in g]
    franks = [filtered.index(x) + 1 if x in filtered else None for x in g]
    rows.append((q["id"], role, ranks, franks))

need = max(max(r[2]) for r in rows)
fneed = max(max(x for x in r[3] if x is not None) for r in rows)
print(f"all-gold count needed: {need} (no filter), {fneed} (filter by role)")
print(f"all gold in top 5: {sum(max(r[2]) <= 5 for r in rows)}/{len(rows)} (no filter), "
      f"{sum(max(r[3]) <= 5 for r in rows)}/{len(rows)} (filter)")
for qid, role, ranks, franks in rows:
    print(f"{qid}\t{role}\t{','.join(map(str, ranks))}\t{','.join(map(str, franks))}")
