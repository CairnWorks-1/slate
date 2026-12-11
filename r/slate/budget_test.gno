package slate_test

import (
	"strings"
	"testing"

	"gno.land/p/nt/testutils/v0"
	"gno.land/p/nt/uassert/v0"
	"gno.land/r/g13ny087ul4uk80mu6gysvzagnf7wn4tzwzz0j2h/slate"
)

// A griefer on an open sheet cannot make it unreadable. Before ranges were
// charged to the work budget, three cells like these cost 18 billion gas
// to render, six times a query's limit. Now the page renders, with #BUSY!
// where the budget ran out. Run with -print-runtime-metrics to see gas.
func TestHostileSheetStillRenders(cur realm, t *testing.T) {
	testing.SetRealm(testing.NewUserRealm(testutils.TestAddress("griefer")))
	big := slate.NewSheet(cross(cur), "wide", true)
	slate.SetCells(cross(cur), big, "A1: 1; Z99: 2")
	id := slate.NewSheet(cross(cur), "hostile", true)
	f := "=" + strings.Repeat("SUM(#"+itoa(big)+"!A1:Z99)+", 15) + "1"
	var b strings.Builder
	for i := 1; i <= 30; i++ {
		b.WriteString("A" + itoa(i) + ": " + f + "\n")
	}
	b.WriteString("B1: " + strings.Repeat("x", 250) + "\n")
	for i := 2; i <= 12; i++ {
		b.WriteString("B" + itoa(i) + ": =B" + itoa(i-1) + "&B" + itoa(i-1) + "\n")
	}
	slate.SetCells(cross(cur), id, b.String())

	page := slate.Render(itoa(id))
	contains(t, page, "[*\\#BUSY\\!*]")
	contains(t, page, "[*\\#VALUE\\!*]") // text stops growing at 1024 bytes
	contains(t, page, "work budget")
	contains(t, page, "## Try a formula")
	contains(t, slate.Render(itoa(id)+"/B1"), "## Read by")
	uassert.Equal(t, strings.Repeat("x", 1000), slate.Value(id, "B3"))
	uassert.Equal(t, "#VALUE!", slate.Value(id, "B4"))
}
