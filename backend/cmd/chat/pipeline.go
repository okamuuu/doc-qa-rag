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
	// retrieveDepth is how many chunks Retrieve returns (its maximum). There are fewer than 100
	// chunks, so a linked article is always among them, wherever it ranks.
	retrieveDepth = 100
	// linksTop is how many of the top results get their linked articles added.
	linksTop = 5
	// materialSize is how many chunks are given to the answer model.
	materialSize = 10
	defaultRole  = "正社員"
)

// chunk is one retrieved article: a file named <document>_第N条.md and its text.
type chunk struct {
	File  string
	URI   string
	Text  string
	Score float64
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

	refPattern      = regexp.MustCompile(`(パートタイマー就業規則|契約社員就業規則|育児・介護休業規程|情報セキュリティ規程|慶弔見舞金規程|出向者取扱規程|在宅勤務規程|就業規則|賃金規程|旅費規程) (第[0-9]+条)`)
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

// addLinks inserts, right after each of the top linksTop results, the articles linked to it,
// wherever they rank: the articles its text refers to by name, and, for a question naming an
// employee type, the article that makes it apply to that type.
func addLinks(results []chunk, role string) []chunk {
	byFile := map[string]chunk{}
	for _, c := range results {
		byFile[c.File] = c
	}
	n := min(linksTop, len(results))
	seen := map[string]bool{}
	for _, c := range results[:n] {
		seen[c.File] = true
	}
	added := map[string]bool{}
	var out []chunk
	for _, c := range results[:n] {
		out = append(out, c)
		var linked []string
		for _, m := range refPattern.FindAllStringSubmatch(c.Text, -1) {
			linked = append(linked, m[1]+"_"+m[2]+".md")
		}
		if role != "" {
			if m := fileNamePattern.FindStringSubmatch(c.File); m != nil {
				byRole, ok := basis[m[1]+"\t"+m[2]]
				if !ok {
					byRole = basis[m[1]+"\t*"]
				}
				if f, ok := byRole[role]; ok {
					linked = append(linked, f)
				}
			}
		}
		for _, f := range linked {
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
