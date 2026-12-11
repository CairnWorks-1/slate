package slate_test

import (
	"strconv"
	"strings"
	"testing"

	"gno.land/p/nt/testutils/v0"
	"gno.land/p/nt/uassert/v0"
	"gno.land/r/g13ny087ul4uk80mu6gysvzagnf7wn4tzwzz0j2h/slate"
)

func contains(t *testing.T, page, want string) {
	t.Helper()
	if !strings.Contains(page, want) {
		t.Errorf("page should contain %q\n----\n%s", want, page)
	}
}

func TestRenderPages(cur realm, t *testing.T) {
	dora := testutils.TestAddress("dora")
	testing.SetRealm(testing.NewUserRealm(dora))
	id := slate.NewFromTemplate(cross(cur), "tab", "Friday at the Gnome Tavern")
	n := strconv.Itoa(id)
	link := "/r/g13ny087ul4uk80mu6gysvzagnf7wn4tzwzz0j2h/slate:" + n

	home := slate.Render("")
	contains(t, home, "# Slate")
	contains(t, home, "[Friday at the Gnome Tavern]("+link+")")
	contains(t, home, "$help&func=NewFromTemplate&template=tab")

	sheet := slate.Render(n)
	contains(t, sheet, "# Friday at the Gnome Tavern")
	contains(t, sheet, "| | A | B | C | D | E |")
	contains(t, sheet, "|---:|---|---:|---:|---:|---|")
	contains(t, sheet, "[19\\.50]("+link+"/D2)")
	contains(t, sheet, "[**Item**]("+link+"/A1)")
	contains(t, sheet, "[72\\.05]("+link+"/D10)")
	contains(t, sheet, "[balanced]("+link+"/D16)")
	contains(t, sheet, "<gno-form exec=\"SetCell\">")
	contains(t, sheet, "open to all")
	contains(t, sheet, "[10%]("+link+"/B9)")

	formulas := slate.Render(n + "?view=formulas")
	contains(t, formulas, "[=SUM\\(D2:D6\\)]("+link+"/D8)")

	try := slate.Render(n + "?try=" + "%3DD10*2")
	contains(t, try, "`=D10*2` → **144\\.1**")
	bad := slate.Render(n + "?try=SUM(")
	contains(t, bad, "error: formula:")

	cell := slate.Render(n + "/D13")
	contains(t, cell, "# D13 · Friday at the Gnome Tavern")
	contains(t, cell, "| Value | **30\\.25** |")
	contains(t, cell, "## Reads")
	contains(t, cell, "- [B13]("+link+"/B13) = 27\\.5")
	contains(t, cell, "## Read by")
	contains(t, cell, "- [D16]("+link+"/D16)")
	contains(t, cell, "value=\"=B13+C13\"")

	empty := slate.Render(n + "/Z50")
	contains(t, empty, "| Value | *empty* |")

	hist := slate.Render(n + "/history")
	contains(t, hist, "| Block | Cell | New input | By |")
	contains(t, hist, "| all | \\(filled from the tab template\\) |")

	csv := slate.Render(n + "/csv")
	contains(t, csv, "Mushroom ale,3,6.5,19.5,alice")
	contains(t, csv, "Check,,,balanced")

	chart := slate.Render(n + "/chart/D")
	contains(t, chart, "data:image/svg+xml;base64,")
	contains(t, chart, "Rows 2 to 6")
	contains(t, sheet, "[Chart]("+link+"/chart/D)")

	help := slate.Render("help")
	contains(t, help, "`SUMIF(range, criteria, [sum_range])`")
	contains(t, help, "#CYCLE!")

	for _, p := range []string{"nope", "99999", n + "/AA1", n + "/A0", n + "/chart/!!"} {
		page := slate.Render(p)
		if !strings.Contains(page, "Not found") && !strings.Contains(page, "Unknown column") {
			t.Errorf("Render(%q) should be not found, got %s", p, page)
		}
	}
}

func TestRenderEscapesUserText(cur realm, t *testing.T) {
	eve := testutils.TestAddress("eve")
	testing.SetRealm(testing.NewUserRealm(eve))
	id := slate.NewSheet(cross(cur), "# big | [link](http://x) <gno-form>", true)
	slate.SetCells(cross(cur), id, "A1: | pipe [x](y) *bold*; B1: =\"<b>\"&\"|\"")
	n := strconv.Itoa(id)
	page := slate.Render(n)
	contains(t, page, "# \\# big | \\[link\\]\\(http://x\\) \\<gno\\-form\\>")
	contains(t, page, "\\| pipe \\[x\\]\\(y\\) \\*bold\\*")
	contains(t, page, "\\<b\\>\\|")
	uassert.False(t, strings.Contains(page, "<gno-form>\n"), "title must not open a form")
	home := slate.Render("")
	contains(t, home, "\\# big \\| \\[link\\]")
}

func TestHomePaging(cur realm, t *testing.T) {
	fin := testutils.TestAddress("fin")
	testing.SetRealm(testing.NewUserRealm(fin))
	for i := 0; i < 22; i++ {
		slate.NewSheet(cross(cur), "Sheet "+strconv.Itoa(i), true)
	}
	home := slate.Render("")
	contains(t, home, "[older »](/r/g13ny087ul4uk80mu6gysvzagnf7wn4tzwzz0j2h/slate:?page=2)")
	page2 := slate.Render("?page=2")
	contains(t, page2, "[« newer]")
}
