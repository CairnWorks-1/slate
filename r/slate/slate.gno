// Package slate is a realm of shared, on-chain spreadsheets.
//
// Anyone can open a sheet. Cells hold numbers, text or formulas such as
// =SUM(D2:D9). The realm evaluates formulas itself, with the deterministic
// engine in gno.land/p/.../formula, and renders every sheet as a table in
// gnoweb. Sheets can read each other (=#2!B4), other realms can read any
// computed value through Value and Number, and an owner can freeze a sheet
// so it becomes a permanent record.
package slate

import (
	"chain"
	"chain/runtime"
	"sort"
	"strconv"
	"strings"

	"gno.land/p/g13ny087ul4uk80mu6gysvzagnf7wn4tzwzz0j2h/formula"
	"gno.land/p/nt/avl/v0"
)

// Limits keep every sheet small enough to render inside a query's gas.
const (
	MaxCols     = 26 // A..Z
	MaxRows     = 99
	MaxCells    = 600
	MaxInputLen = 256
	MaxTitleLen = 80
	MaxEditors  = 32
	logSize     = 30
)

// Cell is one stored input. Values are never stored; they are computed
// from inputs whenever someone reads the sheet.
type Cell struct {
	Input string
	By    address
	At    int64 // block height of the last change
}

// Edit is one entry of a sheet's change log.
type Edit struct {
	Ref   string
	Input string
	By    address
	At    int64
}

// Sheet is a grid of cells with an owner and an access policy. Cells and
// editors live in maps rather than avl trees: a sheet is capped at 600
// cells, and below a few hundred entries a map costs far less storage
// deposit per entry, which keeps creating a sheet cheap.
type Sheet struct {
	id      int
	title   string
	owner   address
	open    bool // anyone may edit
	frozen  bool // nobody may edit, forever
	created int64
	updated int64
	edits   int
	editors map[address]bool
	cells   map[int]Cell // cellKey -> Cell
	cols    int          // used width
	rows    int          // used height
	formats map[int]int
	log     []Edit // newest last, at most logSize
}

var (
	sheets avl.Tree // sheetKey(id) -> *Sheet
	lastID int
)

func sheetKey(id int) string {
	s := strconv.Itoa(id)
	for len(s) < 8 {
		s = "0" + s
	}
	return s
}

// cellKey numbers cells in row-major order. Integer keys are cheaper than
// strings in both gas and storage.
func cellKey(r formula.Ref) int { return r.Row*100 + r.Col }

func refFromKey(k int) formula.Ref { return formula.Ref{Col: k % 100, Row: k / 100} }

func getSheet(id int) *Sheet {
	v := sheets.Get(sheetKey(id))
	if v == nil {
		return nil
	}
	return v.(*Sheet)
}

func mustSheet(id int) *Sheet {
	s := getSheet(id)
	if s == nil {
		panic("slate: no sheet #" + strconv.Itoa(id))
	}
	return s
}

func parseCellRef(ref string) formula.Ref {
	r, err := formula.ParseRef(ref)
	if err != nil {
		panic("slate: bad cell reference " + strconv.Quote(ref) + " (use A1 to Z99)")
	}
	if r.Col >= MaxCols || r.Row >= MaxRows {
		panic("slate: " + r.String() + " is outside the sheet (A1 to Z99)")
	}
	return r
}

func checkTitle(title string) string {
	title = strings.TrimSpace(title)
	if title == "" {
		panic("slate: title is empty")
	}
	if len(title) > MaxTitleLen {
		panic("slate: title is longer than " + strconv.Itoa(MaxTitleLen) + " bytes")
	}
	return title
}

func (s *Sheet) canEdit(addr address) bool {
	if s.frozen {
		return false
	}
	return s.open || addr == s.owner || s.editors[addr]
}

func (s *Sheet) mustEdit(addr address) {
	if s.frozen {
		panic("slate: sheet #" + strconv.Itoa(s.id) + " is frozen")
	}
	if !s.canEdit(addr) {
		panic("slate: " + addr.String() + " may not edit sheet #" + strconv.Itoa(s.id))
	}
}

func (s *Sheet) mustOwn(addr address) {
	if addr != s.owner {
		panic("slate: only the owner of sheet #" + strconv.Itoa(s.id) + " can do that")
	}
}

// mustOwnLive is mustOwn for settings that a frozen sheet keeps forever.
func (s *Sheet) mustOwnLive(addr address) {
	s.mustOwn(addr)
	if s.frozen {
		panic("slate: sheet #" + strconv.Itoa(s.id) + " is frozen")
	}
}

func emitChange(id int, change string) {
	chain.Emit("SheetChanged", "id", strconv.Itoa(id), "change", change)
}

// cell returns a copy of the stored cell, or nil if it is empty.
func (s *Sheet) cell(r formula.Ref) *Cell {
	c, ok := s.cells[cellKey(r)]
	if !ok {
		return nil
	}
	return &c
}

// sortedKeys returns the cell keys in row-major order.
func (s *Sheet) sortedKeys() []int {
	keys := make([]int, 0, len(s.cells))
	for k := range s.cells {
		keys = append(keys, k)
	}
	sort.Ints(keys)
	return keys
}

// put validates and stores one input. An empty input clears the cell.
func (s *Sheet) put(r formula.Ref, input string, by address) {
	if len(input) > MaxInputLen {
		panic("slate: input for " + r.String() + " is longer than " + strconv.Itoa(MaxInputLen) + " bytes")
	}
	if strings.ContainsAny(input, "\n\r") {
		panic("slate: input for " + r.String() + " contains a line break")
	}
	if err := formula.Check(input); err != nil {
		panic("slate: " + r.String() + ": " + err.Error())
	}
	h := runtime.ChainHeight()
	key := cellKey(r)
	if strings.TrimSpace(input) == "" {
		if _, had := s.cells[key]; had {
			delete(s.cells, key)
			if r.Col+1 == s.cols || r.Row+1 == s.rows {
				s.recomputeBounds()
			}
		}
	} else {
		if _, had := s.cells[key]; !had && len(s.cells) >= MaxCells {
			panic("slate: sheet #" + strconv.Itoa(s.id) + " is full (" + strconv.Itoa(MaxCells) + " cells)")
		}
		s.cells[key] = Cell{Input: input, By: by, At: h}
		if r.Col+1 > s.cols {
			s.cols = r.Col + 1
		}
		if r.Row+1 > s.rows {
			s.rows = r.Row + 1
		}
	}
	s.edits++
	s.updated = h
	if len(s.log) >= logSize {
		// Copy rather than reslice, so dropped entries leave storage.
		s.log = append([]Edit(nil), s.log[len(s.log)-logSize+1:]...)
	}
	s.log = append(s.log, Edit{Ref: r.String(), Input: input, By: by, At: h})
}

func (s *Sheet) recomputeBounds() {
	s.cols, s.rows = 0, 0
	for k := range s.cells {
		r := refFromKey(k)
		if r.Col+1 > s.cols {
			s.cols = r.Col + 1
		}
		if r.Row+1 > s.rows {
			s.rows = r.Row + 1
		}
	}
}

func newSheet(owner address, title string, open bool) *Sheet {
	lastID++
	h := runtime.ChainHeight()
	s := &Sheet{
		id:      lastID,
		title:   checkTitle(title),
		owner:   owner,
		open:    open,
		created: h,
		updated: h,
		formats: map[int]int{},
		editors: map[address]bool{},
		cells:   map[int]Cell{},
	}
	sheets.Set(sheetKey(s.id), s)
	chain.Emit("SheetCreated", "id", strconv.Itoa(s.id), "owner", owner.String())
	return s
}

// NewSheet creates an empty sheet owned by the caller and returns its
// number. With open set, anyone may edit it; otherwise only the owner and
// the editors they add.
func NewSheet(cur realm, title string, open bool) int {
	return newSheet(cur.Previous().Address(), title, open).id
}

// NewFromTemplate creates a sheet pre-filled from a template: "tab" (split
// a tavern bill), "budget" (a small treasury plan) or "league" (a darts
// scoreboard). An empty title uses the template's own.
func NewFromTemplate(cur realm, template, title string) int {
	t, ok := findTemplate(template)
	if !ok {
		panic("slate: unknown template " + strconv.Quote(template) + " (try tab, budget or league)")
	}
	if strings.TrimSpace(title) == "" {
		title = t.title
	}
	caller := cur.Previous().Address()
	s := newSheet(caller, title, t.open)
	applyBatch(s, t.cells, caller)
	for col, digits := range t.formats {
		s.formats[col] = digits
	}
	// One history line for the whole template instead of one per cell,
	// which keeps the storage deposit of a new sheet low.
	s.log = []Edit{{Input: "(filled from the " + t.name + " template)", By: caller, At: s.updated}}
	s.edits = 1
	return s.id
}

// SetCell stores input in one cell: a number ("12.5", "15%"), text, TRUE
// or FALSE, or a formula starting with "=". Formulas are checked before
// they are stored. An empty input clears the cell.
func SetCell(cur realm, id int, ref, input string) {
	s := mustSheet(id)
	caller := cur.Previous().Address()
	s.mustEdit(caller)
	r := parseCellRef(ref)
	s.put(r, input, caller)
	chain.Emit("CellSet", "id", strconv.Itoa(id), "ref", r.String())
}

// ClearCell empties one cell.
func ClearCell(cur realm, id int, ref string) {
	s := mustSheet(id)
	caller := cur.Previous().Address()
	s.mustEdit(caller)
	r := parseCellRef(ref)
	s.put(r, "", caller)
	chain.Emit("CellSet", "id", strconv.Itoa(id), "ref", r.String())
}

// SetCells applies several assignments in one transaction. Each line (or
// ";"-separated entry outside double quotes) reads "REF: input", for
// example "A1: Ale; B1: 6.50; C1: =B1*2". Either all entries apply or none.
func SetCells(cur realm, id int, batch string) {
	s := mustSheet(id)
	caller := cur.Previous().Address()
	s.mustEdit(caller)
	n := applyBatch(s, batch, caller)
	chain.Emit("CellsSet", "id", strconv.Itoa(id), "count", strconv.Itoa(n))
}

func applyBatch(s *Sheet, batch string, by address) int {
	entries := splitBatch(batch)
	if len(entries) == 0 {
		panic("slate: nothing to set")
	}
	if len(entries) > 100 {
		panic("slate: at most 100 entries per batch")
	}
	for _, e := range entries {
		i := strings.IndexByte(e, ':')
		if i < 0 {
			panic("slate: batch entry " + strconv.Quote(e) + " should look like \"A1: value\"")
		}
		r := parseCellRef(e[:i])
		input := e[i+1:]
		if strings.HasPrefix(input, " ") {
			input = input[1:]
		}
		s.put(r, input, by)
	}
	return len(entries)
}

// splitBatch splits on newlines, and on ";" outside double quotes.
func splitBatch(batch string) []string {
	var out []string
	var cur strings.Builder
	inQuote := false
	flush := func() {
		if e := strings.TrimSpace(cur.String()); e != "" {
			out = append(out, e)
		}
		cur.Reset()
	}
	for i := 0; i < len(batch); i++ {
		c := batch[i]
		switch {
		case c == '"':
			inQuote = !inQuote
			cur.WriteByte(c)
		case c == '\n' || c == '\r':
			inQuote = false
			flush()
		case c == ';' && !inQuote:
			flush()
		default:
			cur.WriteByte(c)
		}
	}
	flush()
	return out
}

// SetFormat shows the numbers of a column with a fixed number of decimals
// and thousands separators (digits 0 to 6). Use -1 to go back to plain.
func SetFormat(cur realm, id int, col string, digits int) {
	s := mustSheet(id)
	s.mustEdit(cur.Previous().Address())
	r := parseCellRef(col + "1")
	if digits < -1 || digits > formula.Scale {
		panic("slate: digits must be between -1 and 6")
	}
	if digits == -1 {
		delete(s.formats, r.Col)
	} else {
		s.formats[r.Col] = digits
	}
	emitChange(id, "format")
}

// Rename changes a sheet's title. Owner only.
func Rename(cur realm, id int, title string) {
	s := mustSheet(id)
	s.mustOwnLive(cur.Previous().Address())
	s.title = checkTitle(title)
	emitChange(id, "title")
}

// SetOpen lets anyone edit (true) or only the owner and editors (false).
func SetOpen(cur realm, id int, open bool) {
	s := mustSheet(id)
	s.mustOwnLive(cur.Previous().Address())
	s.open = open
	emitChange(id, "access")
}

// AddEditor allows an address (a user or a realm) to edit. Owner only.
func AddEditor(cur realm, id int, editor address) {
	s := mustSheet(id)
	s.mustOwnLive(cur.Previous().Address())
	if !editor.IsValid() {
		panic("slate: invalid address")
	}
	if !s.editors[editor] && len(s.editors) >= MaxEditors {
		panic("slate: too many editors")
	}
	s.editors[editor] = true
	emitChange(id, "editors")
}

// RemoveEditor revokes an editor. Owner only.
func RemoveEditor(cur realm, id int, editor address) {
	s := mustSheet(id)
	s.mustOwnLive(cur.Previous().Address())
	delete(s.editors, editor)
	emitChange(id, "editors")
}

// TransferOwnership hands a sheet to another address. Owner only.
func TransferOwnership(cur realm, id int, newOwner address) {
	s := mustSheet(id)
	s.mustOwn(cur.Previous().Address())
	if !newOwner.IsValid() {
		panic("slate: invalid address")
	}
	s.owner = newOwner
	chain.Emit("SheetTransferred", "id", strconv.Itoa(id), "owner", newOwner.String())
}

// Freeze makes a sheet read-only forever, so its cells (and every value
// computed only from frozen sheets) become a permanent record. Owner only.
func Freeze(cur realm, id int) {
	s := mustSheet(id)
	s.mustOwnLive(cur.Previous().Address())
	s.frozen = true
	s.updated = runtime.ChainHeight()
	chain.Emit("SheetFrozen", "id", strconv.Itoa(id))
}

// ---- read API, callable from other realms and from queries ----

// source adapts the stored sheets to formula.Source. It caches sheet
// lookups for the life of one Evaluator, so a page reads each sheet from
// the tree once instead of once per cell.
type source struct {
	sheets map[int]*Sheet
}

func (src *source) sheet(id int) *Sheet {
	s, ok := src.sheets[id]
	if !ok {
		s = getSheet(id)
		src.sheets[id] = s
	}
	return s
}

func (src *source) Bounds(id int) (int, int, bool) {
	s := src.sheet(id)
	if s == nil {
		return 0, 0, false
	}
	return s.cols, s.rows, true
}

func (src *source) Input(id int, r formula.Ref) string {
	s := src.sheet(id)
	if s == nil {
		return ""
	}
	return s.input(r)
}

// input returns the raw input of a cell, "" if it is empty or off the sheet.
func (s *Sheet) input(r formula.Ref) string {
	if r.Col >= MaxCols || r.Row >= MaxRows {
		return ""
	}
	return s.cells[cellKey(r)].Input
}

// newEval returns an Evaluator over the realm's sheets. Each page uses one,
// so the whole page shares a single work budget.
func newEval() *formula.Evaluator {
	return formula.NewEvaluator(&source{sheets: map[int]*Sheet{}})
}

func valueOf(id int, ref string) formula.Value {
	if getSheet(id) == nil {
		return formula.ErrorValue(formula.ErrRef)
	}
	r, err := formula.ParseRef(ref)
	if err != nil {
		return formula.ErrorValue(formula.ErrRef)
	}
	return newEval().Cell(id, r)
}

// Value returns the computed value of a cell as display text, for example
// "47.75", "TRUE", "Ale" or "#DIV/0!".
func Value(id int, ref string) string {
	return valueOf(id, ref).String()
}

// Number returns a cell's numeric value in millionths (the same unit as
// ugnot when the sheet counts GNOT), and false if the cell is not a number.
func Number(id int, ref string) (int64, bool) {
	v := valueOf(id, ref)
	if v.Kind != formula.KindNumber {
		return 0, false
	}
	return v.Num.Micros(), true
}

// Input returns the raw input of a cell ("" if empty or unknown).
func Input(id int, ref string) string {
	r, err := formula.ParseRef(ref)
	s := getSheet(id)
	if err != nil || s == nil {
		return ""
	}
	return s.input(r)
}

// Eval evaluates a formula against a sheet without storing anything.
func Eval(id int, expr string) string {
	if getSheet(id) == nil {
		return formula.ErrRef
	}
	if !formula.IsFormula(expr) {
		expr = "=" + expr
	}
	return newEval().Eval(id, expr).String()
}

// Info describes a sheet.
func Info(id int) (title string, owner address, frozen bool, ok bool) {
	s := getSheet(id)
	if s == nil {
		return "", "", false, false
	}
	return s.title, s.owner, s.frozen, true
}

// CanEdit reports whether addr may currently edit the sheet.
func CanEdit(id int, addr address) bool {
	s := getSheet(id)
	return s != nil && s.canEdit(addr)
}

// SheetCount returns how many sheets exist.
func SheetCount() int { return sheets.Size() }
