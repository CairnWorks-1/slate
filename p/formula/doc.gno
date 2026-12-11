// Package formula is a small, deterministic spreadsheet engine for Gno.
//
// It parses and evaluates formulas such as
//
//	=SUM(B2:B9)*1.1
//	=IF(C4>=100, "paid", "owes " & (100-C4))
//	=SUMIF(A2:A20, "alice", D2:D20)
//	=#2!B7 * 3            (a cell on another sheet)
//
// Numbers are fixed-point decimals with six fractional digits (Dec), the
// same precision as ugnot, so results never depend on floating point.
// Evaluation memoises every cell, reports reference cycles as #CYCLE!
// instead of looping, and stops at a step budget, so a hostile sheet cannot
// make a Render run out of gas.
//
// The package knows nothing about storage. A caller supplies a Source that
// returns raw cell input; the realm gno.land/r/.../slate is one such caller.
//
//	ev := formula.NewEvaluator(mySource)
//	v := ev.Cell(1, formula.Ref{Col: 1, Row: 3}) // B4 on sheet 1
//	println(v.String())
package formula
