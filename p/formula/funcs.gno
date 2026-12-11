package formula

import (
	"sort"
	"strconv"
	"strings"
)

type builtin struct {
	min, max int // max < 0 means any number of arguments
	fn       func(ev *Evaluator, sheet int, args []Node) Value
	usage    string
	help     string
}

func (b builtin) arity() string {
	switch {
	case b.max < 0:
		return "at least " + strconv.Itoa(b.min) + " argument(s)"
	case b.min == b.max:
		return strconv.Itoa(b.min) + " argument(s)"
	}
	return strconv.Itoa(b.min) + " to " + strconv.Itoa(b.max) + " arguments"
}

var builtins map[string]builtin

// Set up in init: the table refers to functions that read it back, which
// a package-level initialiser would reject as a cycle.
func init() {
	builtins = map[string]builtin{
		"SUM":     {1, -1, fnSum, "SUM(a, b, ...)", "Adds numbers. Text and blanks inside ranges are skipped."},
		"AVERAGE": {1, -1, fnAverage, "AVERAGE(a, ...)", "Arithmetic mean of the numbers."},
		"AVG":     {1, -1, fnAverage, "AVG(a, ...)", "Same as AVERAGE."},
		"MIN":     {1, -1, fnMin, "MIN(a, ...)", "Smallest number (0 if none)."},
		"MAX":     {1, -1, fnMax, "MAX(a, ...)", "Largest number (0 if none)."},
		"MEDIAN":  {1, -1, fnMedian, "MEDIAN(a, ...)", "Middle number."},
		"COUNT":   {1, -1, fnCount, "COUNT(a, ...)", "How many numbers."},
		"COUNTA":  {1, -1, fnCountA, "COUNTA(a, ...)", "How many non-blank values."},
		"IF":      {2, 3, fnIf, "IF(test, then, [else])", "Picks a branch; only that branch is evaluated."},
		"IFERROR": {2, 2, fnIfError, "IFERROR(x, fallback)", "x, or fallback if x is an error."},
		"AND":     {1, -1, fnAnd, "AND(a, ...)", "TRUE if every argument is true."},
		"OR":      {1, -1, fnOr, "OR(a, ...)", "TRUE if any argument is true."},
		"NOT":     {1, 1, fnNot, "NOT(a)", "Logical negation."},
		"ROUND":   {1, 2, fnRound, "ROUND(x, [digits])", "Rounds half away from zero; digits may be negative."},
		"INT":     {1, 1, fnInt, "INT(x)", "Rounds down to a whole number."},
		"ABS":     {1, 1, fnAbs, "ABS(x)", "Absolute value."},
		"MOD":     {2, 2, fnMod, "MOD(x, d)", "Remainder with the sign of d."},
		"CONCAT":  {1, -1, fnConcat, "CONCAT(a, ...)", "Joins values as text."},
		"LEN":     {1, 1, fnLen, "LEN(text)", "Number of characters."},
		"UPPER":   {1, 1, fnUpper, "UPPER(text)", "Upper-case text."},
		"LOWER":   {1, 1, fnLower, "LOWER(text)", "Lower-case text."},
		"TRIM":    {1, 1, fnTrim, "TRIM(text)", "Removes outer spaces."},
		"SUMIF":   {2, 3, fnSumIf, "SUMIF(range, criteria, [sum_range])", "Adds the cells whose range entry matches criteria such as \"alice\" or \">10\"."},
		"COUNTIF": {2, 2, fnCountIf, "COUNTIF(range, criteria)", "Counts the cells that match criteria."},
	}
}

// FuncHelp is one entry of the function reference.
type FuncHelp struct {
	Name, Usage, Help string
}

// Functions lists the built-in functions in alphabetical order.
func Functions() []FuncHelp {
	var names []string
	for name := range builtins {
		names = append(names, name)
	}
	sort.Strings(names)
	out := make([]FuncHelp, 0, len(names))
	for _, n := range names {
		b := builtins[n]
		out = append(out, FuncHelp{n, b.usage, b.help})
	}
	return out
}

func fnSum(ev *Evaluator, sheet int, args []Node) Value {
	its, bad := ev.items(sheet, args)
	if bad.IsError() {
		return bad
	}
	nums, bad := numbers(its)
	if bad.IsError() {
		return bad
	}
	total := Dec(0)
	for _, d := range nums {
		var err error
		if total, err = total.Add(d); err != nil {
			return ErrorValue(ErrNum)
		}
	}
	return Number(total)
}

func fnAverage(ev *Evaluator, sheet int, args []Node) Value {
	its, bad := ev.items(sheet, args)
	if bad.IsError() {
		return bad
	}
	nums, bad := numbers(its)
	if bad.IsError() {
		return bad
	}
	if len(nums) == 0 {
		return ErrorValue(ErrDiv0)
	}
	total := Dec(0)
	for _, d := range nums {
		var err error
		if total, err = total.Add(d); err != nil {
			return ErrorValue(ErrNum)
		}
	}
	return numResult(total.Div(Int(int64(len(nums)))))
}

func extreme(ev *Evaluator, sheet int, args []Node, wantMax bool) Value {
	its, bad := ev.items(sheet, args)
	if bad.IsError() {
		return bad
	}
	nums, bad := numbers(its)
	if bad.IsError() {
		return bad
	}
	if len(nums) == 0 {
		return Number(0)
	}
	best := nums[0]
	for _, d := range nums[1:] {
		if (wantMax && d > best) || (!wantMax && d < best) {
			best = d
		}
	}
	return Number(best)
}

func fnMin(ev *Evaluator, sheet int, args []Node) Value { return extreme(ev, sheet, args, false) }
func fnMax(ev *Evaluator, sheet int, args []Node) Value { return extreme(ev, sheet, args, true) }

func fnMedian(ev *Evaluator, sheet int, args []Node) Value {
	its, bad := ev.items(sheet, args)
	if bad.IsError() {
		return bad
	}
	nums, bad := numbers(its)
	if bad.IsError() {
		return bad
	}
	if len(nums) == 0 {
		return ErrorValue(ErrNum)
	}
	// Insertion sort: argument lists are small and this avoids sort.Slice.
	for i := 1; i < len(nums); i++ {
		for j := i; j > 0 && nums[j] < nums[j-1]; j-- {
			nums[j], nums[j-1] = nums[j-1], nums[j]
		}
	}
	mid := len(nums) / 2
	if len(nums)%2 == 1 {
		return Number(nums[mid])
	}
	sum, err := nums[mid-1].Add(nums[mid])
	if err != nil {
		return ErrorValue(ErrNum)
	}
	return numResult(sum.Div(Int(2)))
}

func fnCount(ev *Evaluator, sheet int, args []Node) Value {
	n := 0
	for _, a := range args {
		if rg, ok := asRange(a); ok {
			if !ev.walk(sheet, rg, true, func(_ Ref, v Value) bool {
				if v.Kind == KindNumber {
					n++
				}
				return true
			}) {
				return ErrorValue(ErrBusy)
			}
			continue
		}
		if v := ev.node(sheet, a); v.Kind != KindEmpty {
			if _, ok := numeric(v); ok {
				n++
			}
		}
	}
	return Number(Int(int64(n)))
}

func fnCountA(ev *Evaluator, sheet int, args []Node) Value {
	n := 0
	for _, a := range args {
		if rg, ok := asRange(a); ok {
			if !ev.walk(sheet, rg, true, func(_ Ref, v Value) bool {
				if v.Kind != KindEmpty {
					n++
				}
				return true
			}) {
				return ErrorValue(ErrBusy)
			}
			continue
		}
		if ev.node(sheet, a).Kind != KindEmpty {
			n++
		}
	}
	return Number(Int(int64(n)))
}

func fnIf(ev *Evaluator, sheet int, args []Node) Value {
	c := ev.node(sheet, args[0])
	if c.IsError() {
		return c
	}
	b, e := c.AsBool()
	if e != "" {
		return ErrorValue(e)
	}
	if b {
		return ev.node(sheet, args[1])
	}
	if len(args) == 3 {
		return ev.node(sheet, args[2])
	}
	return Bool(false)
}

func fnIfError(ev *Evaluator, sheet int, args []Node) Value {
	v := ev.node(sheet, args[0])
	if v.IsError() {
		return ev.node(sheet, args[1])
	}
	return v
}

func logic(ev *Evaluator, sheet int, args []Node, all bool) Value {
	its, bad := ev.items(sheet, args)
	if bad.IsError() {
		return bad
	}
	seen := false
	for _, it := range its {
		if !it.direct && it.v.Kind != KindBool && it.v.Kind != KindNumber {
			continue
		}
		b, e := it.v.AsBool()
		if e != "" {
			return ErrorValue(e)
		}
		seen = true
		if all && !b {
			return Bool(false)
		}
		if !all && b {
			return Bool(true)
		}
	}
	if !seen {
		return ErrorValue(ErrValue)
	}
	return Bool(all)
}

func fnAnd(ev *Evaluator, sheet int, args []Node) Value { return logic(ev, sheet, args, true) }
func fnOr(ev *Evaluator, sheet int, args []Node) Value  { return logic(ev, sheet, args, false) }

func fnNot(ev *Evaluator, sheet int, args []Node) Value {
	v := ev.node(sheet, args[0])
	if v.IsError() {
		return v
	}
	b, e := v.AsBool()
	if e != "" {
		return ErrorValue(e)
	}
	return Bool(!b)
}

func num1(ev *Evaluator, sheet int, n Node) (Dec, Value) {
	v := ev.node(sheet, n)
	if v.IsError() {
		return 0, v
	}
	d, e := v.AsNumber()
	if e != "" {
		return 0, ErrorValue(e)
	}
	return d, Value{}
}

func fnRound(ev *Evaluator, sheet int, args []Node) Value {
	x, bad := num1(ev, sheet, args[0])
	if bad.IsError() {
		return bad
	}
	digits := 0
	if len(args) == 2 {
		d, bad := num1(ev, sheet, args[1])
		if bad.IsError() {
			return bad
		}
		digits = int(d.Micros() / one)
	}
	return Number(x.Round(digits))
}

func fnInt(ev *Evaluator, sheet int, args []Node) Value {
	x, bad := num1(ev, sheet, args[0])
	if bad.IsError() {
		return bad
	}
	t := x.Trunc()
	if x < 0 && t != x {
		return numResult(t.Sub(Int(1)))
	}
	return Number(t)
}

func fnAbs(ev *Evaluator, sheet int, args []Node) Value {
	x, bad := num1(ev, sheet, args[0])
	if bad.IsError() {
		return bad
	}
	if x < 0 {
		return numResult(Dec(0).Sub(x))
	}
	return Number(x)
}

func fnMod(ev *Evaluator, sheet int, args []Node) Value {
	x, bad := num1(ev, sheet, args[0])
	if bad.IsError() {
		return bad
	}
	d, bad := num1(ev, sheet, args[1])
	if bad.IsError() {
		return bad
	}
	return numResult(x.Mod(d))
}

func fnConcat(ev *Evaluator, sheet int, args []Node) Value {
	its, bad := ev.items(sheet, args)
	if bad.IsError() {
		return bad
	}
	var b strings.Builder
	for _, it := range its {
		s := it.v.String()
		if b.Len()+len(s) > MaxTextLen {
			return ErrorValue(ErrValue)
		}
		b.WriteString(s)
	}
	ev.steps += b.Len() / textCostBytes
	return Text(b.String())
}

func text1(ev *Evaluator, sheet int, n Node) (string, Value) {
	v := ev.node(sheet, n)
	if v.IsError() {
		return "", v
	}
	return v.String(), Value{}
}

func fnLen(ev *Evaluator, sheet int, args []Node) Value {
	s, bad := text1(ev, sheet, args[0])
	if bad.IsError() {
		return bad
	}
	return Number(Int(int64(len([]rune(s)))))
}

func fnUpper(ev *Evaluator, sheet int, args []Node) Value {
	s, bad := text1(ev, sheet, args[0])
	if bad.IsError() {
		return bad
	}
	return Text(strings.ToUpper(s))
}

func fnLower(ev *Evaluator, sheet int, args []Node) Value {
	s, bad := text1(ev, sheet, args[0])
	if bad.IsError() {
		return bad
	}
	return Text(strings.ToLower(s))
}

func fnTrim(ev *Evaluator, sheet int, args []Node) Value {
	s, bad := text1(ev, sheet, args[0])
	if bad.IsError() {
		return bad
	}
	return Text(strings.TrimSpace(s))
}

// asRange accepts a range or a single cell as a range argument.
func asRange(n Node) (Range, bool) {
	switch x := n.(type) {
	case rangeNode:
		return x.rg, true
	case refNode:
		return Range{Sheet: x.sheet, From: x.ref, To: x.ref}, true
	}
	return Range{}, false
}

// criterion is a parsed SUMIF/COUNTIF criteria value: a leading operator
// (">=10", "<>paid") compares, anything else tests equality. It is parsed
// once per call rather than once per cell.
type criterion struct {
	op      string // "" for equality
	operand Value
}

func parseCriterion(crit Value) criterion {
	if crit.Kind != KindText {
		return criterion{"", crit}
	}
	s := crit.Text
	for _, op := range []string{">=", "<=", "<>", ">", "<", "="} {
		if strings.HasPrefix(s, op) {
			return criterion{op, Literal(s[len(op):])}
		}
	}
	return criterion{"", Literal(s)}
}

func (c criterion) matches(v Value) bool {
	if v.IsError() {
		return false
	}
	if c.op == "" {
		return v.Kind != KindEmpty && compare(v, c.operand) == 0
	}
	if c.operand.Kind == KindEmpty {
		blank := v.Kind == KindEmpty || (v.Kind == KindText && v.Text == "")
		if c.op == "=" {
			return blank
		}
		if c.op == "<>" {
			return !blank
		}
	}
	cmp := compare(v, c.operand)
	switch c.op {
	case ">=":
		return cmp >= 0
	case "<=":
		return cmp <= 0
	case "<>":
		return cmp != 0
	case ">":
		return cmp > 0
	case "<":
		return cmp < 0
	}
	return cmp == 0
}

func fnSumIf(ev *Evaluator, sheet int, args []Node) Value {
	rg, ok := asRange(args[0])
	if !ok {
		return ErrorValue(ErrValue)
	}
	critV := ev.node(sheet, args[1])
	if critV.IsError() {
		return critV
	}
	crit := parseCriterion(critV)
	sumRg := rg
	if len(args) == 3 {
		if sumRg, ok = asRange(args[2]); !ok {
			return ErrorValue(ErrValue)
		}
	}
	from := normRange(rg).From
	sumFrom := normRange(sumRg).From
	sumSheet := pick(sheet, sumRg.Sheet)
	total := Dec(0)
	var bad Value
	done := ev.walk(sheet, rg, false, func(r Ref, v Value) bool {
		if v.IsError() && v.Text == ErrRef {
			bad = v
			return false
		}
		ev.steps += len(v.Text) / textCostBytes
		if !crit.matches(v) {
			return true
		}
		target := Ref{Col: sumFrom.Col + r.Col - from.Col, Row: sumFrom.Row + r.Row - from.Row}
		sv := ev.Cell(sumSheet, target)
		if sv.IsError() {
			bad = sv
			return false
		}
		if sv.Kind == KindNumber {
			var err error
			if total, err = total.Add(sv.Num); err != nil {
				bad = ErrorValue(ErrNum)
				return false
			}
		}
		return true
	})
	if !done {
		return ErrorValue(ErrBusy)
	}
	if bad.IsError() {
		return bad
	}
	return Number(total)
}

func fnCountIf(ev *Evaluator, sheet int, args []Node) Value {
	rg, ok := asRange(args[0])
	if !ok {
		return ErrorValue(ErrValue)
	}
	critV := ev.node(sheet, args[1])
	if critV.IsError() {
		return critV
	}
	crit := parseCriterion(critV)
	n := 0
	var bad Value
	done := ev.walk(sheet, rg, false, func(_ Ref, v Value) bool {
		if v.IsError() && v.Text == ErrRef {
			bad = v
			return false
		}
		ev.steps += len(v.Text) / textCostBytes
		if crit.matches(v) {
			n++
		}
		return true
	})
	if !done {
		return ErrorValue(ErrBusy)
	}
	if bad.IsError() {
		return bad
	}
	return Number(Int(int64(n)))
}
