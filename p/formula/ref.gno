package formula

import (
	"errors"
	"strconv"
	"strings"
)

// MaxCols and MaxRows bound a reference: columns A..ZZ, rows 1..9999.
const (
	MaxCols = 702
	MaxRows = 9999
)

// Ref is a zero-based cell position. Col 0 is "A", Row 0 is "1".
type Ref struct {
	Col int
	Row int
}

// ColName returns the letters for a zero-based column: 0 is A, 26 is AA.
func ColName(col int) string {
	if col < 0 {
		return "?"
	}
	if col < 26 {
		return string(rune('A' + col))
	}
	return string(rune('A'+col/26-1)) + string(rune('A'+col%26))
}

// String returns the A1-style name, for example "B12".
func (r Ref) String() string {
	return ColName(r.Col) + strconv.Itoa(r.Row+1)
}

var errBadRef = errors.New("invalid cell reference")

// ParseRef parses an A1-style reference ("b12" is accepted and means B12).
// "$" absolute markers are accepted and ignored.
func ParseRef(s string) (Ref, error) {
	s = strings.ToUpper(strings.TrimSpace(s))
	s = strings.ReplaceAll(s, "$", "")
	i := 0
	for i < len(s) && s[i] >= 'A' && s[i] <= 'Z' {
		i++
	}
	if i == 0 || i > 2 || i == len(s) {
		return Ref{}, errBadRef
	}
	col := 0
	for j := 0; j < i; j++ {
		col = col*26 + int(s[j]-'A'+1)
	}
	digits := s[i:]
	if digits[0] == '0' || len(digits) > 4 {
		return Ref{}, errBadRef
	}
	row := 0
	for j := 0; j < len(digits); j++ {
		c := digits[j]
		if c < '0' || c > '9' {
			return Ref{}, errBadRef
		}
		row = row*10 + int(c-'0')
	}
	return Ref{Col: col - 1, Row: row - 1}, nil
}

// Range is a rectangular block of cells on one sheet. Sheet 0 means the
// sheet the formula lives on.
type Range struct {
	Sheet    int
	From, To Ref
}

func normRange(rg Range) Range {
	if rg.From.Col > rg.To.Col {
		rg.From.Col, rg.To.Col = rg.To.Col, rg.From.Col
	}
	if rg.From.Row > rg.To.Row {
		rg.From.Row, rg.To.Row = rg.To.Row, rg.From.Row
	}
	return rg
}

// Contains reports whether the range covers ref on the given sheet.
func (rg Range) Contains(sheet int, r Ref) bool {
	n := normRange(rg)
	return n.Sheet == sheet &&
		r.Col >= n.From.Col && r.Col <= n.To.Col &&
		r.Row >= n.From.Row && r.Row <= n.To.Row
}

// Size returns the number of cells the range covers.
func (rg Range) Size() int {
	n := normRange(rg)
	return (n.To.Col - n.From.Col + 1) * (n.To.Row - n.From.Row + 1)
}

// String renders the range as written in a formula, e.g. "#2!A1:B3".
func (rg Range) String() string {
	s := ""
	if rg.Sheet != 0 {
		s = "#" + strconv.Itoa(rg.Sheet) + "!"
	}
	s += rg.From.String()
	if rg.From != rg.To {
		s += ":" + rg.To.String()
	}
	return s
}
