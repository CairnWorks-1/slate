package slate

import (
	"strings"

	"gno.land/p/g13ny087ul4uk80mu6gysvzagnf7wn4tzwzz0j2h/formula"
)

func renderHelp() string {
	var b strings.Builder
	b.WriteString("# Formula reference\n\n[← Slate](" + base + ")\n\n")
	b.WriteString("## Inputs\n\n")
	b.WriteString("| You type | The cell holds |\n|---|---|\n")
	b.WriteString("| `12`, `-3.5`, `1,250.75` | a number (up to six decimals) |\n")
	b.WriteString("| `15%` | the number 0.15 |\n")
	b.WriteString("| `TRUE`, `false` | a true/false value |\n")
	b.WriteString("| `Mushroom ale` | text |\n")
	b.WriteString("| `'42` | the text \"42\" (a leading quote forces text) |\n")
	b.WriteString("| `=B2*C2` | a formula, recomputed every time the sheet is read |\n\n")
	b.WriteString("## Formulas\n\n")
	b.WriteString("- References: `B4`, ranges `B2:D9`, and other sheets `#2!B4` or `#2!B2:B9` (sheet numbers are on the home page).\n")
	b.WriteString("- Operators, loosest first: comparisons `= <> < <= > >=`, then `&` (join text), `+ -`, `* /`, `^`, and `%` after a number.\n")
	b.WriteString("- As in other spreadsheets, a leading minus binds tighter than `^`: `=-2^2` is 4.\n")
	b.WriteString("- Text goes in double quotes; write `\"\"` for a quote inside: `=\"say \"\"hi\"\"\"`.\n")
	b.WriteString("- Arithmetic is exact fixed-point with six decimals (the precision of ugnot), rounded half away from zero. `=0.1+0.2` is 0.3.\n")
	b.WriteString("- Blank cells count as 0 in arithmetic. Inside a reference or range, aggregates such as SUM skip text.\n")
	b.WriteString("- A formula is checked when it is saved; a typo is rejected with its position instead of being stored.\n")
	b.WriteString("- Every page has a fixed work budget: each formula byte parsed, each cell a range visits and each operation spends it. ")
	b.WriteString("A sheet that asks for more shows `#BUSY!` instead of failing, so no sheet can be made unreadable. Text results stop at 1,024 bytes.\n\n")
	b.WriteString("## Functions\n\n| Function | What it does |\n|---|---|\n")
	for _, f := range formula.Functions() {
		b.WriteString("| `" + f.Usage + "` | " + f.Help + " |\n")
	}
	b.WriteString("\nCriteria for SUMIF and COUNTIF: a value (`\"alice\"`, `180`) matches equal cells, ignoring case; ")
	b.WriteString("a leading operator compares (`\">=100\"`, `\"<>paid\"`); `\"=\"` matches blanks and `\"<>\"` matches non-blanks.\n\n")
	b.WriteString("## Errors\n\n| Shows | Meaning |\n|---|---|\n")
	for _, code := range []string{formula.ErrDiv0, formula.ErrValue, formula.ErrRef, formula.ErrCycle, formula.ErrNum, formula.ErrBusy} {
		b.WriteString("| `" + code + "` | " + errorMeaning(code) + " |\n")
	}
	b.WriteString("\nErrors flow onward: a formula that reads an error shows that error, unless it is wrapped in `IFERROR`.\n\n")
	b.WriteString("## For realm developers\n\n")
	b.WriteString("Any realm can read a sheet without a transaction:\n\n")
	b.WriteString("```go\nimport \"" + pkgPath + "\"\n\n")
	b.WriteString("owed := slate.Value(1, \"D13\")          // display text, e.g. \"30.25\"\n")
	b.WriteString("micros, ok := slate.Number(1, \"D10\")   // 72050000 means 72.05\n")
	b.WriteString("v := slate.Eval(1, \"SUM(D2:D6)\")       // evaluate an ad-hoc formula\n```\n\n")
	b.WriteString("Add a realm's address as an editor and it can write cells too, for example to keep a live ledger. ")
	b.WriteString("The engine itself is the pure package `gno.land/p/g13ny087ul4uk80mu6gysvzagnf7wn4tzwzz0j2h/formula`: give it any `Source` and it evaluates formulas over your own data.\n")
	return b.String()
}
