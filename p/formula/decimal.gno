package formula

import (
	"errors"
	"math/bits"
	"strings"
)

// Scale is the number of fractional digits a Dec carries. Six digits match
// ugnot, so 1.5 GNOT and 1500000 ugnot are the same Dec.
const Scale = 6

const one = 1000000 // 10^Scale

const maxMag = uint64(1<<63 - 1)

var (
	errOverflow = errors.New("number out of range")
	errDivZero  = errors.New("division by zero")
	errNotNum   = errors.New("not a number")
)

// Dec is a signed fixed-point decimal stored as an integer count of
// millionths. It never uses floating point, so every node computes the
// same digits.
type Dec int64

// Int returns the Dec for a whole number.
func Int(n int64) Dec { return Dec(n * one) }

// Micros returns the raw millionths value.
func (d Dec) Micros() int64 { return int64(d) }

func (d Dec) neg() bool { return d < 0 }

func mag(d Dec) uint64 {
	if d < 0 {
		return uint64(-(d + 1)) + 1
	}
	return uint64(d)
}

func fromMag(m uint64, negative bool) (Dec, error) {
	if negative && m == maxMag+1 {
		return Dec(-1 << 63), nil
	}
	if m > maxMag {
		return 0, errOverflow
	}
	if negative {
		return Dec(-int64(m)), nil
	}
	return Dec(int64(m)), nil
}

// Add returns d + e or an overflow error.
func (d Dec) Add(e Dec) (Dec, error) {
	s := d + e
	if (e > 0 && s < d) || (e < 0 && s > d) {
		return 0, errOverflow
	}
	return s, nil
}

// Sub returns d - e or an overflow error.
func (d Dec) Sub(e Dec) (Dec, error) {
	s := d - e
	if (e > 0 && s > d) || (e < 0 && s < d) {
		return 0, errOverflow
	}
	return s, nil
}

// Neg returns -d.
func (d Dec) Neg() Dec { return -d }

// Mul returns d * e, rounded half away from zero to Scale digits.
func (d Dec) Mul(e Dec) (Dec, error) {
	hi, lo := bits.Mul64(mag(d), mag(e))
	if hi >= one {
		return 0, errOverflow
	}
	q, r := bits.Div64(hi, lo, one)
	if r*2 >= one {
		q++
	}
	return fromMag(q, d.neg() != e.neg())
}

// Div returns d / e, rounded half away from zero to Scale digits.
func (d Dec) Div(e Dec) (Dec, error) {
	if e == 0 {
		return 0, errDivZero
	}
	den := mag(e)
	hi, lo := bits.Mul64(mag(d), one)
	if hi >= den {
		return 0, errOverflow
	}
	q, r := bits.Div64(hi, lo, den)
	// r < den <= 2^63, so r*2 cannot overflow uint64.
	if r*2 >= den {
		q++
	}
	return fromMag(q, d.neg() != e.neg())
}

// Mod returns d modulo e with the sign of e, like spreadsheet MOD.
func (d Dec) Mod(e Dec) (Dec, error) {
	if e == 0 {
		return 0, errDivZero
	}
	m := d % e
	if m != 0 && (m < 0) != (e < 0) {
		m += e
	}
	return m, nil
}

// Round rounds d half away from zero to the given number of fractional
// digits. Negative digits round to tens, hundreds and so on (down to -12).
func (d Dec) Round(digits int) Dec {
	if digits >= Scale {
		return d
	}
	if digits < -12 {
		digits = -12
	}
	unit := int64(1)
	for i := digits; i < Scale; i++ {
		unit *= 10
	}
	m := mag(d)
	q := m / uint64(unit)
	if (m%uint64(unit))*2 >= uint64(unit) {
		q++
	}
	r, err := fromMag(q*uint64(unit), d.neg())
	if err != nil {
		return d
	}
	return r
}

// Trunc drops the fractional part.
func (d Dec) Trunc() Dec { return d / one * one }

// Cmp returns -1, 0 or 1.
func (d Dec) Cmp(e Dec) int {
	if d < e {
		return -1
	}
	if d > e {
		return 1
	}
	return 0
}

// String formats d with trailing fractional zeros removed: 1.5, -0.25, 42.
func (d Dec) String() string {
	m := mag(d)
	ip := m / one
	fp := m % one
	s := uitoa(ip)
	if fp != 0 {
		f := uitoa(fp)
		for len(f) < Scale {
			f = "0" + f
		}
		s += "." + strings.TrimRight(f, "0")
	}
	if d.neg() {
		s = "-" + s
	}
	return s
}

// Fixed formats d with exactly the given number of fractional digits and
// thousands separators, for display: Fixed(2) of 1234.5 is "1,234.50".
func (d Dec) Fixed(digits int) string {
	if digits > Scale {
		digits = Scale
	}
	r := d.Round(digits)
	m := mag(r)
	s := group(uitoa(m / one))
	if digits > 0 {
		f := uitoa(m % one)
		for len(f) < Scale {
			f = "0" + f
		}
		s += "." + f[:digits]
	}
	if r.neg() {
		s = "-" + s
	}
	return s
}

func group(s string) string {
	if len(s) <= 3 {
		return s
	}
	var b strings.Builder
	head := len(s) % 3
	if head > 0 {
		b.WriteString(s[:head])
	}
	for i := head; i < len(s); i += 3 {
		if b.Len() > 0 {
			b.WriteByte(',')
		}
		b.WriteString(s[i : i+3])
	}
	return b.String()
}

func uitoa(n uint64) string {
	if n == 0 {
		return "0"
	}
	var buf [20]byte
	i := len(buf)
	for n > 0 {
		i--
		buf[i] = byte('0' + n%10)
		n /= 10
	}
	return string(buf[i:])
}

// maxDecLen is longer than any valid decimal: 13 integer digits with
// separators, a point and 6 decimals.
const maxDecLen = 32

// ParseDec parses a plain decimal such as "12", "-3.5" or "0.000001".
// It accepts at most Scale fractional digits, an optional sign, and
// optional thousands separators in the integer part ("1,250.75").
func ParseDec(s string) (Dec, error) {
	s = strings.TrimSpace(s)
	if s == "" {
		return 0, errNotNum
	}
	negative := false
	switch s[0] {
	case '-':
		negative = true
		s = s[1:]
	case '+':
		s = s[1:]
	}
	// Cheap rejections first: most text is not a number, and scanning a
	// long string costs gas.
	if s == "" || len(s) > maxDecLen || (s[0] != '.' && (s[0] < '0' || s[0] > '9')) {
		return 0, errNotNum
	}
	intPart, fracPart := s, ""
	if i := strings.IndexByte(s, '.'); i >= 0 {
		intPart, fracPart = s[:i], s[i+1:]
	}
	if intPart == "" && fracPart == "" {
		return 0, errNotNum
	}
	if strings.IndexByte(intPart, ',') >= 0 {
		groups := strings.Split(intPart, ",")
		if len(groups[0]) == 0 || len(groups[0]) > 3 {
			return 0, errNotNum
		}
		for _, g := range groups[1:] {
			if len(g) != 3 {
				return 0, errNotNum
			}
		}
		intPart = strings.Join(groups, "")
	}
	if len(fracPart) > Scale {
		return 0, errors.New("at most 6 decimal places")
	}
	var m uint64
	for i := 0; i < len(intPart); i++ {
		c := intPart[i]
		if c < '0' || c > '9' {
			return 0, errNotNum
		}
		if m > (maxMag-9)/10 {
			return 0, errOverflow
		}
		m = m*10 + uint64(c-'0')
	}
	if m > maxMag/one {
		return 0, errOverflow
	}
	m *= one
	unit := uint64(one / 10)
	for i := 0; i < len(fracPart); i++ {
		c := fracPart[i]
		if c < '0' || c > '9' {
			return 0, errNotNum
		}
		m += uint64(c-'0') * unit
		unit /= 10
	}
	return fromMag(m, negative)
}
