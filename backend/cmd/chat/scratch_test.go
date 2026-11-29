package main

import "testing"

// TestScratch is a playground for reading the code: edit the body, then run
//
//	go -C backend test ./cmd/chat -run TestScratch -v
//
// t.Logf prints a value, like print() in a Python REPL.
func TestScratch(t *testing.T) {
	t.Logf("roleOf: %q", roleOf("契約社員で入社して2年半だと、有給は何日？"))
	t.Logf("expandQuery: %q", expandQuery("カフェで在宅勤務してもいい？"))

	c := chunk{File: "就業規則_第5条.md", Text: "# 株式会社サンプル 就業規則\n### 第5条（年次有給休暇）\n本文"}
	t.Logf("addApplies:\n%s", addApplies(c).Text)
	t.Logf("original:\n%s", c.Text)

	// addLinks: results are in ranked order (1st to 8th). The texts are made up for this example.
	results := []chunk{
		{File: "就業規則_第5条.md", Text: "年次有給休暇の日数"},
		{File: "賃金規程_第8条.md", Text: "賞与"},
		{File: "在宅勤務規程_第4条.md", Text: "情報の扱いは、情報セキュリティ規程 第3条による。"},
		{File: "慶弔見舞金規程_第2条.md", Text: "結婚祝金"},
		{File: "旅費規程_第4条.md", Text: "日当"},
		{File: "育児・介護休業規程_第3条.md", Text: "育児休業"},
		{File: "契約社員就業規則_第7条.md", Text: "年次有給休暇"},
		{File: "情報セキュリティ規程_第3条.md", Text: "持ち出し"},
	}
	for i, r := range addLinks(results, "契約社員") {
		t.Logf("addLinks %d: %s", i+1, r.File)
	}
}
