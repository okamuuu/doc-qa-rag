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
//
// 困りごと：上位のチャンクが「就業規則 第3条と同じとする」としか書いていないと、答えのある
// 第3条が下の順位にあって、回答に使う materialSize 件に入らないことがある。
//
// 入れるものと返すもの：検索の結果（似ている度合いの順）を受け取り、同じチャンクを、順番だけ
// 入れ替えて返す。チャンクは増えも減りもしない。
//
//	入れる：A（C を指す）、B、C
//	返す　：A、C、B
//
// 手順：
//  1. 上位 linksTop 件を、上から 1 つずつ、返す並びに入れる
//  2. 入れるたびに、そのチャンクとつながっている条を調べ、検索の結果の中にあれば、すぐ後ろに入れる。
//     ただし、返す並びに入ることがもう決まっているチャンクは、入れない（2 回入るのを防ぐ）
//  3. 残りのチャンクを、元の順位のまま後ろに入れる。2 で先に入れたものは飛ばす
func addLinks(results []chunk, role string) []chunk {
	// chunkByFile は、ファイル名からチャンクを引く表。つながっている条のファイル名から、
	// そのチャンクを取り出すのに使う。
	chunkByFile := map[string]chunk{}
	for _, c := range results {
		chunkByFile[c.File] = c
	}

	// 検索の結果を 2 つに分ける。topChunks は上位 linksTop 件（つながっている条を調べる側）、
	// lowerChunks はそれより下（調べない側）。
	topCount := min(linksTop, len(results))
	topChunks := results[:topCount]
	lowerChunks := results[topCount:]

	// placed は、reordered に入ることがもう決まったチャンクのファイル名。同じチャンクを
	// reordered に 2 回入れないために使う。はじめは topChunks（必ず reordered に入る）で、
	// チャンクを割り込ませるたびに、そのチャンクを足していく。
	// 防ぐのは 2 つの場合：
	//   - 指された条が topChunks の中にある（割り込ませなくても、元の順位で reordered に入る）
	//   - 指された条を、もっと上のチャンクの後ろにもう割り込ませてある
	// 同じ条が 2 回以上指されるのは、次の 2 つのとき：
	//   - 文の中の参照が重なる。例：契約社員就業規則 第5条と出向者取扱規程 第2条は、どちらも
	//     就業規則 第3条を指す。2 つが同じ質問で topChunks に並んだときだけ起きる
	//   - 対象の身分による参照が重なる（こちらが主）。表（applicability.tsv）の「*」の行は、
	//     その規程のすべての条が同じ条を指す。例：契約社員のとき、旅費規程のどの条も
	//     旅費規程 第2条を指すので、出張の質問で topChunks に旅費規程の条が並ぶと、その数だけ指される
	// placed がないと、同じチャンクが reordered に何回も入り、回答に使う materialSize 件の枠をつぶす。
	placed := map[string]bool{}
	for _, c := range topChunks {
		placed[c.File] = true
	}

	// inserted は、割り込ませたチャンクのファイル名だけ（placed から topChunks を除いたもの）。
	// 割り込ませたチャンクは lowerChunks の元の順位にも残っているので、最後のループで、
	// そこから抜くのに使う。
	inserted := map[string]bool{}

	// reordered は、返す並び。topChunks の各チャンク、そのすぐ後ろにつながっている条のチャンク、
	// 最後に lowerChunks の残り、の順に入れていく。
	var reordered []chunk
	// current は、今 Text を調べているチャンク。
	for _, current := range topChunks {
		reordered = append(reordered, current)

		// refFiles は、current とつながっている条のチャンクのファイル名。下の 2 つで集める。
		var refFiles []string

		// 1. 条の文が名前で指している条。
		// FindAllStringSubmatch は、文の中で正規表現に当たったところを全部返す（-1 は「何件でも」）。
		// 1 件は文字列のスライスで、match[0] が当たった全体、match[1] と match[2] が正規表現の ( ) の中身。
		// 例：「…情報セキュリティ規程 第3条による。」
		//   → match[0]="情報セキュリティ規程 第3条"、match[1]="情報セキュリティ規程"、match[2]="第3条"
		//   → "情報セキュリティ規程_第3条.md"
		// 当たらなければ空のスライスが返り、ループは 1 回も回らない。
		for _, match := range refPattern.FindAllStringSubmatch(current.Text, -1) {
			refFiles = append(refFiles, match[1]+"_"+match[2]+".md")
		}

		// 2. 対象の身分があるときの、この条がその身分に当てはまる根拠の条。
		if role != "" {
			// ファイル名を、規程の名前（match[1]）と条（match[2]）に分ける。
			// 例："就業規則_第5条.md" → match[1]="就業規則"、match[2]="第5条"。当たらなければ nil。
			if match := fileNamePattern.FindStringSubmatch(current.File); match != nil {
				// 表（basis）を「規程の名前、タブ、条」で引く。その条の行がなければ、
				// その規程のすべての条を表す「*」の行を使う。
				byRole, ok := basis[match[1]+"\t"+match[2]]
				if !ok {
					byRole = basis[match[1]+"\t*"]
				}
				// byRole は「身分 → 根拠の条のファイル名」。その身分の行き先があれば足す。
				// 例：就業規則 第5条、契約社員 → "契約社員就業規則_第7条.md"
				// 「*」の行もないとき byRole は nil だが、nil の map から引いてもエラーにならず、
				// ok が false になるだけ。
				if refFile, ok := byRole[role]; ok {
					refFiles = append(refFiles, refFile)
				}
			}
		}

		// 集めたファイル名のチャンク（refChunk）を、current のすぐ後ろに入れる。
		for _, refFile := range refFiles {
			// つながっている条が検索の結果にないときは、飛ばす（retrieveDepth のコメントを参照）。
			refChunk, found := chunkByFile[refFile]
			if !found || placed[refFile] {
				continue
			}
			reordered = append(reordered, refChunk)
			placed[refFile] = true
			inserted[refFile] = true
		}
	}
	// lowerChunks のうち、もう割り込ませたもの以外を、元の順位のまま足す。
	for _, lower := range lowerChunks {
		if !inserted[lower.File] {
			reordered = append(reordered, lower)
		}
	}
	return reordered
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
