package slate

import (
	"strconv"
	"strings"
	"testing"

	"gno.land/p/g13ny087ul4uk80mu6gysvzagnf7wn4tzwzz0j2h/formula"
	"gno.land/p/nt/testutils/v0"
	"gno.land/p/nt/uassert/v0"
)

func ref(s string) formula.Ref {
	r, err := formula.ParseRef(s)
	if err != nil {
		panic(err)
	}
	return r
}

func TestBoundsAndClear(t *testing.T) {
	who := testutils.TestAddress("bounds")
	s := newSheet(who, "Bounds", true)
	s.put(ref("B2"), "5", who)
	s.put(ref("Z99"), "=B2*2", who)
	uassert.Equal(t, 26, s.cols)
	uassert.Equal(t, 99, s.rows)
	uassert.Equal(t, "10", Value(s.id, "Z99"))
	s.put(ref("Z99"), "", who)
	uassert.Equal(t, 2, s.cols)
	uassert.Equal(t, 2, s.rows)
	uassert.Equal(t, "", Value(s.id, "Z99"))
	s.put(ref("B2"), "  ", who)
	uassert.Equal(t, 0, len(s.cells))
	uassert.Equal(t, 0, s.cols)
	uassert.Equal(t, 4, s.edits)
	uassert.Equal(t, 4, len(s.log))
}

func TestLogIsCapped(t *testing.T) {
	who := testutils.TestAddress("busy")
	s := newSheet(who, "Busy", true)
	for i := 0; i < logSize+5; i++ {
		s.put(ref("A1"), "v"+strings.Repeat("i", i%3), who)
	}
	uassert.Equal(t, logSize, len(s.log))
	uassert.Equal(t, logSize+5, s.edits)
	uassert.Equal(t, "A1", s.log[logSize-1].Ref)
}

func TestCellKeysSortRowMajor(t *testing.T) {
	uassert.Equal(t, 0, cellKey(ref("A1")))
	uassert.Equal(t, 125, cellKey(ref("Z2")))
	uassert.Equal(t, 9800, cellKey(ref("A99")))
	uassert.True(t, cellKey(ref("Z1")) < cellKey(ref("A2")))
	uassert.Equal(t, "Z2", refFromKey(125).String())
}

func TestSplitBatch(t *testing.T) {
	got := splitBatch("A1: x; B1: =\"a;b\"\nC1: 3;;\r\n D1: 4 ")
	uassert.Equal(t, 4, len(got))
	uassert.Equal(t, "B1: =\"a;b\"", got[1])
	uassert.Equal(t, "D1: 4", got[3])
}

func TestFull(t *testing.T) {
	who := testutils.TestAddress("full")
	s := newSheet(who, "Full", true)
	for i := 0; i < MaxCells; i++ {
		s.put(formula.Ref{Col: i % MaxCols, Row: i / MaxCols}, "1", who)
	}
	defer func() {
		r := recover()
		uassert.True(t, r != nil && strings.Contains(r.(string), "is full"))
	}()
	s.put(ref("A99"), "1", who)
}

func TestTemplatesUseLittleBudget(t *testing.T) {
	who := testutils.TestAddress("budget")
	for _, tpl := range templates {
		s := newSheet(who, tpl.title, true)
		applyBatch(s, tpl.cells, who)
		ev := newEval()
		s.table(ev, false)
		s.chartColumn(ev)
		uassert.True(t, !ev.Exhausted(), tpl.name)
		uassert.True(t, ev.Steps() < formula.DefaultMaxSteps/5, tpl.name+": "+strconv.Itoa(ev.Steps())+" steps")
	}
}
