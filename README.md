# Slate: spreadsheets that live on gno.land

> Put it on the slate. Split a tavern tab, plan a guild treasury, run a darts league. Slate is a shared spreadsheet
> whose formulas are evaluated by the realm itself, so everyone who opens the link sees the same numbers, other
> realms can read them, and an owner can freeze a sheet into a permanent record. There is no frontend and no
> server: gnoweb renders every page, and every edit is a realm transaction.

**Live on the Onyx testnet:** https://onyx.testnets.gno.land/r/g13ny087ul4uk80mu6gysvzagnf7wn4tzwzz0j2h/slate

**Demo video:** [`demo/slate-demo.mp4`](demo/slate-demo.mp4) (1 min 51 s, no sound; every screen is a real capture from a local node)

| | |
|---|---|
| Realm | `gno.land/r/g13ny087ul4uk80mu6gysvzagnf7wn4tzwzz0j2h/slate` |
| Formula engine (pure package) | `gno.land/p/g13ny087ul4uk80mu6gysvzagnf7wn4tzwzz0j2h/formula` |
| Network | Onyx (`onyx-1`), the gno.land testnet |
| Tests | 32 test functions, over 200 cases, all passing with `gno test ./...` |

![A tavern tab rendered by gnoweb](docs/sheet.png)

## What is new here

- **The chain is the spreadsheet engine.** A cell holds a number, text, `TRUE`/`FALSE` or a formula such as
  `=SUMIF(E2:E6, "alice", D2:D6)`. The realm stores only what people type and computes every value when the page is
  read, so a change flows through every dependent formula, including formulas on other sheets (`=#1!D13`).
- **Exact money math.** Numbers are int64 fixed-point with six decimals, exactly ugnot precision, with 128-bit
  intermediates and overflow reported as `#NUM!`. `=0.1+0.2` is `0.3` on every node.
- **Reads have a hard work budget, measured in gas.** Every formula byte parsed, every cell a range visits and every
  operation spends steps from a fixed budget. A hostile sheet shows `#BUSY!` instead of running a page out of gas,
  so nobody can make an open sheet unreadable. See [Gas](#gas) for the numbers.
- **Composable.** Any realm can call `slate.Number(1, "D10")` to use a computed figure, for example a payout agreed
  in a shared sheet. The engine is a separate pure package behind a two-method `Source` interface, so any realm can
  evaluate formulas over its own data.
- **Auditable.** Each cell has a page that shows its input, who changed it and when, the cells it **reads** and the
  cells that **read it**. Sheets keep a history, export CSV, and draw SVG bar charts in the realm. A frozen sheet can
  never change again.

## Try it on the testnet

No wallet is needed to look around:

1. Open the [realm home](https://onyx.testnets.gno.land/r/g13ny087ul4uk80mu6gysvzagnf7wn4tzwzz0j2h/slate) and then
   sheet **#1, Gnome Tavern tab**.
2. Click any value, for example **30.25** in D13, to see what it reads and what reads it.
3. Under **Try a formula**, click an example or type `=D10/3`. Previews run on read and store nothing, so they are
   free.

To edit, get testnet GNOT from the [faucet](https://faucet.gno.land) (choose Onyx) and use Adena, or copy the
`gnokey` command that gnoweb shows:

4. On the home page, click a template name, for example **Gnome Tavern tab**, to create your own copy.
5. Open your sheet, use the **Edit** form to set `B3` to `3`, and watch the totals, the tip shares and the
   balance check update.
6. Sheet #1 is open to everyone, so you can also add a round to it directly.

Other views per sheet: **Formulas** (raw inputs), **History** (last 30 edits with block heights), **CSV** and
**Chart**. The [formula reference](https://onyx.testnets.gno.land/r/g13ny087ul4uk80mu6gysvzagnf7wn4tzwzz0j2h/slate:help)
lists the 24 functions.

## Design

```
gno.land/p/.../formula    pure package, no state
  decimal.gno   Dec: int64 fixed point, 6 decimals (= ugnot); overflow-checked 128-bit mul/div
  parse.gno     lexer + recursive-descent parser -> AST; checks arity and names at parse time
  eval.gno      Evaluator over a Source: memoisation, cycle detection, work budget
  funcs.gno     24 functions (SUM, AVERAGE, MIN/MAX, MEDIAN, COUNT/COUNTA, IF, IFERROR, AND/OR/NOT,
                ROUND, INT, ABS, MOD, CONCAT, LEN, UPPER/LOWER/TRIM, SUMIF, COUNTIF)

gno.land/r/.../slate      the realm
  slate.gno     sheets, cells, permissions, freezing, events, and the read API for other realms
  render.gno    gnoweb pages: home, sheet, cell, history, CSV; <gno-form> editing and previews
  chart.gno     SVG bar chart of a column, drawn by the realm
  templates.gno tab / budget / league starters
```

Decisions that matter on a blockchain:

- **Values are never stored.** Only inputs are. Writes stay cheap, cross-sheet references are always current, and
  anyone can recompute a frozen sheet's results.
- **Bad formulas never reach storage.** `SetCell` parses every formula first. A typo is rejected with a message such
  as `C2: formula: expected "," or ")" in SUM(...) at position 10`, and the transaction reverts.
- **One evaluator per page.** A page shares one memo table and one budget across the grid, the chart and the
  preview. Memo keys are packed integers and sheet lookups are cached, because string keys and repeated tree
  lookups dominated gas.
- **Loops and runaway text are contained.** A reference loop resolves to `#CYCLE!`; text results stop at 1,024
  bytes (`#VALUE!`), so `=A1&A1` chains cannot double a string without bound.
- **User text is untrusted.** Titles, cells and previews are escaped with `gno.land/p/nt/markdown/sanitize/v0` for
  the exact slot they land in (heading, table cell, link text, HTML attribute, code span), so a cell cannot break
  the table or inject a form. Long cells are clipped in the grid and shown in full on their own page.
- **Identity comes from the realm context.** Crossing functions identify the caller with `cur.Previous()`, so a
  realm can own a sheet or be an editor in its own right.

## Gas

Measured with `gno test -print-runtime-metrics` (VM gas; a gno.land query may spend up to 3,000,000,000):

| Page | Gas |
|---|---:|
| Gnome Tavern tab, sheet page | 59 M |
| Gnome Tavern tab, cell page | 34 M |
| Home page | 4 M |
| 100 cells, each summing a 2,574-cell range 15 times (page shows `#BUSY!`) | 415 M |
| 500 numbers and 100 formulas of 20 range sums each | 856 M |
| 600 formulas of 256 bytes: sheet page / cell page | 1,144 M / 1,179 M |
| 600 text cells of 247 bytes full of markdown characters | 1,308 M |
| 500 long texts scanned by 100 cells of 12 `COUNTIF`s | 905 M |

Before ranges and parsing counted toward the budget, three cells of the hostile kind cost 18,000 M gas to render,
six times the query limit. `r/slate/budget_test.gno` builds such a sheet and checks that it still renders:

![Four cells that each sum a 2,574-cell range twelve times: the page renders with #BUSY! and a warning](docs/budget.png)

## API

Transactions (crossing functions):

| Function | Who | What |
|---|---|---|
| `NewSheet(title, open)` | anyone | Blank sheet, owned by the caller; `open` lets anyone edit |
| `NewFromTemplate(template, title)` | anyone | `tab`, `budget` or `league` |
| `SetCell(id, ref, input)` | editors | Number, text, boolean or `=formula`; empty clears |
| `SetCells(id, batch)` | editors | `"A1: Ale; B1: 6.50; C1: =B1*2"` (newline or `;`), all or nothing |
| `ClearCell(id, ref)` | editors | Empty a cell |
| `SetFormat(id, col, digits)` | editors | Fixed decimals and thousands separators for a column |
| `Rename`, `SetOpen`, `AddEditor`, `RemoveEditor`, `TransferOwnership` | owner | Access control |
| `Freeze(id)` | owner | Read-only forever |

Reads (plain functions, callable from other realms and with `vm/qeval`; each runs within the same work budget):

```go
import "gno.land/r/g13ny087ul4uk80mu6gysvzagnf7wn4tzwzz0j2h/slate"

slate.Value(1, "D13")        // "30.25", the display value
slate.Number(1, "D10")       // 72050000, true: millionths, the same unit as ugnot
slate.Eval(1, "SUM(D2:D6)")  // evaluate an ad-hoc formula against sheet 1
slate.Input(1, "D2")         // "=B2*C2"
slate.Info(1)                // title, owner, frozen, ok
slate.CanEdit(1, addr)
```

Events: `SheetCreated`, `CellSet`, `CellsSet`, `SheetChanged` (title, access, editors, format), `SheetFrozen`,
`SheetTransferred`.

## Build and test

Built and tested with the gno toolchain v1.8.1; Onyx runs a v1.8.1 release candidate.

```sh
gno test ./...        # from the repository root; gnowork.toml links the two packages
gno lint ./...
gno fmt -diff ./...
```

To run it locally, start `gnodev` and run `NETWORK=local scripts/deploy.sh`. To deploy your own copy, replace the
address namespace `g13ny087ul4uk80mu6gysvzagnf7wn4tzwzz0j2h` with your own address throughout and run
[`scripts/deploy.sh`](scripts/deploy.sh). It submits the package, then the realm, waits for Onyx's package
approvers to enable each one, and seeds the example sheets (about 35 testnet GNOT in all).
[`demo/make_demo.py`](demo/make_demo.py) records the demo video from a local node.

## Limits

26 columns × 99 rows, 600 cells, 256-byte inputs, 512-byte formulas, 1,024-byte text results, 30 history entries per
sheet, and a work budget of 20,000 steps per page. Numbers range up to about ±9.2 trillion with six decimals.
Cross-sheet references are read live; freeze both sheets if you need a fixed result.

## How this was built

This project was written with substantial help from an AI coding assistant (Anthropic's Claude), working under
human direction. A human reviewed and submitted it. The tests and the live deployment are the evidence that it
works as described.

## License

MIT, see [LICENSE](LICENSE). Code published to gno.land is also made available under the Gno Network License, per
the network's terms.
