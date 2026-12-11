package formula

import (
	"strconv"
	"strings"
)

// MaxFormulaLen bounds the source of one formula.
const MaxFormulaLen = 512

// maxParseDepth bounds expression nesting, so a hostile formula cannot
// exhaust the stack.
const maxParseDepth = 48

// Node is a parsed expression.
type Node interface {
	isNode()
}

type numNode struct{ v Dec }
type strNode struct{ s string }
type boolNode struct{ b bool }
type refNode struct {
	sheet int
	ref   Ref
}
type rangeNode struct{ rg Range }
type unaryNode struct {
	op string
	x  Node
}
type binaryNode struct {
	op   string
	l, r Node
}
type percentNode struct{ x Node }
type callNode struct {
	name string
	args []Node
}

func (numNode) isNode()     {}
func (strNode) isNode()     {}
func (boolNode) isNode()    {}
func (refNode) isNode()     {}
func (rangeNode) isNode()   {}
func (unaryNode) isNode()   {}
func (binaryNode) isNode()  {}
func (percentNode) isNode() {}
func (callNode) isNode()    {}

// ParseError describes why a formula did not parse.
type ParseError struct {
	Pos int
	Msg string
}

func (e *ParseError) Error() string {
	return "formula: " + e.Msg + " at position " + strconv.Itoa(e.Pos+1)
}

type tokKind int

const (
	tEOF tokKind = iota
	tNum
	tStr
	tIdent
	tSheet
	tOp
)

type token struct {
	kind tokKind
	text string
	pos  int
}

func lex(src string) ([]token, *ParseError) {
	var toks []token
	i := 0
	for i < len(src) {
		c := src[i]
		switch {
		case c == ' ' || c == '\t' || c == '\n' || c == '\r':
			i++
		case (c >= '0' && c <= '9') || (c == '.' && i+1 < len(src) && src[i+1] >= '0' && src[i+1] <= '9'):
			start := i
			for i < len(src) && ((src[i] >= '0' && src[i] <= '9') || src[i] == '.') {
				i++
			}
			toks = append(toks, token{tNum, src[start:i], start})
		case c == '"':
			start := i
			i++
			var b strings.Builder
			closed := false
			for i < len(src) {
				if src[i] == '"' {
					if i+1 < len(src) && src[i+1] == '"' {
						b.WriteByte('"')
						i += 2
						continue
					}
					closed = true
					i++
					break
				}
				b.WriteByte(src[i])
				i++
			}
			if !closed {
				return nil, &ParseError{start, "unterminated text"}
			}
			toks = append(toks, token{tStr, b.String(), start})
		case isIdentStart(c):
			start := i
			for i < len(src) && isIdentChar(src[i]) {
				i++
			}
			toks = append(toks, token{tIdent, src[start:i], start})
		case c == '#':
			start := i
			i++
			for i < len(src) && src[i] >= '0' && src[i] <= '9' {
				i++
			}
			if i == start+1 || i >= len(src) || src[i] != '!' {
				return nil, &ParseError{start, "expected a sheet reference like #2!A1"}
			}
			toks = append(toks, token{tSheet, src[start+1 : i], start})
			i++
		default:
			start := i
			op := string(c)
			if i+1 < len(src) {
				two := src[i : i+2]
				if two == "<=" || two == ">=" || two == "<>" {
					op = two
				}
			}
			if !strings.Contains("+-*/^&=<>%(),:", string(c)) {
				return nil, &ParseError{start, "unexpected character " + strconv.Quote(string(c))}
			}
			i += len(op)
			toks = append(toks, token{tOp, op, start})
		}
	}
	toks = append(toks, token{tEOF, "", len(src)})
	return toks, nil
}

func isIdentStart(c byte) bool {
	return (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || c == '$' || c == '_'
}

func isIdentChar(c byte) bool {
	return isIdentStart(c) || (c >= '0' && c <= '9') || c == '.'
}

type parser struct {
	toks  []token
	pos   int
	depth int
}

func (p *parser) peek() token { return p.toks[p.pos] }

func (p *parser) next() token {
	t := p.toks[p.pos]
	if t.kind != tEOF {
		p.pos++
	}
	return t
}

func (p *parser) isOp(ops ...string) bool {
	t := p.peek()
	if t.kind != tOp {
		return false
	}
	for _, op := range ops {
		if t.text == op {
			return true
		}
	}
	return false
}

func (p *parser) fail(msg string) *ParseError {
	return &ParseError{p.peek().pos, msg}
}

// Parse parses a formula. The leading "=" is optional.
func Parse(src string) (Node, error) {
	s := strings.TrimSpace(src)
	if strings.HasPrefix(s, "=") {
		s = s[1:]
	}
	if len(s) > MaxFormulaLen {
		return nil, &ParseError{MaxFormulaLen, "formula too long"}
	}
	if strings.TrimSpace(s) == "" {
		return nil, &ParseError{0, "empty formula"}
	}
	toks, perr := lex(s)
	if perr != nil {
		return nil, perr
	}
	p := &parser{toks: toks}
	n, perr := p.expr()
	if perr != nil {
		return nil, perr
	}
	if p.peek().kind != tEOF {
		return nil, p.fail("unexpected " + strconv.Quote(p.peek().text))
	}
	return n, nil
}

// Grammar, loosest binding first:
//
//	compare  = concat { ("=" | "<>" | "<" | "<=" | ">" | ">=") concat }
//	concat   = additive { "&" additive }
//	additive = term { ("+" | "-") term }
//	term     = power { ("*" | "/") power }
//	power    = unary [ "^" power ]
//	unary    = ("-" | "+") unary | postfix
//	postfix  = primary { "%" }
//
// As in Excel, a leading minus binds tighter than "^": =-2^2 is 4.
func (p *parser) expr() (Node, *ParseError) {
	p.depth++
	defer func() { p.depth-- }()
	if p.depth > maxParseDepth {
		return nil, p.fail("formula nested too deeply")
	}
	return p.compare()
}

func (p *parser) compare() (Node, *ParseError) {
	l, err := p.concat()
	if err != nil {
		return nil, err
	}
	for p.isOp("=", "<>", "<", "<=", ">", ">=") {
		op := p.next().text
		r, err := p.concat()
		if err != nil {
			return nil, err
		}
		l = binaryNode{op, l, r}
	}
	return l, nil
}

func (p *parser) concat() (Node, *ParseError) {
	l, err := p.additive()
	if err != nil {
		return nil, err
	}
	for p.isOp("&") {
		p.next()
		r, err := p.additive()
		if err != nil {
			return nil, err
		}
		l = binaryNode{"&", l, r}
	}
	return l, nil
}

func (p *parser) additive() (Node, *ParseError) {
	l, err := p.term()
	if err != nil {
		return nil, err
	}
	for p.isOp("+", "-") {
		op := p.next().text
		r, err := p.term()
		if err != nil {
			return nil, err
		}
		l = binaryNode{op, l, r}
	}
	return l, nil
}

func (p *parser) term() (Node, *ParseError) {
	l, err := p.power()
	if err != nil {
		return nil, err
	}
	for p.isOp("*", "/") {
		op := p.next().text
		r, err := p.power()
		if err != nil {
			return nil, err
		}
		l = binaryNode{op, l, r}
	}
	return l, nil
}

func (p *parser) power() (Node, *ParseError) {
	l, err := p.unary()
	if err != nil {
		return nil, err
	}
	if p.isOp("^") {
		p.next()
		p.depth++
		defer func() { p.depth-- }()
		if p.depth > maxParseDepth {
			return nil, p.fail("formula nested too deeply")
		}
		r, err := p.power()
		if err != nil {
			return nil, err
		}
		return binaryNode{"^", l, r}, nil
	}
	return l, nil
}

func (p *parser) unary() (Node, *ParseError) {
	if p.isOp("-", "+") {
		op := p.next().text
		p.depth++
		defer func() { p.depth-- }()
		if p.depth > maxParseDepth {
			return nil, p.fail("formula nested too deeply")
		}
		x, err := p.unary()
		if err != nil {
			return nil, err
		}
		return unaryNode{op, x}, nil
	}
	x, err := p.primary()
	if err != nil {
		return nil, err
	}
	for p.isOp("%") {
		p.next()
		x = percentNode{x}
	}
	return x, nil
}

func (p *parser) primary() (Node, *ParseError) {
	t := p.peek()
	switch t.kind {
	case tNum:
		p.next()
		d, err := ParseDec(t.text)
		if err != nil {
			return nil, &ParseError{t.pos, "bad number " + strconv.Quote(t.text) + ": " + err.Error()}
		}
		return numNode{d}, nil
	case tStr:
		p.next()
		return strNode{t.text}, nil
	case tSheet:
		p.next()
		sheet, err := strconv.Atoi(t.text)
		if err != nil || sheet <= 0 || sheet > maxSheet {
			return nil, &ParseError{t.pos, "bad sheet number"}
		}
		if p.peek().kind != tIdent {
			return nil, p.fail("expected a cell after #" + t.text + "!")
		}
		return p.cellOrRange(sheet)
	case tIdent:
		if p.toks[p.pos+1].kind == tOp && p.toks[p.pos+1].text == "(" {
			return p.call()
		}
		switch strings.ToUpper(t.text) {
		case "TRUE":
			p.next()
			return boolNode{true}, nil
		case "FALSE":
			p.next()
			return boolNode{false}, nil
		}
		return p.cellOrRange(0)
	case tOp:
		if t.text == "(" {
			p.next()
			n, err := p.expr()
			if err != nil {
				return nil, err
			}
			if !p.isOp(")") {
				return nil, p.fail("expected \")\"")
			}
			p.next()
			return n, nil
		}
	case tEOF:
		return nil, p.fail("formula ends too early")
	}
	return nil, p.fail("unexpected " + strconv.Quote(t.text))
}

func (p *parser) cellOrRange(sheet int) (Node, *ParseError) {
	t := p.next()
	from, err := ParseRef(t.text)
	if err != nil {
		return nil, &ParseError{t.pos, "unknown name " + strconv.Quote(t.text)}
	}
	if from.Col >= MaxCols || from.Row >= MaxRows {
		return nil, &ParseError{t.pos, "reference out of range"}
	}
	if !p.isOp(":") {
		return refNode{sheet, from}, nil
	}
	p.next()
	t2 := p.next()
	if t2.kind != tIdent {
		return nil, &ParseError{t2.pos, "expected a cell after \":\""}
	}
	to, err := ParseRef(t2.text)
	if err != nil {
		return nil, &ParseError{t2.pos, "bad range end " + strconv.Quote(t2.text)}
	}
	return rangeNode{normRange(Range{Sheet: sheet, From: from, To: to})}, nil
}

func (p *parser) call() (Node, *ParseError) {
	t := p.next()
	name := strings.ToUpper(t.text)
	if _, ok := builtins[name]; !ok {
		return nil, &ParseError{t.pos, "unknown function " + name}
	}
	p.next() // "("
	var args []Node
	if !p.isOp(")") {
		for {
			a, err := p.expr()
			if err != nil {
				return nil, err
			}
			args = append(args, a)
			if p.isOp(",") {
				p.next()
				continue
			}
			break
		}
	}
	if !p.isOp(")") {
		return nil, p.fail("expected \",\" or \")\" in " + name + "(...)")
	}
	p.next()
	spec := builtins[name]
	if len(args) < spec.min || (spec.max >= 0 && len(args) > spec.max) {
		return nil, &ParseError{t.pos, name + " takes " + spec.arity()}
	}
	return callNode{name, args}, nil
}

// Check reports whether a raw cell input is acceptable: literals always
// are, formulas must parse.
func Check(input string) error {
	if !IsFormula(input) {
		return nil
	}
	_, err := Parse(input)
	return err
}

// Deps lists the cells and ranges a formula reads, in source order. A plain
// cell appears as a one-cell range. Literals have no dependencies.
func Deps(input string) []Range {
	if !IsFormula(input) {
		return nil
	}
	n, err := Parse(input)
	if err != nil {
		return nil
	}
	var out []Range
	collectDeps(n, &out)
	return out
}

func collectDeps(n Node, out *[]Range) {
	switch x := n.(type) {
	case refNode:
		*out = append(*out, Range{Sheet: x.sheet, From: x.ref, To: x.ref})
	case rangeNode:
		*out = append(*out, x.rg)
	case unaryNode:
		collectDeps(x.x, out)
	case percentNode:
		collectDeps(x.x, out)
	case binaryNode:
		collectDeps(x.l, out)
		collectDeps(x.r, out)
	case callNode:
		for _, a := range x.args {
			collectDeps(a, out)
		}
	}
}
