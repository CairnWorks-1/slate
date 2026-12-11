package formula

// grid is an in-memory Source for tests: sheets[id][ref] = input.
type grid struct {
	sheets map[int]map[string]string
}

func newGrid() *grid { return &grid{sheets: map[int]map[string]string{1: {}}} }

func (g *grid) set(sheet int, ref, input string) *grid {
	if g.sheets[sheet] == nil {
		g.sheets[sheet] = map[string]string{}
	}
	g.sheets[sheet][ref] = input
	return g
}

func (g *grid) Bounds(sheet int) (int, int, bool) {
	cells, ok := g.sheets[sheet]
	if !ok {
		return 0, 0, false
	}
	cols, rows := 0, 0
	for k := range cells {
		r, err := ParseRef(k)
		if err != nil {
			continue
		}
		if r.Col+1 > cols {
			cols = r.Col + 1
		}
		if r.Row+1 > rows {
			rows = r.Row + 1
		}
	}
	return cols, rows, true
}

func (g *grid) Input(sheet int, r Ref) string {
	return g.sheets[sheet][r.String()]
}

// val evaluates ref on sheet 1 and returns its display string.
func (g *grid) val(ref string) string {
	r, err := ParseRef(ref)
	if err != nil {
		panic(err)
	}
	return NewEvaluator(g).Cell(1, r).String()
}

// expr evaluates a formula against sheet 1.
func (g *grid) expr(f string) string {
	return NewEvaluator(g).Eval(1, f).String()
}
