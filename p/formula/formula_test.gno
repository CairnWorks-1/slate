package formula

import (
	"strings"
	"testing"
)

func TestParseRef(t *testing.T) {
	cases := []struct {
		in       string
		col, row int
		out      string
	}{
		{"A1", 0, 0, "A1"}, {"b12", 1, 11, "B12"}, {"$C$3", 2, 2, "C3"},
		{"Z99", 25, 98, "Z99"}, {"AA1", 26, 0, "AA1"}, {"ZZ9999", 701, 9998, "ZZ9999"},
	}
	for _, c := range cases {
		r, err := ParseRef(c.in)
		if err != nil {
			t.Fatalf("ParseRef(%q): %v", c.in, err)
		}
		if r.Col != c.col || r.Row != c.row || r.String() != c.out {
			t.Errorf("ParseRef(%q) = %+v %s", c.in, r, r.String())
		}
	}
	for _, bad := range []string{"", "1A", "A0", "A", "AAA1", "A10000", "A1B", "A-1"} {
		if _, err := ParseRef(bad); err == nil {
			t.Errorf("ParseRef(%q) should fail", bad)
		}
	}
}

func TestLiteral(t *testing.T) {
	cases := []struct {
		in   string
		kind Kind
		out  string
	}{
		{"", KindEmpty, ""}, {"  ", KindEmpty, ""}, {"42", KindNumber, "42"},
		{"-1.25", KindNumber, "-1.25"}, {"15%", KindNumber, "0.15"}, {"true", KindBool, "TRUE"},
		{"Ale", KindText, "Ale"}, {"'42", KindText, "42"}, {"1.2.3", KindText, "1.2.3"},
	}
	for _, c := range cases {
		v := Literal(c.in)
		if v.Kind != c.kind || v.String() != c.out {
			t.Errorf("Literal(%q) = kind %d %q", c.in, v.Kind, v.String())
		}
	}
}

func TestArithmeticAndPrecedence(t *testing.T) {
	g := newGrid()
	cases := []struct{ f, want string }{
		{"=1+2*3", "7"}, {"=(1+2)*3", "9"}, {"=10/4", "2.5"}, {"=2^10", "1024"},
		{"=2^3^2", "512"}, {"=-2^2", "4"}, {"=0-2^2", "-4"}, {"=50%", "0.5"}, {"=200*15%", "30"},
		{"=1/3*3", "0.999999"}, {"=0.1+0.2", "0.3"}, {"=2^-2", "0.25"}, {"=--3", "3"},
		{"=1/0", ErrDiv0}, {"=2^0.5", ErrNum}, {"=9000000000000*9000000000000", ErrNum},
		{"=\"a\"&\"b\"&1", "ab1"}, {"=\"say \"\"hi\"\"\"", "say \"hi\""},
		{"=1<2", "TRUE"}, {"=\"Ale\"=\"ale\"", "TRUE"}, {"=\"10\"=10", "TRUE"}, {"=5<\"x\"", "TRUE"},
		{"=1+2=3", "TRUE"}, {"=\"x\"+1", ErrValue}, {"=TRUE+TRUE", "2"},
	}
	for _, c := range cases {
		if got := g.expr(c.f); got != c.want {
			t.Errorf("%s = %q, want %q", c.f, got, c.want)
		}
	}
}

func TestParseErrors(t *testing.T) {
	cases := []struct{ f, msg string }{
		{"=1+", "ends too early"}, {"=SUMM(A1)", "unknown function SUMM"}, {"=(1+2", "expected \")\""},
		{"=foo", "unknown name"}, {"=\"open", "unterminated"}, {"=1 2", "unexpected"},
		{"=IF(1)", "IF takes 2 to 3 arguments"}, {"=NOT(1,2)", "NOT takes 1 argument"},
		{"=#x!A1", "sheet reference"}, {"=A1:", "expected a cell"}, {"=1;2", "unexpected character"},
		{"=1.0000001", "decimal places"}, {"=" + strings.Repeat("(", 60) + "1" + strings.Repeat(")", 60), "nested too deeply"},
		{"=" + strings.Repeat("-", 60) + "1", "nested too deeply"},
	}
	for _, c := range cases {
		err := Check(c.f)
		if err == nil {
			t.Errorf("Check(%q) should fail", c.f)
			continue
		}
		if !strings.Contains(err.Error(), c.msg) {
			t.Errorf("Check(%q) = %q, want it to mention %q", c.f, err.Error(), c.msg)
		}
	}
	for _, ok := range []string{"hello", "12", "=SUM(A1:B2)", "=#2!a1+1", "=if(a1>1,\"y\",\"n\")"} {
		if err := Check(ok); err != nil {
			t.Errorf("Check(%q): %v", ok, err)
		}
	}
	if err := Check("=" + strings.Repeat("1+", 300) + "1"); err == nil {
		t.Errorf("an over-long formula should be rejected")
	}
}

// A bar tab: items, quantity, price, line totals, and a split.
func tab() *grid {
	g := newGrid()
	rows := [][]string{
		{"Item", "Qty", "Price", "Total", "Who"},
		{"Ale", "3", "6.50", "=B2*C2", "alice"},
		{"Mead", "2", "8", "=B3*C3", "bob"},
		{"Stew", "1", "12.25", "=B4*C4", "alice"},
		{"Bread", "", "4", "=B5*C5", "bob"},
	}
	for r, row := range rows {
		for c, v := range row {
			g.set(1, Ref{Col: c, Row: r}.String(), v)
		}
	}
	g.set(1, "A7", "Total").set(1, "D7", "=SUM(D2:D5)")
	g.set(1, "A8", "Alice owes").set(1, "D8", "=SUMIF(E2:E5, \"alice\", D2:D5)")
	g.set(1, "A9", "Each (3 ways)").set(1, "D9", "=ROUND(D7/3, 2)")
	return g
}

func TestEvaluateTab(t *testing.T) {
	g := tab()
	checks := map[string]string{
		"D2": "19.5", "D3": "16", "D4": "12.25", "D5": "0", "D7": "47.75",
		"D8": "31.75", "D9": "15.92", "A1": "Item", "B5": "",
	}
	for ref, want := range checks {
		if got := g.val(ref); got != want {
			t.Errorf("%s = %q, want %q", ref, got, want)
		}
	}
}

func TestFunctions(t *testing.T) {
	g := tab()
	cases := []struct{ f, want string }{
		{"=AVERAGE(C2:C5)", "7.6875"}, {"=AVG(1,2)", "1.5"}, {"=MIN(C2:C5)", "4"}, {"=MAX(C2:C5,100)", "100"},
		{"=MEDIAN(3,1,2)", "2"}, {"=MEDIAN(4,1,3,2)", "2.5"}, {"=COUNT(A1:E5)", "11"},
		{"=COUNTA(B1:B5)", "4"}, {"=COUNTIF(E2:E5,\"alice\")", "2"}, {"=COUNTIF(C2:C5,\">=8\")", "2"},
		{"=COUNTIF(B2:B5,\"=\")", "1"}, {"=COUNTIF(B2:B5,\"<>\")", "3"}, {"=SUMIF(C2:C5,\"<8\")", "10.5"},
		{"=SUM(D2:D5, 1, \"2\")", "50.75"}, {"=SUM(A1)", "0"}, {"=COUNT(B5)", "0"}, {"=COUNT(B2,\"7\",\"x\")", "2"}, {"=SUM(\"x\")", ErrValue},
		{"=IF(D7>40,\"pricey\",\"cheap\")", "pricey"}, {"=IF(FALSE,1)", "FALSE"}, {"=IF(TRUE,1,1/0)", "1"},
		{"=IFERROR(1/0,\"n/a\")", "n/a"}, {"=AND(TRUE,1)", "TRUE"}, {"=AND(B2:B5)", "TRUE"}, {"=OR(0,FALSE)", "FALSE"},
		{"=NOT(0)", "TRUE"}, {"=ROUND(2.345,2)", "2.35"}, {"=ROUND(1234,-2)", "1200"}, {"=INT(-1.5)", "-2"},
		{"=INT(1.9)", "1"}, {"=ABS(-3)", "3"}, {"=MOD(10,3)", "1"}, {"=MOD(1,0)", ErrDiv0},
		{"=CONCAT(A2,\" x\",B2)", "Ale x3"}, {"=LEN(\"gnome\")", "5"}, {"=UPPER(A2)&LOWER(\"X\")", "ALEx"},
		{"=TRIM(\"  hi \")", "hi"}, {"=AVERAGE(E2:E5)", ErrDiv0}, {"=sum(d2:d3)", "35.5"},
	}
	for _, c := range cases {
		if got := g.expr(c.f); got != c.want {
			t.Errorf("%s = %q, want %q", c.f, got, c.want)
		}
	}
}

func TestCyclesAndErrors(t *testing.T) {
	g := newGrid()
	g.set(1, "A1", "=B1+1").set(1, "B1", "=A1+1").set(1, "C1", "=A1*2").set(1, "D1", "=D1")
	g.set(1, "E1", "=IFERROR(A1, 0)").set(1, "F1", "=1/0").set(1, "G1", "=F1+1").set(1, "H1", "=SUM(F1:G1)")
	for ref, want := range map[string]string{
		"A1": ErrCycle, "B1": ErrCycle, "C1": ErrCycle, "D1": ErrCycle, "E1": "0",
		"G1": ErrDiv0, "H1": ErrDiv0,
	} {
		if got := g.val(ref); got != want {
			t.Errorf("%s = %q, want %q", ref, got, want)
		}
	}
	// One evaluator sees every cycle member consistently.
	ev := NewEvaluator(g)
	for _, ref := range []string{"B1", "A1", "C1"} {
		r, _ := ParseRef(ref)
		if v := ev.Cell(1, r); v.String() != ErrCycle {
			t.Errorf("shared evaluator: %s = %s", ref, v.String())
		}
	}
}

func TestCrossSheet(t *testing.T) {
	g := newGrid()
	g.set(2, "A1", "Price").set(2, "B1", "2.5")
	g.set(1, "A1", "=#2!B1*4").set(1, "A2", "=SUM(#2!A1:B1)").set(1, "A3", "=#9!A1")
	g.set(2, "C1", "=#1!A1+1")
	for ref, want := range map[string]string{"A1": "10", "A2": "2.5", "A3": ErrRef} {
		if got := g.val(ref); got != want {
			t.Errorf("%s = %q, want %q", ref, got, want)
		}
	}
	r, _ := ParseRef("C1")
	if v := NewEvaluator(g).Cell(2, r); v.String() != "11" {
		t.Errorf("#2!C1 = %s", v.String())
	}
	// A cycle that spans two sheets is still caught.
	g.set(2, "D1", "=#1!B1").set(1, "B1", "=#2!D1")
	if got := g.val("B1"); got != ErrCycle {
		t.Errorf("cross-sheet cycle = %q", got)
	}
}

func TestDeps(t *testing.T) {
	deps := Deps("=SUM(A1:B2)+C3*#2!D4-IF(E5,F6,1)")
	var got []string
	for _, d := range deps {
		got = append(got, d.String())
	}
	if strings.Join(got, " ") != "A1:B2 C3 #2!D4 E5 F6" {
		t.Errorf("Deps = %v", got)
	}
	if Deps("plain text") != nil || Deps("=1+") != nil {
		t.Errorf("literals and broken formulas have no deps")
	}
	rg := Range{From: Ref{0, 0}, To: Ref{1, 1}}
	if !rg.Contains(0, Ref{1, 1}) || rg.Contains(0, Ref{2, 0}) || rg.Contains(2, Ref{0, 0}) || rg.Size() != 4 {
		t.Errorf("Range helpers broken")
	}
}

func TestBudgets(t *testing.T) {
	// A long forward chain evaluates fine.
	g := newGrid()
	g.set(1, "A1", "1")
	for i := 2; i <= 150; i++ {
		g.set(1, Ref{Col: 0, Row: i - 1}.String(), "="+Ref{Col: 0, Row: i - 2}.String()+"+1")
	}
	if got := g.val("A150"); got != "150" {
		t.Errorf("chain A150 = %q", got)
	}
	// The step budget turns runaway work into #BUSY! instead of a panic.
	ev := NewEvaluator(g)
	ev.MaxSteps = 50
	r, _ := ParseRef("A150")
	if v := ev.Cell(1, r); v.String() != ErrBusy {
		t.Errorf("budget: got %s", v.String())
	}
	// A huge range is clipped to the sheet's used bounds.
	if got := g.expr("=COUNT(A1:ZZ9999)"); got != "150" {
		t.Errorf("clipped COUNT = %q", got)
	}
}

func TestFunctionsList(t *testing.T) {
	fs := Functions()
	if len(fs) < 20 || fs[0].Name != "ABS" {
		t.Errorf("Functions() = %d entries, first %q", len(fs), fs[0].Name)
	}
	for _, f := range fs {
		if f.Usage == "" || f.Help == "" {
			t.Errorf("%s lacks help", f.Name)
		}
	}
}

func TestWorkBudget(t *testing.T) {
	// Visiting a range costs a step per cell, so big ranges cannot be
	// repeated for free: the first SUM fits in 5000 steps, two do not.
	g := newGrid().set(1, "A1", "1").set(1, "Z99", "2")
	ev := NewEvaluator(g)
	ev.MaxSteps = 5000
	if got := ev.Eval(1, "=SUM(A1:Z99)").String(); got != "3" {
		t.Errorf("one SUM = %q", got)
	}
	if got := ev.Eval(1, "=SUM(A1:Z99)+SUM(A1:Z99)").String(); got != ErrBusy {
		t.Errorf("two SUMs = %q, want %s", got, ErrBusy)
	}
	if !ev.Exhausted() {
		t.Errorf("budget should be exhausted")
	}
	// Counting functions report #BUSY! rather than a partial count.
	for _, f := range []string{"=COUNT(A1:Z99)", "=COUNTA(A1:Z99)", "=COUNTIF(A1:Z99, 1)", "=SUMIF(A1:Z99, 1)"} {
		ev := NewEvaluator(g)
		ev.MaxSteps = 1000
		if got := ev.Eval(1, f).String(); got != ErrBusy {
			t.Errorf("%s with a small budget = %q", f, got)
		}
	}
	// Parsing is charged by the byte, and Deps respects the budget.
	ev = NewEvaluator(g)
	ev.MaxSteps = 100
	if got := ev.Eval(1, "="+strings.Repeat("1+", 60)+"1").String(); got != ErrBusy {
		t.Errorf("long formula with a small budget = %q", got)
	}
	if ev.Deps("=A1") != nil {
		t.Errorf("Deps should stop once the budget is gone")
	}
}

func TestTextCap(t *testing.T) {
	g := newGrid().set(1, "A1", strings.Repeat("x", 600))
	g.set(1, "A2", "=A1&A1").set(1, "A3", "=CONCAT(A1, A1)").set(1, "A4", "=LEN(A1&\"y\")")
	for ref, want := range map[string]string{"A2": ErrValue, "A3": ErrValue, "A4": "601"} {
		if got := g.val(ref); got != want {
			t.Errorf("%s = %q, want %q", ref, got, want)
		}
	}
}

func TestOffGridSumIf(t *testing.T) {
	// A sum range pushed past column ZZ reads blanks, and must not land on
	// another cell's memo entry (packed keys would alias ZZ+1 row 1 to A2).
	g := newGrid().set(1, "A1", "1").set(1, "B1", "1").set(1, "A2", "7")
	ev := NewEvaluator(g)
	if got := ev.Eval(1, "=SUMIF(A1:B1, \">0\", ZZ1)").String(); got != "0" {
		t.Errorf("off-grid SUMIF = %q", got)
	}
	if got := ev.Cell(1, Ref{Col: 0, Row: 1}).String(); got != "7" {
		t.Errorf("A2 after off-grid SUMIF = %q", got)
	}
}

func TestTextOrderingAndBools(t *testing.T) {
	g := newGrid()
	cases := []struct{ f, want string }{
		{"=\"apple\"<\"Banana\"", "TRUE"}, {"=\"ab\"<\"ABC\"", "TRUE"}, {"=\"Zed\">\"zebra\"", "TRUE"},
		{"=AND(\"true\", \" FALSE \"=\"false\")", "FALSE"}, {"=NOT(\"False\")", "TRUE"},
		{"=COUNTIF(A1:A3, \"ALE\")", "2"},
	}
	g.set(1, "A1", "ale").set(1, "A2", "Ale").set(1, "A3", "stout")
	for _, c := range cases {
		if got := g.expr(c.f); got != c.want {
			t.Errorf("%s = %q, want %q", c.f, got, c.want)
		}
	}
	if Literal(strings.Repeat("true", 50)).Kind != KindText {
		t.Errorf("a long text is not a boolean")
	}
	if _, err := ParseDec(strings.Repeat("1", 40)); err == nil {
		t.Errorf("an over-long number should not parse")
	}
}
