package formula

// Source is the grid an Evaluator reads. Sheets are numbered from 1; a
// formula's own sheet is passed explicitly, so "#0" never reaches a Source.
type Source interface {
	// Bounds returns how many columns and rows of the sheet are in use, and
	// whether the sheet exists. Ranges are clipped to these bounds.
	Bounds(sheet int) (cols, rows int, ok bool)
	// Input returns the raw text stored in a cell, or "" if it is empty.
	Input(sheet int, r Ref) string
}

const (
	// DefaultMaxSteps is the work budget of one Evaluator. Every expression
	// node, every cell a range visits, every literal read and every byte of
	// formula source parsed costs steps, so the gas of a Render stays
	// bounded whatever the sheet holds. Measured at 30 to 50 thousand gas
	// per step, the default keeps evaluation under about 1 billion gas, a
	// third of a gno.land query's 3 billion.
	DefaultMaxSteps = 20000
	// maxEvalDepth caps how deep a chain of cell references may go.
	maxEvalDepth = 200
	// parseCost is the step charge per byte of formula source.
	parseCost = 2
	// literalCost is the step charge for reading a stored literal.
	literalCost = 3
	// textCostBytes: string work costs one extra step per this many bytes.
	textCostBytes = 16
	// MaxTextLen caps a computed text value; longer results are #VALUE!.
	// Without it, a few cells of =A1&A1 would double a string past any
	// memory or gas limit.
	MaxTextLen = 1024
	// maxSheet bounds sheet numbers in references, so memo keys never
	// overflow.
	maxSheet = 999999999
)

// kindPending marks a memo entry whose cell is being evaluated, which is
// how a reference loop is detected.
const kindPending Kind = -1

type dims struct {
	cols, rows int
	ok         bool
}

// Evaluator computes cell values with memoisation and cycle detection. It
// is cheap to create; make a new one whenever the underlying cells change.
type Evaluator struct {
	src      Source
	memo     map[int]Value // packed sheet/row/col -> value, or kindPending while computing
	dims     map[int]dims  // sheet -> cached Bounds
	steps    int
	depth    int
	MaxSteps int
}

// NewEvaluator returns an Evaluator over src.
func NewEvaluator(src Source) *Evaluator {
	return &Evaluator{
		src:      src,
		memo:     map[int]Value{},
		dims:     map[int]dims{},
		MaxSteps: DefaultMaxSteps,
	}
}

// Steps reports how much of the work budget has been used so far.
func (ev *Evaluator) Steps() int { return ev.steps }

// Exhausted reports whether the work budget has run out. Values computed
// after that point are #BUSY!.
func (ev *Evaluator) Exhausted() bool { return ev.steps > ev.MaxSteps }

// charge spends n steps and reports whether the budget still holds.
func (ev *Evaluator) charge(n int) bool {
	ev.steps += n
	return ev.steps <= ev.MaxSteps
}

// bounds is Source.Bounds, cached for the life of the Evaluator.
func (ev *Evaluator) bounds(sheet int) (int, int, bool) {
	if d, ok := ev.dims[sheet]; ok {
		return d.cols, d.rows, d.ok
	}
	cols, rows, ok := ev.src.Bounds(sheet)
	ev.dims[sheet] = dims{cols, rows, ok}
	return cols, rows, ok
}

// Cell returns the value of one cell.
func (ev *Evaluator) Cell(sheet int, r Ref) Value {
	if r.Col < 0 || r.Col >= MaxCols || r.Row < 0 || r.Row >= MaxRows {
		return Value{} // off the grid, e.g. a SUMIF sum range pushed past ZZ
	}
	// One packed int key: integer map keys cost far less gas than strings.
	key := (sheet*MaxRows+r.Row)*MaxCols + r.Col
	if v, ok := ev.memo[key]; ok {
		if v.Kind == kindPending {
			return ErrorValue(ErrCycle)
		}
		return v
	}
	if _, _, ok := ev.bounds(sheet); !ok {
		return ErrorValue(ErrRef)
	}
	input := ev.src.Input(sheet, r)
	if input == "" {
		ev.memo[key] = Value{}
		return Value{}
	}
	if ev.depth >= maxEvalDepth {
		return ErrorValue(ErrBusy)
	}
	ev.memo[key] = Value{Kind: kindPending}
	ev.depth++
	v := ev.eval(sheet, input)
	ev.depth--
	ev.memo[key] = v
	return v
}

// Eval computes raw input (a literal or a "=" formula) as if it were a cell
// on the given sheet, without storing anything. It powers formula previews.
func (ev *Evaluator) Eval(sheet int, input string) Value {
	return ev.eval(sheet, input)
}

// Deps is the package-level Deps, charged to the work budget. It returns
// nil once the budget has run out.
func (ev *Evaluator) Deps(input string) []Range {
	if !IsFormula(input) || !ev.charge(parseCost*len(input)) {
		return nil
	}
	return Deps(input)
}

func (ev *Evaluator) eval(sheet int, input string) Value {
	if !IsFormula(input) {
		if !ev.charge(literalCost + len(input)/textCostBytes) {
			return ErrorValue(ErrBusy)
		}
		return Literal(input)
	}
	if !ev.charge(parseCost * len(input)) {
		return ErrorValue(ErrBusy)
	}
	n, err := Parse(input)
	if err != nil {
		return ErrorValue(ErrParse)
	}
	return ev.node(sheet, n)
}

func pick(own, sheet int) int {
	if sheet == 0 {
		return own
	}
	return sheet
}

func (ev *Evaluator) node(sheet int, n Node) Value {
	if !ev.charge(1) {
		return ErrorValue(ErrBusy)
	}
	switch x := n.(type) {
	case numNode:
		return Number(x.v)
	case strNode:
		return Text(x.s)
	case boolNode:
		return Bool(x.b)
	case refNode:
		return ev.Cell(pick(sheet, x.sheet), x.ref)
	case rangeNode:
		// A bare range where one value is expected.
		return ErrorValue(ErrValue)
	case percentNode:
		v := ev.node(sheet, x.x)
		d, e := v.AsNumber()
		if e != "" {
			return ErrorValue(e)
		}
		return numResult(d.Div(Int(100)))
	case unaryNode:
		v := ev.node(sheet, x.x)
		d, e := v.AsNumber()
		if e != "" {
			return ErrorValue(e)
		}
		if x.op == "-" {
			return Number(d.Neg())
		}
		return Number(d)
	case binaryNode:
		return ev.binary(sheet, x)
	case callNode:
		return builtins[x.name].fn(ev, sheet, x.args)
	}
	return ErrorValue(ErrValue)
}

func numResult(d Dec, err error) Value {
	if err == errDivZero {
		return ErrorValue(ErrDiv0)
	}
	if err != nil {
		return ErrorValue(ErrNum)
	}
	return Number(d)
}

func (ev *Evaluator) binary(sheet int, x binaryNode) Value {
	l := ev.node(sheet, x.l)
	if l.IsError() {
		return l
	}
	r := ev.node(sheet, x.r)
	if r.IsError() {
		return r
	}
	if l.Kind == KindText || r.Kind == KindText {
		ev.steps += (len(l.Text) + len(r.Text)) / textCostBytes
	}
	switch x.op {
	case "&":
		ls, rs := l.String(), r.String()
		if len(ls)+len(rs) > MaxTextLen {
			return ErrorValue(ErrValue)
		}
		return Text(ls + rs)
	case "=", "<>", "<", "<=", ">", ">=":
		c := compare(l, r)
		switch x.op {
		case "=":
			return Bool(c == 0)
		case "<>":
			return Bool(c != 0)
		case "<":
			return Bool(c < 0)
		case "<=":
			return Bool(c <= 0)
		case ">":
			return Bool(c > 0)
		}
		return Bool(c >= 0)
	}
	a, e := l.AsNumber()
	if e != "" {
		return ErrorValue(e)
	}
	b, e := r.AsNumber()
	if e != "" {
		return ErrorValue(e)
	}
	switch x.op {
	case "+":
		return numResult(a.Add(b))
	case "-":
		return numResult(a.Sub(b))
	case "*":
		return numResult(a.Mul(b))
	case "/":
		return numResult(a.Div(b))
	case "^":
		return pow(a, b)
	}
	return ErrorValue(ErrValue)
}

func pow(base, exp Dec) Value {
	if exp.Trunc() != exp {
		return ErrorValue(ErrNum) // only whole exponents
	}
	n := exp.Micros() / one
	if n > 64 || n < -64 {
		return ErrorValue(ErrNum)
	}
	neg := n < 0
	if neg {
		n = -n
	}
	acc := Int(1)
	for i := int64(0); i < n; i++ {
		var err error
		acc, err = acc.Mul(base)
		if err != nil {
			return ErrorValue(ErrNum)
		}
	}
	if neg {
		return numResult(Int(1).Div(acc))
	}
	return Number(acc)
}

// compare orders two non-error values. Numbers (and empty/booleans)
// compare numerically, text compares case-insensitively, numeric text
// compares as a number, and any number sorts before any other text.
func compare(a, b Value) int {
	an, aok := numeric(a)
	bn, bok := numeric(b)
	if aok && bok {
		return an.Cmp(bn)
	}
	if aok && b.Kind == KindText && a.Kind != KindEmpty {
		return -1
	}
	if bok && a.Kind == KindText && b.Kind != KindEmpty {
		return 1
	}
	return foldCompare(a.String(), b.String())
}

// foldCompare orders two strings ignoring ASCII case. A byte loop costs a
// fraction of the gas of strings.ToLower on both sides.
func foldCompare(a, b string) int {
	n := len(a)
	if len(b) < n {
		n = len(b)
	}
	for i := 0; i < n; i++ {
		x, y := a[i], b[i]
		if x >= 'A' && x <= 'Z' {
			x += 'a' - 'A'
		}
		if y >= 'A' && y <= 'Z' {
			y += 'a' - 'A'
		}
		if x != y {
			if x < y {
				return -1
			}
			return 1
		}
	}
	switch {
	case len(a) < len(b):
		return -1
	case len(a) > len(b):
		return 1
	}
	return 0
}

func numeric(v Value) (Dec, bool) {
	switch v.Kind {
	case KindNumber:
		return v.Num, true
	case KindBool:
		if v.Bool {
			return Int(1), true
		}
		return 0, true
	case KindEmpty:
		return 0, true
	case KindText:
		if d, err := ParseDec(v.Text); err == nil {
			return d, true
		}
	}
	return 0, false
}

// item is one argument value, flagged with whether it came straight from
// an expression (direct) or from a cell or range reference. As in other
// spreadsheets, references only contribute real numbers to aggregates.
type item struct {
	v      Value
	direct bool
}

// items evaluates function arguments, expanding ranges cell by cell. It
// stops at the first error.
func (ev *Evaluator) items(sheet int, args []Node) ([]item, Value) {
	var out []item
	for _, a := range args {
		if rg, ok := asRange(a); ok {
			var bad Value
			if !ev.walk(sheet, rg, true, func(_ Ref, v Value) bool {
				if v.IsError() {
					bad = v
					return false
				}
				out = append(out, item{v, false})
				return true
			}) {
				return nil, ErrorValue(ErrBusy)
			}
			if bad.IsError() {
				return nil, bad
			}
			continue
		}
		v := ev.node(sheet, a)
		if v.IsError() {
			return nil, v
		}
		out = append(out, item{v, true})
	}
	return out, Value{}
}

// walk visits every cell of a range that lies within the sheet's used
// bounds, row by row, spending one step per cell. With skipEmpty, blank
// cells are not passed to fn. Returning false from fn stops the walk. walk
// returns false if the budget ran out first.
func (ev *Evaluator) walk(own int, rg Range, skipEmpty bool, fn func(Ref, Value) bool) bool {
	sheet := pick(own, rg.Sheet)
	cols, rows, ok := ev.bounds(sheet)
	if !ok {
		fn(rg.From, ErrorValue(ErrRef))
		return true
	}
	n := normRange(rg)
	lastRow := n.To.Row
	if lastRow > rows-1 {
		lastRow = rows - 1
	}
	lastCol := n.To.Col
	if lastCol > cols-1 {
		lastCol = cols - 1
	}
	for row := n.From.Row; row <= lastRow; row++ {
		for col := n.From.Col; col <= lastCol; col++ {
			ev.steps++
			if ev.steps > ev.MaxSteps {
				return false
			}
			r := Ref{Col: col, Row: row}
			v := ev.Cell(sheet, r)
			if v.Kind == KindEmpty {
				if skipEmpty {
					continue
				}
			} else {
				ev.steps += 2 // handing a value on costs more than skipping a blank
			}
			if !fn(r, v) {
				return true
			}
		}
	}
	return true
}

// numbers collects the numeric arguments the way spreadsheet aggregates
// do: inside ranges only real numbers count, while direct arguments are
// coerced and must be numeric.
func numbers(items []item) ([]Dec, Value) {
	var out []Dec
	for _, it := range items {
		if !it.direct {
			if it.v.Kind == KindNumber {
				out = append(out, it.v.Num)
			}
			continue
		}
		d, e := it.v.AsNumber()
		if e != "" {
			return nil, ErrorValue(e)
		}
		out = append(out, d)
	}
	return out, Value{}
}
