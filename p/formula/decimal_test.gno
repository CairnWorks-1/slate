package formula

import "testing"

func mustDec(t *testing.T, s string) Dec {
	d, err := ParseDec(s)
	if err != nil {
		t.Fatalf("ParseDec(%q): %v", s, err)
	}
	return d
}

func TestParseFormatDec(t *testing.T) {
	cases := []struct{ in, out string }{
		{"0", "0"}, {"12", "12"}, {"-3.5", "-3.5"}, {"+7", "7"},
		{"0.000001", "0.000001"}, {".5", "0.5"}, {"1,250.75", "1250.75"},
		{"9223372036854.775807", "9223372036854.775807"},
		{"-9223372036854.775808", "-9223372036854.775808"},
	}
	for _, c := range cases {
		if got := mustDec(t, c.in).String(); got != c.out {
			t.Errorf("ParseDec(%q).String() = %q, want %q", c.in, got, c.out)
		}
	}
	for _, bad := range []string{"", "-", "1.2.3", "abc", "1.0000001", "12,34", ",123", "9223372036855", "1e5"} {
		if _, err := ParseDec(bad); err == nil {
			t.Errorf("ParseDec(%q) should fail", bad)
		}
	}
}

func TestDecArithmetic(t *testing.T) {
	a, b := mustDec(t, "10"), mustDec(t, "3")
	q, _ := a.Div(b)
	if q.String() != "3.333333" {
		t.Errorf("10/3 = %s", q)
	}
	q, _ = mustDec(t, "2").Div(b)
	if q.String() != "0.666667" {
		t.Errorf("2/3 = %s (want half-away rounding)", q)
	}
	p, _ := mustDec(t, "1.5").Mul(mustDec(t, "-2.25"))
	if p.String() != "-3.375" {
		t.Errorf("1.5*-2.25 = %s", p)
	}
	p, _ = mustDec(t, "0.000001").Mul(mustDec(t, "0.5"))
	if p.String() != "0.000001" {
		t.Errorf("tiny product should round half away, got %s", p)
	}
	if _, err := a.Div(0); err != errDivZero {
		t.Errorf("want div zero, got %v", err)
	}
	big := mustDec(t, "9000000000000")
	if _, err := big.Mul(big); err != errOverflow {
		t.Errorf("want overflow, got %v", err)
	}
	if _, err := big.Add(big); err != errOverflow {
		t.Errorf("want add overflow, got %v", err)
	}
	m, _ := mustDec(t, "-7").Mod(mustDec(t, "3"))
	if m.String() != "2" {
		t.Errorf("MOD(-7,3) = %s", m)
	}
}

func TestDecRoundFixed(t *testing.T) {
	cases := []struct {
		in     string
		digits int
		out    string
	}{
		{"2.5", 0, "3"}, {"-2.5", 0, "-3"}, {"1.2345", 2, "1.23"}, {"1.235", 2, "1.24"},
		{"1234.5", -2, "1200"}, {"1250", -2, "1300"}, {"7", 6, "7"},
	}
	for _, c := range cases {
		if got := mustDec(t, c.in).Round(c.digits).String(); got != c.out {
			t.Errorf("Round(%s, %d) = %s, want %s", c.in, c.digits, got, c.out)
		}
	}
	if got := mustDec(t, "1234567.891").Fixed(2); got != "1,234,567.89" {
		t.Errorf("Fixed = %s", got)
	}
	if got := mustDec(t, "-0.5").Fixed(0); got != "-1" {
		t.Errorf("Fixed(-0.5, 0) = %s", got)
	}
	if got := mustDec(t, "12").Fixed(2); got != "12.00" {
		t.Errorf("Fixed(12,2) = %s", got)
	}
}
