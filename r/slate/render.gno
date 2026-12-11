package slate

import (
	"net/url"
	"strconv"
	"strings"

	"gno.land/p/g13ny087ul4uk80mu6gysvzagnf7wn4tzwzz0j2h/formula"
	"gno.land/p/moul/txlink/v0"
	"gno.land/p/nt/markdown/sanitize/v0"
)

const (
	pkgPath  = "gno.land/r/g13ny087ul4uk80mu6gysvzagnf7wn4tzwzz0j2h/slate"
	base     = "/r/g13ny087ul4uk80mu6gysvzagnf7wn4tzwzz0j2h/slate"
	pageSize = 20
	// maxCellText and maxFormulaText clip long text in the grid, so one
	// cell cannot squeeze the others; the cell page shows it all.
	maxCellText    = 40
	maxFormulaText = 16
)

var tx = txlink.Realm(pkgPath)

// Render serves the gnoweb pages:
//
//	""                  home: what Slate is, templates, all sheets
//	"help"              formula reference
//	"{id}"              a sheet (?view=formulas shows inputs, ?try== previews a formula)
//	"{id}/{cell}"       one cell: value, input, what it reads, what reads it
//	"{id}/history"      recent edits
//	"{id}/csv"          values as CSV
//	"{id}/chart/{col}"  a bar chart of one column
func Render(path string) string {
	p, rawQuery := path, ""
	if i := strings.IndexByte(path, '?'); i >= 0 {
		p, rawQuery = path[:i], path[i+1:]
	}
	q, err := url.ParseQuery(rawQuery)
	if err != nil {
		q = url.Values{}
	}
	p = strings.Trim(p, "/")
	if p == "" {
		return renderHome(q)
	}
	if p == "help" {
		return renderHelp()
	}
	parts := strings.Split(p, "/")
	id, err := strconv.Atoi(parts[0])
	if err != nil {
		return notFound()
	}
	s := getSheet(id)
	if s == nil {
		return notFound()
	}
	if len(parts) == 1 {
		return renderSheet(s, q)
	}
	switch parts[1] {
	case "history":
		return renderHistory(s)
	case "csv":
		return renderCSV(s)
	case "chart":
		col := "B"
		if len(parts) > 2 {
			col = parts[2]
		}
		return renderChart(s, col)
	}
	r, err := formula.ParseRef(parts[1])
	if err != nil || r.Col >= MaxCols || r.Row >= MaxRows {
		return notFound()
	}
	return renderCell(s, r)
}

func notFound() string {
	return "# Not found\n\nThere is no such sheet or page. [Back to Slate](" + base + ")\n"
}

func sheetLink(id int) string { return base + ":" + strconv.Itoa(id) }

func cellLink(id int, r formula.Ref) string { return sheetLink(id) + "/" + r.String() }

func plural(n int, noun string) string {
	if n == 1 {
		return "1 " + noun
	}
	return strconv.Itoa(n) + " " + noun + "s"
}

func short(a address) string {
	s := a.String()
	if len(s) <= 12 {
		return s
	}
	return s[:6] + "…" + s[len(s)-4:]
}

func access(s *Sheet) string {
	switch {
	case s.frozen:
		return "frozen"
	case s.open:
		return "open to all"
	}
	return "owner + editors"
}

// display formats a computed value for a cell in column col.
func (s *Sheet) display(col int, v formula.Value) string {
	if v.Kind == formula.KindNumber {
		if d, ok := s.formats[col]; ok {
			return v.Num.Fixed(d)
		}
	}
	return v.String()
}

// displayCell is display for a stored cell: a typed percentage such as
// "10%" keeps its percent form unless the column has a number format.
func (s *Sheet) displayCell(r formula.Ref, c *Cell, v formula.Value) string {
	if _, formatted := s.formats[r.Col]; !formatted && v.Kind == formula.KindNumber && c != nil && !formula.IsFormula(c.Input) {
		if in := strings.TrimSpace(c.Input); strings.HasSuffix(in, "%") {
			return in
		}
	}
	return s.display(r.Col, v)
}

func renderHome(q url.Values) string {
	var b strings.Builder
	b.WriteString("# Slate\n\n")
	b.WriteString("**Spreadsheets that live on gno.land.** Put it on the slate: split a tavern tab, plan a guild treasury, ")
	b.WriteString("keep a league table. Every formula is evaluated by this realm, in exact six-decimal arithmetic, ")
	b.WriteString("so anyone who opens the link sees the same numbers, and other realms can read them too.\n\n")
	b.WriteString("- Cells hold numbers, text or formulas: `=SUM(D2:D6)`, `=IF(D10>=0, \"funded\", \"short\")`, `=SUMIF(E2:E6, \"alice\", D2:D6)`\n")
	b.WriteString("- Sheets can reference each other: `=#2!D10 * 1.1`\n")
	b.WriteString("- Reference loops show `#CYCLE!` instead of hanging, and every read has a fixed work budget\n")
	b.WriteString("- Owners choose who edits, and can **freeze** a sheet to make it a permanent record\n")
	b.WriteString("- Realms can call `Value(id, \"D10\")` or `Number(id, \"D10\")` to use a sheet's results\n\n")

	b.WriteString("## Start a sheet\n\n")
	b.WriteString("Click a template to create your own copy, owned by you.\n\n")
	b.WriteString("| Template | What it shows |\n|---|---|\n")
	for _, t := range templates {
		b.WriteString("| [**" + t.title + "**](" +
			tx.NewLink("NewFromTemplate").AddArgs("template", t.name, "title", "").URL() + ") | " + t.about + " |\n")
	}
	b.WriteString("\nOr [create a blank sheet](" + tx.NewLink("NewSheet").AddArgs("title", "", "open", "true").URL() +
		"). New to formulas? Read the [formula reference](" + base + ":help).\n\n")

	total := sheets.Size()
	b.WriteString("## Sheets (" + strconv.Itoa(total) + ")\n\n")
	if total == 0 {
		b.WriteString("No sheets yet. Create the first one above.\n")
		return b.String()
	}
	page := 1
	if n, err := strconv.Atoi(q.Get("page")); err == nil && n > 1 {
		page = n
	}
	offset := (page - 1) * pageSize
	if offset >= total {
		offset, page = 0, 1
	}
	b.WriteString("| # | Sheet | Owner | Cells | Access |\n|---:|---|---|---:|---|\n")
	sheets.ReverseIterateByOffset(offset, pageSize, func(_ string, v any) bool {
		s := v.(*Sheet)
		b.WriteString("| " + strconv.Itoa(s.id) + " | [" + sanitize.TableCell(s.title) + "](" + sheetLink(s.id) + ") | " +
			short(s.owner) + " | " + strconv.Itoa(len(s.cells)) + " | " + access(s) + " |\n")
		return false
	})
	if total > pageSize {
		b.WriteString("\n")
		if page > 1 {
			b.WriteString("[« newer](" + base + ":?page=" + strconv.Itoa(page-1) + ") ")
		}
		if offset+pageSize < total {
			b.WriteString("[older »](" + base + ":?page=" + strconv.Itoa(page+1) + ")")
		}
		b.WriteString("\n")
	}
	return b.String()
}

func renderSheet(s *Sheet, q url.Values) string {
	var b strings.Builder
	ev := newEval()
	formulas := q.Get("view") == "formulas"
	b.WriteString("# " + sanitize.InlineText(s.title) + "\n\n")
	b.WriteString("Sheet #" + strconv.Itoa(s.id) + " · owner `" + short(s.owner) + "` · " + access(s) + " · " +
		plural(len(s.cells), "cell") + " · " + plural(s.edits, "edit") + " · updated at block " +
		strconv.FormatInt(s.updated, 10) + "\n\n")
	if formulas {
		b.WriteString("[Values](" + sheetLink(s.id) + ") · **Formulas**")
	} else {
		b.WriteString("**Values** · [Formulas](" + sheetLink(s.id) + "?view=formulas)")
	}
	b.WriteString(" · [History](" + sheetLink(s.id) + "/history) · [CSV](" + sheetLink(s.id) + "/csv)")
	chartCol, hasChart := s.chartColumn(ev)
	if hasChart {
		b.WriteString(" · [Chart](" + sheetLink(s.id) + "/chart/" + formula.ColName(chartCol) + ")")
	}
	b.WriteString(" · [All sheets](" + base + ")\n\n")

	if len(s.cells) == 0 {
		b.WriteString("*This sheet is empty. Use the form below to fill in the first cell.*\n\n")
	} else {
		b.WriteString(s.table(ev, formulas))
		if ev.Exhausted() {
			b.WriteString("\n> [!WARNING]\n> This page reached its fixed work budget, so some cells show `#BUSY!`. " +
				"Smaller ranges or simpler formulas fix it.\n")
		}
	}

	b.WriteString("\n## Try a formula\n\n")
	b.WriteString("Previews are computed on read and stored nowhere, so they are free.")
	if hasChart {
		first, last := s.block()
		rng := formula.Ref{Col: chartCol, Row: first}.String() + ":" + formula.Ref{Col: chartCol, Row: last}.String()
		b.WriteString(" Examples:")
		for i, f := range []string{"=SUM(" + rng + ")", "=AVERAGE(" + rng + ")", "=MAX(" + rng + ")"} {
			sep := " "
			if i > 0 {
				sep = " · "
			}
			b.WriteString(sep + "[" + sanitize.InlineCode(f) + "](" + sheetLink(s.id) + "?try=" + url.QueryEscape(f) + ")")
		}
	}
	b.WriteString("\n\n")
	try := strings.TrimSpace(q.Get("try"))
	if try != "" {
		if len(try) > formula.MaxFormulaLen {
			try = try[:formula.MaxFormulaLen]
		}
		expr := try
		if !formula.IsFormula(expr) {
			expr = "=" + expr
		}
		var result string
		if err := formula.Check(expr); err != nil {
			result = "error: " + err.Error()
		} else {
			result = ev.Eval(s.id, expr).String()
		}
		b.WriteString("> " + sanitize.InlineCode(expr) + " → **" + sanitize.InlineText(result) + "**\n\n")
	}
	b.WriteString("<gno-form path=\"" + strconv.Itoa(s.id) + "\">\n")
	b.WriteString("  <gno-input name=\"try\" placeholder=\"=SUM(D2:D6) or =#1!D10*2\" value=\"" + sanitize.HTMLEscape(try) + "\" />\n")
	b.WriteString("</gno-form>\n\n")

	b.WriteString("## Edit\n\n")
	if s.frozen {
		b.WriteString("This sheet is frozen: it can never change again.\n")
		return b.String()
	}
	if s.open {
		b.WriteString("Anyone can edit this sheet. ")
	} else {
		b.WriteString("Only the owner and editors can edit this sheet. ")
	}
	b.WriteString("Enter a cell such as `B4` and a value: a number, text, `TRUE`, or a formula starting with `=`. ")
	b.WriteString("Leave the value empty to clear the cell.\n\n")
	b.WriteString(setCellForm(s.id, "", ""))
	b.WriteString("\n[Set many cells at once](" + tx.NewLink("SetCells").AddArgs("id", strconv.Itoa(s.id), "batch", "A1: Item; B1: 4.50; C1: =B1*2").URL() +
		") · [Format a column](" + tx.NewLink("SetFormat").AddArgs("id", strconv.Itoa(s.id), "col", "D", "digits", "2").URL() + ")")
	b.WriteString("\n\nOwner: [rename](" + tx.NewLink("Rename").AddArgs("id", strconv.Itoa(s.id), "title", s.title).URL() +
		") · [add editor](" + tx.NewLink("AddEditor").AddArgs("id", strconv.Itoa(s.id), "editor", "").URL() +
		") · [open or close](" + tx.NewLink("SetOpen").AddArgs("id", strconv.Itoa(s.id), "open", strconv.FormatBool(!s.open)).URL() +
		") · [freeze forever](" + tx.NewLink("Freeze").AddArgs("id", strconv.Itoa(s.id)).URL() + ")\n")
	return b.String()
}

func setCellForm(id int, ref, input string) string {
	var b strings.Builder
	b.WriteString("<gno-form exec=\"SetCell\">\n")
	b.WriteString("  <gno-input name=\"id\" type=\"number\" value=\"" + strconv.Itoa(id) + "\" readonly=\"true\" description=\"Sheet\" />\n")
	if ref != "" {
		b.WriteString("  <gno-input name=\"ref\" value=\"" + ref + "\" readonly=\"true\" description=\"Cell\" />\n")
	} else {
		b.WriteString("  <gno-input name=\"ref\" placeholder=\"B4\" description=\"Cell\" />\n")
	}
	b.WriteString("  <gno-input name=\"input\" placeholder=\"12.50 or =SUM(B2:B9)\" value=\"" + sanitize.HTMLEscape(input) + "\" description=\"Value\" />\n")
	b.WriteString("</gno-form>\n")
	return b.String()
}

// table renders the used part of the sheet as a markdown table. Columns
// that mostly hold numbers are right-aligned.
func (s *Sheet) table(ev *formula.Evaluator, formulas bool) string {
	vals := make([][]formula.Value, s.rows)
	numeric := make([]int, s.cols)
	filled := make([]int, s.cols)
	for row := 0; row < s.rows; row++ {
		vals[row] = make([]formula.Value, s.cols)
		for col := 0; col < s.cols; col++ {
			r := formula.Ref{Col: col, Row: row}
			if s.cell(r) == nil {
				continue
			}
			v := ev.Cell(s.id, r)
			vals[row][col] = v
			if row > 0 {
				filled[col]++
				if v.Kind == formula.KindNumber {
					numeric[col]++
				}
			}
		}
	}
	// A first row made only of text reads as column headers.
	header := s.rows > 1
	for col := 0; col < s.cols && header; col++ {
		if k := vals[0][col].Kind; k != formula.KindText && k != formula.KindEmpty {
			header = false
		}
	}
	var b strings.Builder
	b.WriteString("| |")
	for col := 0; col < s.cols; col++ {
		b.WriteString(" " + formula.ColName(col) + " |")
	}
	b.WriteString("\n|---:|")
	for col := 0; col < s.cols; col++ {
		if filled[col] > 0 && numeric[col]*2 >= filled[col] && !formulas {
			b.WriteString("---:|")
		} else {
			b.WriteString("---|")
		}
	}
	b.WriteString("\n")
	for row := 0; row < s.rows; row++ {
		b.WriteString("| **" + strconv.Itoa(row+1) + "** |")
		for col := 0; col < s.cols; col++ {
			r := formula.Ref{Col: col, Row: row}
			c := s.cell(r)
			if c == nil {
				b.WriteString(" |")
				continue
			}
			text := s.displayCell(r, c, vals[row][col])
			if formulas {
				text = c.Input
			}
			if text == "" {
				text = "·"
			}
			limit := maxCellText
			if formulas {
				limit = maxFormulaText
			}
			label := sanitize.TableCell(clip(text, limit))
			if vals[row][col].IsError() && !formulas {
				label = "*" + label + "*"
			} else if row == 0 && header && !formulas {
				label = "**" + label + "**"
			}
			b.WriteString(" [" + label + "](" + cellLink(s.id, r) + ") |")
		}
		b.WriteString("\n")
	}
	return b.String()
}

func renderCell(s *Sheet, r formula.Ref) string {
	var b strings.Builder
	c := s.cell(r)
	ev := newEval()
	v := ev.Cell(s.id, r)
	b.WriteString("# " + r.String() + " · " + sanitize.InlineText(s.title) + "\n\n")
	b.WriteString("[← back to the sheet](" + sheetLink(s.id) + ")\n\n")
	shown := "*empty*"
	if text := s.displayCell(r, c, v); text != "" {
		shown = "**" + sanitize.TableCell(text) + "**"
	}
	b.WriteString("| Value | " + shown + " |\n|---|---|\n")
	b.WriteString("| Type | " + kindName(v) + " |\n")
	if c != nil {
		b.WriteString("| Input | " + sanitize.TableCell(c.Input) + " |\n")
		b.WriteString("| Last change | `" + short(c.By) + "` at block " + strconv.FormatInt(c.At, 10) + " |\n")
	}
	if v.IsError() {
		b.WriteString("| Meaning | " + errorMeaning(v.Text) + " |\n")
	}

	if c != nil {
		deps := formula.Deps(c.Input)
		if len(deps) > 0 {
			b.WriteString("\n## Reads\n\n")
			for _, d := range deps {
				sheet := d.Sheet
				if sheet == 0 {
					sheet = s.id
				}
				label := d.String()
				if d.From == d.To {
					dv := ev.Cell(sheet, d.From)
					b.WriteString("- [" + label + "](" + cellLink(sheet, d.From) + ") = " + sanitize.InlineText(dv.String()) + "\n")
				} else {
					b.WriteString("- [" + label + "](" + cellLink(sheet, d.From) + ") (" + strconv.Itoa(d.Size()) + " cells)\n")
				}
			}
		}
	}

	var users []string
	partial := false
	for _, k := range s.sortedKeys() {
		other := s.cells[k]
		if len(users) >= 40 || ev.Exhausted() {
			partial = true
			break
		}
		for _, d := range ev.Deps(other.Input) {
			if (d.Sheet == 0 || d.Sheet == s.id) && d.Contains(d.Sheet, r) {
				or := refFromKey(k)
				users = append(users, "- ["+or.String()+"]("+cellLink(s.id, or)+") "+sanitize.InlineCode(other.Input))
				break
			}
		}
	}
	if len(users) > 0 {
		b.WriteString("\n## Read by\n\n" + strings.Join(users, "\n") + "\n")
		if partial {
			b.WriteString("- …and possibly more (this list stops early to stay within the page budget)\n")
		}
	}

	b.WriteString("\n## Edit\n\n")
	if s.frozen {
		b.WriteString("This sheet is frozen.\n")
		return b.String()
	}
	input := ""
	if c != nil {
		input = c.Input
	}
	b.WriteString(setCellForm(s.id, r.String(), input))
	if c != nil {
		b.WriteString("\n[Clear " + r.String() + "](" + tx.NewLink("ClearCell").AddArgs("id", strconv.Itoa(s.id), "ref", r.String()).URL() + ")\n")
	}
	return b.String()
}

func kindName(v formula.Value) string {
	switch v.Kind {
	case formula.KindNumber:
		return "number"
	case formula.KindText:
		return "text"
	case formula.KindBool:
		return "true/false"
	case formula.KindError:
		return "error"
	}
	return "empty"
}

func errorMeaning(code string) string {
	switch code {
	case formula.ErrDiv0:
		return "division by zero"
	case formula.ErrRef:
		return "refers to a sheet that does not exist"
	case formula.ErrValue:
		return "text where a number was needed, or a range where one value was needed"
	case formula.ErrCycle:
		return "the formula depends on itself through a loop of references"
	case formula.ErrNum:
		return "a number out of range (about ±9.2 trillion, six decimals)"
	case formula.ErrParse:
		return "the formula does not parse"
	case formula.ErrBusy:
		return "too much work for one read; simplify the formulas"
	}
	return "error"
}

func renderHistory(s *Sheet) string {
	var b strings.Builder
	b.WriteString("# History · " + sanitize.InlineText(s.title) + "\n\n")
	b.WriteString("[← back to the sheet](" + sheetLink(s.id) + ")\n\n")
	b.WriteString("The last " + strconv.Itoa(logSize) + " changes, newest first. Sheet created at block " +
		strconv.FormatInt(s.created, 10) + "; " + strconv.Itoa(s.edits) + " edits in total.\n\n")
	if len(s.log) == 0 {
		b.WriteString("No edits yet.\n")
		return b.String()
	}
	b.WriteString("| Block | Cell | New input | By |\n|---:|---|---|---|\n")
	for i := len(s.log) - 1; i >= 0; i-- {
		e := s.log[i]
		where := "all"
		if r, err := formula.ParseRef(e.Ref); err == nil {
			where = "[" + e.Ref + "](" + cellLink(s.id, r) + ")"
		}
		in := e.Input
		if in == "" {
			in = "(cleared)"
		}
		b.WriteString("| " + strconv.FormatInt(e.At, 10) + " | " + where + " | " +
			sanitize.TableCell(in) + " | `" + short(e.By) + "` |\n")
	}
	return b.String()
}

func csvField(s string) string {
	if strings.ContainsAny(s, ",\"") {
		return "\"" + strings.ReplaceAll(s, "\"", "\"\"") + "\""
	}
	return s
}

func renderCSV(s *Sheet) string {
	ev := newEval()
	var b strings.Builder
	for row := 0; row < s.rows; row++ {
		fields := make([]string, s.cols)
		for col := 0; col < s.cols; col++ {
			r := formula.Ref{Col: col, Row: row}
			if s.cell(r) != nil {
				fields[col] = csvField(ev.Cell(s.id, r).String())
			}
		}
		b.WriteString(strings.Join(fields, ",") + "\n")
	}
	return "# CSV · " + sanitize.InlineText(s.title) + "\n\n[← back to the sheet](" + sheetLink(s.id) + ")\n\n" +
		sanitize.CodeBlock(strings.TrimRight(b.String(), "\n"))
}
