package formula

import "strings"

// Kind tells what a Value holds.
type Kind int

const (
	KindEmpty Kind = iota
	KindNumber
	KindText
	KindBool
	KindError
)

// Spreadsheet error codes. They render as the cell's value and propagate
// through any formula that reads them.
const (
	ErrDiv0  = "#DIV/0!"
	ErrRef   = "#REF!"
	ErrName  = "#NAME?"
	ErrValue = "#VALUE!"
	ErrCycle = "#CYCLE!"
	ErrNum   = "#NUM!"
	ErrNA    = "#N/A"
	ErrParse = "#PARSE!"
	ErrBusy  = "#BUSY!"
)

// Value is the result of evaluating a cell or an expression.
type Value struct {
	Kind Kind
	Num  Dec
	Text string // text for KindText, error code for KindError
	Bool bool
}

func Empty() Value              { return Value{} }
func Number(d Dec) Value        { return Value{Kind: KindNumber, Num: d} }
func Text(s string) Value       { return Value{Kind: KindText, Text: s} }
func Bool(b bool) Value         { return Value{Kind: KindBool, Bool: b} }
func ErrorValue(c string) Value { return Value{Kind: KindError, Text: c} }

// IsError reports whether v is an error value.
func (v Value) IsError() bool { return v.Kind == KindError }

// String is the display form of v.
func (v Value) String() string {
	switch v.Kind {
	case KindNumber:
		return v.Num.String()
	case KindText, KindError:
		return v.Text
	case KindBool:
		if v.Bool {
			return "TRUE"
		}
		return "FALSE"
	}
	return ""
}

// AsNumber coerces v for arithmetic: empty is 0, TRUE is 1, numeric text is
// parsed. Anything else is #VALUE!.
func (v Value) AsNumber() (Dec, string) {
	switch v.Kind {
	case KindNumber:
		return v.Num, ""
	case KindEmpty:
		return 0, ""
	case KindBool:
		if v.Bool {
			return Int(1), ""
		}
		return 0, ""
	case KindText:
		if d, err := ParseDec(v.Text); err == nil {
			return d, ""
		}
		return 0, ErrValue
	}
	return 0, v.Text
}

// AsBool coerces v for logic: non-zero numbers are TRUE, and so is the
// text "TRUE".
func (v Value) AsBool() (bool, string) {
	switch v.Kind {
	case KindBool:
		return v.Bool, ""
	case KindNumber:
		return v.Num != 0, ""
	case KindEmpty:
		return false, ""
	case KindText:
		if b, ok := parseBool(strings.TrimSpace(v.Text)); ok {
			return b, ""
		}
		return false, ErrValue
	}
	return false, v.Text
}

// parseBool recognises TRUE and FALSE in any case. It checks the length
// first: upper-casing a long text costs far more gas than the comparison.
func parseBool(s string) (bool, bool) {
	if len(s) != 4 && len(s) != 5 {
		return false, false
	}
	switch strings.ToUpper(s) {
	case "TRUE":
		return true, true
	case "FALSE":
		return false, true
	}
	return false, false
}

// Literal interprets raw cell input that is not a formula:
//
//	""          empty
//	'anything   text, quote removed (forces text)
//	TRUE/FALSE  boolean, any case
//	12, -3.5    number (up to 6 decimals, "1,250" allowed)
//	15%         number 0.15
//	other       text
func Literal(input string) Value {
	s := strings.TrimSpace(input)
	if s == "" {
		return Empty()
	}
	if s[0] == '\'' {
		return Text(input[strings.IndexByte(input, '\'')+1:])
	}
	if b, ok := parseBool(s); ok {
		return Bool(b)
	}
	if strings.HasSuffix(s, "%") {
		if d, err := ParseDec(s[:len(s)-1]); err == nil {
			if p, err := d.Div(Int(100)); err == nil {
				return Number(p)
			}
		}
		return Text(input)
	}
	if d, err := ParseDec(s); err == nil {
		return Number(d)
	}
	return Text(input)
}

// IsFormula reports whether input is a formula (starts with "=").
func IsFormula(input string) bool {
	s := strings.TrimSpace(input)
	return len(s) > 1 && s[0] == '='
}
