package slate

import "strings"

type template struct {
	name    string
	title   string
	about   string
	open    bool
	cells   string      // batch, one "REF: input" per line
	formats map[int]int // column -> decimals
}

var templates = []template{
	{
		name:  "tab",
		title: "Gnome Tavern tab",
		about: "Split a bill: line totals, a tip, and what each patron owes, with a check that the shares add up.",
		open:  true,
		cells: `A1: Item
B1: Qty
C1: Price
D1: Total
E1: Who
A2: Mushroom ale
B2: 3
C2: 6.50
D2: =B2*C2
E2: alice
A3: Honey mead
B3: 2
C3: 8
D3: =B3*C3
E3: bob
A4: Root stew
B4: 1
C4: 12.25
D4: =B4*C4
E4: carol
A5: Acorn bread
B5: 2
C5: 4
D5: =B5*C5
E5: alice
A6: Dragon chili
B6: 1
C6: 9.75
D6: =B6*C6
E6: bob
A8: Subtotal
D8: =SUM(D2:D6)
A9: Tip
B9: 10%
D9: =ROUND(D8*B9, 2)
A10: Total
D10: =D8+D9
A12: Patron
B12: Ordered
C12: Tip share
D12: Owes
A13: alice
B13: =SUMIF(E2:E6, A13, D2:D6)
C13: =ROUND(D9*B13/D8, 2)
D13: =B13+C13
A14: bob
B14: =SUMIF(E2:E6, A14, D2:D6)
C14: =ROUND(D9*B14/D8, 2)
D14: =B14+C14
A15: carol
B15: =SUMIF(E2:E6, A15, D2:D6)
C15: =D9-C13-C14
D15: =B15+C15
A16: Check
D16: =IF(SUM(D13:D15)=D10, "balanced", "off by " & (D10-SUM(D13:D15)))`,
		formats: map[int]int{2: 2, 3: 2},
	},
	{
		name:  "budget",
		title: "Guild treasury plan (GNOT)",
		about: "A six-month spending plan against a treasury, with each line's share and a funded check.",
		open:  false,
		cells: `A1: Line
B1: Monthly
C1: Months
D1: Total
E1: Share
A2: Validator ops
B2: 1200
C2: 6
D2: =B2*C2
E2: =ROUND(D2/D8*100, 1) & "%"
A3: Audits
B3: 2500
C3: 2
D3: =B3*C3
E3: =ROUND(D3/D8*100, 1) & "%"
A4: Builder grants
B4: 4000
C4: 6
D4: =B4*C4
E4: =ROUND(D4/D8*100, 1) & "%"
A5: Meetups
B5: 750
C5: 3
D5: =B5*C5
E5: =ROUND(D5/D8*100, 1) & "%"
A6: Reserve
B6: 500
C6: 6
D6: =B6*C6
E6: =ROUND(D6/D8*100, 1) & "%"
A8: Total
D8: =SUM(D2:D6)
A9: Treasury
D9: 50000
A10: Left
D10: =D9-D8
A11: Status
D11: =IF(D10>=0, "funded", "short by " & -D10)`,
		formats: map[int]int{1: 0, 3: 0},
	},
	{
		name:  "league",
		title: "Tavern darts league",
		about: "Weekly scores, totals, personal bests and the current leader.",
		open:  true,
		cells: `A1: Player
B1: Week 1
C1: Week 2
D1: Week 3
E1: Total
F1: Best
A2: Pip
B2: 140
C2: 180
D2: 95
E2: =SUM(B2:D2)
F2: =MAX(B2:D2)
A3: Bramble
B3: 120
C3: 160
D3: 171
E3: =SUM(B3:D3)
F3: =MAX(B3:D3)
A4: Thistle
B4: 99
C4: 140
D4: 180
E4: =SUM(B4:D4)
F4: =MAX(B4:D4)
A5: Fennel
B5: 180
C5: 60
D5: 121
E5: =SUM(B5:D5)
F5: =MAX(B5:D5)
A7: Top score
E7: =MAX(E2:E5)
A8: Leader
E8: =IF(E2=E7, A2, IF(E3=E7, A3, IF(E4=E7, A4, A5)))
A9: Average
E9: =ROUND(AVERAGE(E2:E5), 1)
A10: 180s thrown
E10: =COUNTIF(B2:D5, 180)`,
		formats: map[int]int{},
	},
}

func findTemplate(name string) (template, bool) {
	name = strings.ToLower(strings.TrimSpace(name))
	for _, t := range templates {
		if t.name == name {
			return t, true
		}
	}
	return template{}, false
}
