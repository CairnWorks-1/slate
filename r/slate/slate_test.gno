package slate_test

import (
	"strconv"
	"strings"
	"testing"

	"gno.land/p/nt/testutils/v0"
	"gno.land/p/nt/uassert/v0"
	"gno.land/p/nt/urequire/v0"

	"gno.land/r/g13ny087ul4uk80mu6gysvzagnf7wn4tzwzz0j2h/slate"
)

var (
	alice = testutils.TestAddress("alice")
	bob   = testutils.TestAddress("bob")
	carol = testutils.TestAddress("carol")
)

func itoa(n int) string { return strconv.Itoa(n) }

// testing.SetRealm applies to the calling frame, so tests call it inline
// rather than through a helper.

func TestTavernTab(cur realm, t *testing.T) {
	testing.SetRealm(testing.NewUserRealm(alice))
	id := slate.NewFromTemplate(cross(cur), "tab", "")
	urequire.True(t, id > 0)

	checks := map[string]string{
		"D2": "19.5", "D8": "65.5", "D9": "6.55", "D10": "72.05",
		"D13": "30.25", "D14": "28.33", "D15": "13.47", "D16": "balanced", "A2": "Mushroom ale",
	}
	for ref, want := range checks {
		uassert.Equal(t, want, slate.Value(id, ref), ref)
	}
	micros, ok := slate.Number(id, "D10")
	uassert.True(t, ok)
	uassert.Equal(t, int64(72050000), micros)
	_, ok = slate.Number(id, "A2")
	uassert.False(t, ok, "text is not a number")
	uassert.Equal(t, "=B2*C2", slate.Input(id, "d2"))
	uassert.Equal(t, "144.1", slate.Eval(id, "D10*2"))
	uassert.Equal(t, "#REF!", slate.Eval(4242, "1+1"))

	// The tab is open: bob adds a round and every total follows.
	testing.SetRealm(testing.NewUserRealm(bob))
	slate.SetCells(cross(cur), id, "A7: Pie; B7: 1; C7: 5; D7: =B7*C7; E7: bob")
	uassert.Equal(t, "65.5", slate.Value(id, "D8"), "row 7 is outside SUM(D2:D6)")
	slate.SetCell(cross(cur), id, "D8", "=SUM(D2:D7)")
	slate.SetCell(cross(cur), id, "B14", "=SUMIF(E2:E7, A14, D2:D7)")
	uassert.Equal(t, "70.5", slate.Value(id, "D8"))
	uassert.Equal(t, "77.55", slate.Value(id, "D10"))
	uassert.Equal(t, "balanced", slate.Value(id, "D16"))

	title, owner, frozen, found := slate.Info(id)
	uassert.Equal(t, "Gnome Tavern tab", title)
	uassert.Equal(t, alice.String(), owner.String())
	uassert.False(t, frozen)
	uassert.True(t, found)
}

func TestPermissionsAndFreeze(cur realm, t *testing.T) {
	testing.SetRealm(testing.NewUserRealm(alice))
	id := slate.NewFromTemplate(cross(cur), "budget", "Q1 plan")
	uassert.Equal(t, "funded", slate.Value(id, "D11"))
	uassert.Equal(t, "8550", slate.Value(id, "D10"))
	uassert.Equal(t, "57.9%", slate.Value(id, "E4"))

	testing.SetRealm(testing.NewUserRealm(bob))
	uassert.False(t, slate.CanEdit(id, bob))
	uassert.AbortsContains(t, cur, "may not edit sheet #", func() {
		slate.SetCell(cross(cur), id, "D9", "1")
	})
	uassert.AbortsContains(t, cur, "only the owner", func() {
		slate.AddEditor(cross(cur), id, bob)
	})

	testing.SetRealm(testing.NewUserRealm(alice))
	slate.AddEditor(cross(cur), id, bob)
	testing.SetRealm(testing.NewUserRealm(bob))
	slate.SetCell(cross(cur), id, "D9", "40000")
	uassert.Equal(t, "short by 1450", slate.Value(id, "D11"))

	testing.SetRealm(testing.NewUserRealm(alice))
	slate.RemoveEditor(cross(cur), id, bob)
	testing.SetRealm(testing.NewUserRealm(bob))
	uassert.AbortsContains(t, cur, "may not edit", func() {
		slate.SetCell(cross(cur), id, "D9", "1")
	})
	uassert.AbortsContains(t, cur, "only the owner", func() {
		slate.Freeze(cross(cur), id)
	})

	testing.SetRealm(testing.NewUserRealm(alice))
	slate.SetOpen(cross(cur), id, true)
	uassert.True(t, slate.CanEdit(id, carol))
	slate.Rename(cross(cur), id, "Q1 plan (final)")
	slate.Freeze(cross(cur), id)
	uassert.False(t, slate.CanEdit(id, alice))
	uassert.AbortsContains(t, cur, "is frozen", func() {
		slate.SetCell(cross(cur), id, "A1", "x")
	})
	uassert.AbortsContains(t, cur, "is frozen", func() {
		slate.Rename(cross(cur), id, "sneaky")
	})
	uassert.AbortsContains(t, cur, "is frozen", func() {
		slate.AddEditor(cross(cur), id, bob)
	})
	uassert.AbortsContains(t, cur, "is frozen", func() {
		slate.Freeze(cross(cur), id)
	})
	_, _, frozen, _ := slate.Info(id)
	uassert.True(t, frozen)

	slate.TransferOwnership(cross(cur), id, carol)
	_, owner, _, _ := slate.Info(id)
	uassert.Equal(t, carol.String(), owner.String())
}

func TestValidation(cur realm, t *testing.T) {
	testing.SetRealm(testing.NewUserRealm(alice))
	id := slate.NewSheet(cross(cur), "Scratch", false)
	cases := []struct{ ref, input, msg string }{
		{"A0", "1", "bad cell reference"},
		{"AA1", "1", "outside the sheet"},
		{"A100", "1", "outside the sheet"},
		{"B2", "=SUM(", "B2: formula:"},
		{"B2", "=NOPE(1)", "unknown function NOPE"},
		{"B2", "two\nlines", "line break"},
		{"B2", strings.Repeat("x", slate.MaxInputLen+1), "longer than"},
	}
	for _, c := range cases {
		uassert.AbortsContains(t, cur, c.msg, func() {
			slate.SetCell(cross(cur), id, c.ref, c.input)
		}, c.ref+" "+c.input)
	}
	uassert.AbortsContains(t, cur, "should look like", func() {
		slate.SetCells(cross(cur), id, "A1 = 5")
	})
	uassert.AbortsContains(t, cur, "nothing to set", func() {
		slate.SetCells(cross(cur), id, " ; \n ")
	})
	uassert.AbortsContains(t, cur, "no sheet #9999", func() {
		slate.SetCell(cross(cur), 9999, "A1", "1")
	})
	uassert.AbortsContains(t, cur, "title is empty", func() {
		slate.NewSheet(cross(cur), "   ", true)
	})
	uassert.AbortsContains(t, cur, "unknown template", func() {
		slate.NewFromTemplate(cross(cur), "poker", "")
	})
	uassert.AbortsContains(t, cur, "digits must be", func() {
		slate.SetFormat(cross(cur), id, "B", 9)
	})

	// Quoted semicolons stay inside their entry.
	slate.SetCells(cross(cur), id, "A1: =\"a;b\" & \"c\"\nB1: '007")
	uassert.Equal(t, "a;bc", slate.Value(id, "A1"))
	uassert.Equal(t, "007", slate.Value(id, "B1"))
}

func TestCrossSheetAndCycles(cur realm, t *testing.T) {
	testing.SetRealm(testing.NewUserRealm(alice))
	tab := slate.NewFromTemplate(cross(cur), "tab", "")
	testing.SetRealm(testing.NewUserRealm(bob))
	ledger := slate.NewSheet(cross(cur), "Bob's ledger", false)
	slate.SetCells(cross(cur), ledger, "A1: Tavern share; B1: =#"+itoa(tab)+"!D14; A2: Plus fees; B2: =B1*1.02; A3: Loop; B3: =B4+1; B4: =B3")
	uassert.Equal(t, "28.33", slate.Value(ledger, "B1"))
	uassert.Equal(t, "28.8966", slate.Value(ledger, "B2"))
	uassert.Equal(t, "#CYCLE!", slate.Value(ledger, "B3"))
	uassert.Equal(t, "#REF!", slate.Eval(ledger, "#77!A1"))

	// The tab changes, and the ledger sees it on the next read.
	testing.SetRealm(testing.NewUserRealm(alice))
	slate.SetCell(cross(cur), tab, "B3", "3")
	uassert.Equal(t, "37.13", slate.Value(ledger, "B1"))
}
