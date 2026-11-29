package main

import (
	_ "embed"
	"fmt"
	"regexp"
	"slices"
	"strings"
)

// The retrieval and answer steps below are a port of the experiment scripts, so the deployed
// Lambda does what was measured there:
//
//	experiments/retrieval.sh  GLOSSARY=1 LINKS=1 DEPTH=100 MATERIAL=10 (expandQuery, addLinks)
//	experiments/run.sh        APPLIES=1 (addApplies)
//	experiments/answer.sh     prompts/quote-first-rank.txt (buildSystem)
//
// The files in data/ are copies of the files those scripts read; data_test.go fails when a copy
// differs from its original.

//go:embed data/glossary.tsv
var glossaryTSV string

//go:embed data/applicability.tsv
var applicabilityTSV string

//go:embed data/prompt.txt
var promptTemplate string

const (
	// retrieveDepth は、Retrieve が返すチャンクの数（Retrieve の上限）。チャンクは 100 件より
	// 少ない（91 件）ので、つながっている条は、何位にあっても必ずこの中にある。
	//
	// 限界：この形が成り立つのは、全部のチャンクが 1 回の Retrieve に収まる間だけ。チャンクが
	// 100 件を超えると、101 位より下にある、つながっている条は結果に入らない。addLinks は
	// それをエラーにせず飛ばすので、その条は、気づかないうちに回答に使うチャンクから抜ける。
	// チャンクが増えたら、検索は順位を決めるための上位の数十件だけにして、つながっている条は
	// 検索の結果から探さず、ファイル名で文書のバケットから直接読む（1 つの条が 1 ファイルで、
	// addLinks はもうファイル名を組み立てている）。直接読んだ条には似ている度合いが付かないが、
	// addLinks は、足す条の似ている度合いを使っていない。
	retrieveDepth = 100
	// linksTop is how many of the top results get their linked articles added.
	linksTop = 5
	// materialSize is how many chunks are given to the answer model.
	materialSize = 10
	defaultRole  = "正社員"
)

// chunk は、検索で返ってきたチャンク 1 つ。規程の条 1 つにあたる。
//
// S3 のバケットにあるのは、規程の全文（就業規則.md）ではなく、条ごとに分けたファイル：
//
//	就業規則_第1条.md
//	就業規則_第2条.md
//	…
//	旅費規程_第12条.md
//
// 分けるのはチャンク作り（make upload。中で infra/scripts/split-articles.sh を使う）で、
// 名前は「<規程の名前>_第N条.md」。1 ファイルが 1 チャンクになる。分けた後のファイルは、
// 手元の infra/build/articles で見られる。
type chunk struct {
	File  string  // バケットのファイル名。例：就業規則_第1条.md（規程のファイル 就業規則.md ではない）
	URI   string  // バケットの中の場所。例：s3://<バケット>/就業規則_第1条.md
	Text  string  // チャンクの文。前置きと、条の文
	Score float64 // 似ている度合い
}

type glossaryEntry struct {
	term  string
	words []string
}

var (
	glossary = parseGlossary(glossaryTSV)
	// basis: "<document>\t<article>" -> employee type -> file of the article that makes the
	// article apply to that type. Rows whose basis is "-" are left out, as in retrieval.sh.
	basis = parseBasis(applicabilityTSV)
	// targets: "<document>_<article>" -> who the article applies to, and why.
	targets = parseTargets(applicabilityTSV)

	// refPattern は、条の文の中の、ほかの条を名前で指している書き方（参照）に当たる正規表現。
	// 形は「<規程の名前> 第N条」で、間に空白が 1 つ要る。
	// 例：「…就業規則 第3条と同じとする。」→ m[1]="就業規則"、m[2]="第3条"
	// addLinks が、当たった条のチャンクを、指した条のすぐ後ろに割り込ませるのに使う。
	// 規程の名前は、長いものを先に並べる（「契約社員就業規則」を「就業規則」より先に試すため）。
	refPattern = regexp.MustCompile(`(パートタイマー就業規則|契約社員就業規則|育児・介護休業規程|情報セキュリティ規程|慶弔見舞金規程|出向者取扱規程|在宅勤務規程|就業規則|賃金規程|旅費規程) (第[0-9]+条)`)
	// fileNamePattern は、チャンクのファイル名を、規程の名前と条に分ける正規表現。
	// 例："就業規則_第5条.md" → m[1]="就業規則"、m[2]="第5条"
	fileNamePattern = regexp.MustCompile(`^(.+)_(第[0-9]+条)\.md$`)
)

// rows returns the tab-separated rows of a TSV without its header line and empty lines.
func rows(tsv string) [][]string {
	var out [][]string
	for i, line := range strings.Split(tsv, "\n") {
		if i == 0 || line == "" {
			continue
		}
		out = append(out, strings.Split(line, "\t"))
	}
	return out
}

func parseGlossary(tsv string) []glossaryEntry {
	var out []glossaryEntry
	for _, r := range rows(tsv) {
		out = append(out, glossaryEntry{term: r[0], words: strings.Split(r[1], ",")})
	}
	return out
}

func parseBasis(tsv string) map[string]map[string]string {
	out := map[string]map[string]string{}
	for _, r := range rows(tsv) {
		if r[4] == "-" {
			continue
		}
		byRole := map[string]string{}
		for _, pair := range strings.Split(r[4], ";") {
			kv := strings.SplitN(pair, ":", 2)
			byRole[kv[0]] = strings.Replace(kv[1], " ", "_", 1) + ".md"
		}
		out[r[0]+"\t"+r[1]] = byRole
	}
	return out
}

func parseTargets(tsv string) map[string]string {
	out := map[string]string{}
	for _, r := range rows(tsv) {
		out[r[0]+"_"+r[1]] = r[2]
	}
	return out
}

// roleOf returns the employee type named in the question, read from its words only (empty when
// none). Same order as role_of in retrieval.sh.
func roleOf(question string) string {
	switch {
	case strings.Contains(question, "パート"), strings.Contains(question, "アルバイト"):
		return "パートタイマー"
	case strings.Contains(question, "契約社員"):
		return "契約社員"
	case strings.Contains(question, "出向"):
		return "出向者"
	case strings.Contains(question, "正社員"):
		return "正社員"
	}
	return ""
}

// roles are the employee types a question can be about.
var roles = []string{"正社員", "契約社員", "パートタイマー", "出向者"}

func validRole(role string) bool {
	return slices.Contains(roles, role)
}

// expandQuery appends to the question the rule terms whose everyday words appear in it.
func expandQuery(question string) string {
	query := question
	for _, g := range glossary {
		for _, w := range g.words {
			if strings.Contains(question, w) {
				query += " " + g.term
				break
			}
		}
	}
	return query
}

// addLinks は、検索の結果の上位 linksTop 件それぞれのすぐ後ろに、その条とつながっている条を、
// 何位にあっても割り込ませる。つながっている条は 2 種類：条の文が名前で指している条と、
// 質問に対象の身分があるときの、その条がその身分に当てはまる根拠の条。
func addLinks(results []chunk, role string) []chunk {
	// byFile は、ファイル名からチャンクを引く表。つながっている条のファイル名から、
	// そのチャンクを取り出すのに使う。
	byFile := map[string]chunk{}
	for _, c := range results {
		byFile[c.File] = c
	}
	n := min(linksTop, len(results))

	// seen は、out に入ることがもう決まった条。同じ条を out に 2 回入れないために使う。
	// はじめは上位 n 件（必ず out に入る）で、条を割り込ませるたびに、その条を足していく。
	// 防ぐのは 2 つの場合：
	//   - 指された条が上位 n 件の中にある（割り込ませなくても、元の順位で out に入る）
	//   - 指された条を、もっと上の条の後ろにもう割り込ませてある
	seen := map[string]bool{}
	for _, c := range results[:n] {
		seen[c.File] = true
	}

	// added は、割り込ませた条だけ（seen から上位 n 件を除いたもの）。割り込ませた条は
	// n 件目より下の元の順位にも残っているので、最後のループで、そこから抜くのに使う。
	added := map[string]bool{}
	var out []chunk
	for _, c := range results[:n] {
		out = append(out, c)

		// linked は、この条（c）とつながっている条のファイル名。下の 2 つで集める。
		var linked []string

		// 1. 条の文が名前で指している条。
		// FindAllStringSubmatch は、文の中で正規表現に当たったところを全部返す（-1 は「何件でも」）。
		// 1 件は文字列のスライスで、m[0] が当たった全体、m[1] と m[2] が正規表現の ( ) の中身。
		// 例：「…情報セキュリティ規程 第3条による。」
		//   → m[0]="情報セキュリティ規程 第3条"、m[1]="情報セキュリティ規程"、m[2]="第3条"
		//   → "情報セキュリティ規程_第3条.md"
		// 当たらなければ空のスライスが返り、ループは 1 回も回らない。
		for _, m := range refPattern.FindAllStringSubmatch(c.Text, -1) {
			linked = append(linked, m[1]+"_"+m[2]+".md")
		}

		// 2. 対象の身分があるときの、この条がその身分に当てはまる根拠の条。
		if role != "" {
			// ファイル名を、規程の名前（m[1]）と条（m[2]）に分ける。
			// 例："就業規則_第5条.md" → m[1]="就業規則"、m[2]="第5条"。当たらなければ nil。
			if m := fileNamePattern.FindStringSubmatch(c.File); m != nil {
				// 表（basis）を「規程の名前、タブ、条」で引く。その条の行がなければ、
				// その規程のすべての条を表す「*」の行を使う。
				byRole, ok := basis[m[1]+"\t"+m[2]]
				if !ok {
					byRole = basis[m[1]+"\t*"]
				}
				// byRole は「身分 → 根拠の条のファイル名」。その身分の行き先があれば足す。
				// 例：就業規則 第5条、契約社員 → "契約社員就業規則_第7条.md"
				// 「*」の行もないとき byRole は nil だが、nil の map から引いてもエラーにならず、
				// ok が false になるだけ。
				if f, ok := byRole[role]; ok {
					linked = append(linked, f)
				}
			}
		}

		// 集めたファイル名のチャンクを、この条のすぐ後ろに入れる。
		for _, f := range linked {
			// つながっている条が検索の結果にないときは、飛ばす（retrieveDepth のコメントを参照）。
			l, ok := byFile[f]
			if !ok || seen[f] {
				continue
			}
			out = append(out, l)
			seen[f] = true
			added[f] = true
		}
	}
	for _, c := range results[n:] {
		if !added[c.File] {
			out = append(out, c)
		}
	}
	return out
}

// addApplies adds to the chunk, just above its article heading, one line saying which employee
// types the article applies to and why.
func addApplies(c chunk) chunk {
	parts := strings.Split(strings.TrimSuffix(c.File, ".md"), "_")
	if len(parts) < 2 {
		return c
	}
	target, ok := targets[parts[0]+"_"+parts[1]]
	if !ok {
		target, ok = targets[parts[0]+"_*"]
	}
	if !ok {
		return c
	}
	lines := strings.Split(c.Text, "\n")
	for i, l := range lines {
		if strings.HasPrefix(l, "### ") {
			withLine := append([]string{}, lines[:i]...)
			withLine = append(withLine, "この条が当てはまる身分："+target)
			withLine = append(withLine, lines[i:]...)
			c.Text = strings.Join(withLine, "\n")
			break
		}
	}
	return c
}

// buildMaterial turns the Retrieve results into the chunks given to the answer model.
func buildMaterial(results []chunk, role string) []chunk {
	linked := addLinks(results, role)
	material := make([]chunk, 0, materialSize)
	for _, c := range linked[:min(materialSize, len(linked))] {
		material = append(material, addApplies(c))
	}
	return material
}

// buildSystem fills the prompt template with the material and the target role.
func buildSystem(material []chunk, role string) string {
	blocks := make([]string, len(material))
	for i, c := range material {
		blocks[i] = fmt.Sprintf("<検索結果 %d>\n%s\n</検索結果 %d>", i+1, c.Text, i+1)
	}
	s := strings.ReplaceAll(promptTemplate, "$search_results$", strings.Join(blocks, "\n\n"))
	s = strings.ReplaceAll(s, "$role$", role)
	return strings.ReplaceAll(s, "$output_format_instructions$", "")
}

// citedChunks returns the chunks of the material whose document and article the answer names.
func citedChunks(material []chunk, answer string) []chunk {
	var out []chunk
	for _, c := range material {
		m := fileNamePattern.FindStringSubmatch(c.File)
		if m == nil {
			continue
		}
		if strings.Contains(answer, m[1]) && strings.Contains(answer, m[2]) {
			out = append(out, c)
		}
	}
	return out
}
