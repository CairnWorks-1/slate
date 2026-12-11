package slate

import (
	"encoding/base64"
	"strconv"
	"strings"

	"gno.land/p/g13ny087ul4uk80mu6gysvzagnf7wn4tzwzz0j2h/formula"
	"gno.land/p/nt/markdown/sanitize/v0"
)

const maxBars = 24

// block returns the rows of the first table on the sheet: from row 2 down
// to the row before the first blank cell in column A.
func (s *Sheet) block() (first, last int) {
	first, last = 1, 0
	for row := 1; row < s.rows; row++ {
		if s.cell(formula.Ref{Col: 0, Row: row}) == nil {
			break
		}
		last = row
	}
	return first, last
}

// chartColumn picks the column to chart: one headed "Total" if it holds
// numbers, otherwise the right-most column with the most numbers.
func (s *Sheet) chartColumn(ev *formula.Evaluator) (int, bool) {
	first, last := s.block()
	if last < first {
		return 0, false
	}
	best, bestCount := -1, 0
	for col := 1; col < s.cols; col++ {
		n := 0
		for row := first; row <= last; row++ {
			if ev.Cell(s.id, formula.Ref{Col: col, Row: row}).Kind == formula.KindNumber {
				n++
			}
		}
		if n == 0 {
			continue
		}
		header := strings.ToLower(ev.Cell(s.id, formula.Ref{Col: col, Row: 0}).String())
		if strings.Contains(header, "total") {
			return col, true
		}
		if n >= bestCount {
			best, bestCount = col, n
		}
	}
	return best, best >= 0
}

func xmlEscape(s string) string {
	s = strings.ReplaceAll(s, "&", "&amp;")
	s = strings.ReplaceAll(s, "<", "&lt;")
	s = strings.ReplaceAll(s, ">", "&gt;")
	s = strings.ReplaceAll(s, "\"", "&quot;")
	return s
}

func clip(s string, n int) string {
	r := []rune(s)
	if len(r) <= n {
		return s
	}
	return string(r[:n-1]) + "…"
}

// renderChart draws one column of the first table as horizontal bars,
// labelled from column A, as an inline SVG image.
func renderChart(s *Sheet, colName string) string {
	var b strings.Builder
	b.WriteString("# Chart · " + sanitize.InlineText(s.title) + "\n\n")
	b.WriteString("[← back to the sheet](" + sheetLink(s.id) + ")\n\n")
	r, err := formula.ParseRef(colName + "1")
	if err != nil || r.Col >= MaxCols {
		b.WriteString("Unknown column.\n")
		return b.String()
	}
	col := r.Col
	ev := newEval()
	first, last := s.block()
	type bar struct {
		label string
		v     formula.Dec
	}
	var bars []bar
	for row := first; row <= last && len(bars) < maxBars; row++ {
		v := ev.Cell(s.id, formula.Ref{Col: col, Row: row})
		if v.Kind != formula.KindNumber {
			continue
		}
		label := ev.Cell(s.id, formula.Ref{Col: 0, Row: row}).String()
		bars = append(bars, bar{label, v.Num})
	}
	header := ev.Cell(s.id, formula.Ref{Col: col, Row: 0}).String()
	if header == "" {
		header = "Column " + formula.ColName(col)
	}
	if len(bars) == 0 {
		b.WriteString("Column " + formula.ColName(col) + " has no numbers in the first table (rows 2 down to the first blank row).\n")
		return b.String()
	}
	maxV := formula.Dec(0)
	for _, br := range bars {
		if br.v > maxV {
			maxV = br.v
		}
	}
	const (
		width   = 640
		labelW  = 150
		valueW  = 90
		rowH    = 30
		barH    = 20
		top     = 36
		plotW   = width - labelW - valueW
		barFill = "#4f7cac"
	)
	height := top + rowH*len(bars) + 10
	var svg strings.Builder
	svg.WriteString("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"" + strconv.Itoa(width) + "\" height=\"" + strconv.Itoa(height) +
		"\" viewBox=\"0 0 " + strconv.Itoa(width) + " " + strconv.Itoa(height) + "\" font-family=\"sans-serif\" font-size=\"13\">")
	svg.WriteString("<rect width=\"100%\" height=\"100%\" fill=\"#fbfaf7\"/>")
	svg.WriteString("<text x=\"12\" y=\"22\" font-size=\"15\" font-weight=\"bold\" fill=\"#333\">" + xmlEscape(clip(header, 60)) + "</text>")
	for i, br := range bars {
		y := top + i*rowH
		w := 0
		if maxV > 0 && br.v > 0 {
			ratio, err := br.v.Div(maxV)
			if err == nil {
				w = int(ratio.Micros() * int64(plotW) / 1000000)
			}
		}
		if br.v > 0 && w < 2 {
			w = 2
		}
		svg.WriteString("<text x=\"12\" y=\"" + strconv.Itoa(y+15) + "\" fill=\"#333\">" + xmlEscape(clip(br.label, 20)) + "</text>")
		svg.WriteString("<rect x=\"" + strconv.Itoa(labelW) + "\" y=\"" + strconv.Itoa(y) + "\" width=\"" + strconv.Itoa(w) +
			"\" height=\"" + strconv.Itoa(barH) + "\" rx=\"3\" fill=\"" + barFill + "\"/>")
		svg.WriteString("<text x=\"" + strconv.Itoa(labelW+w+6) + "\" y=\"" + strconv.Itoa(y+15) + "\" fill=\"#333\">" +
			xmlEscape(s.display(col, formula.Number(br.v))) + "</text>")
	}
	svg.WriteString("</svg>")
	alt := "Bar chart of " + header
	b.WriteString("![" + sanitize.InlineText(alt) + "](data:image/svg+xml;base64," +
		base64.StdEncoding.EncodeToString([]byte(svg.String())) + ")\n\n")
	b.WriteString("Rows " + strconv.Itoa(first+1) + " to " + strconv.Itoa(last+1) + ", labels from column A. Other columns: ")
	var links []string
	for c := 1; c < s.cols; c++ {
		if c == col {
			continue
		}
		links = append(links, "["+formula.ColName(c)+"]("+sheetLink(s.id)+"/chart/"+formula.ColName(c)+")")
	}
	b.WriteString(strings.Join(links, " · ") + "\n")
	return b.String()
}
