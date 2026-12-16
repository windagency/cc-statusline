// Package payload reads the session JSON that Claude Code sends to a
// statusline command, tolerantly: a missing or malformed field is simply
// absent. The helpers mirror the jq definitions in statusline.sh.
package payload

import (
	"bytes"
	"encoding/json"
	"errors"
	"io"
	"math"
	"regexp"
	"strconv"
	"strings"
	"unicode"
)

// Parse decodes a single JSON value. Numbers stay json.Number, so one that
// does not fit a float64 cannot fail the whole payload.
func Parse(r io.Reader) (any, error) {
	dec := json.NewDecoder(r)
	dec.UseNumber()
	var v any
	if err := dec.Decode(&v); err != nil {
		return nil, err
	}
	if _, err := dec.Token(); err != io.EOF {
		return nil, errors.New("payload: trailing data after the JSON value")
	}
	return v, nil
}

// At walks object keys, returning nil when any step is missing or is not
// an object (jq's .a.b.c, without its errors).
func At(v any, keys ...string) any {
	for _, k := range keys {
		obj, ok := v.(map[string]any)
		if !ok {
			return nil
		}
		v = obj[k]
	}
	return v
}

// Or returns the first value that is neither null nor false, like jq's //.
func Or(vs ...any) any {
	for _, v := range vs {
		if v != nil && v != false {
			return v
		}
	}
	return nil
}

// numeric is what jq's tonumber accepts in a string, surrounding spaces
// aside: a decimal with an optional sign and exponent.
var numeric = regexp.MustCompile(`^[+-]?([0-9]+\.?[0-9]*|\.[0-9]+)([eE][+-]?[0-9]+)?$`)

// Num reads a number, or a string holding one ("42", "12.5e1"). Values
// beyond float64 are clamped to its largest, as jq does.
func Num(v any) (float64, bool) {
	var s string
	switch x := v.(type) {
	case json.Number:
		s = string(x)
	case string:
		s = strings.TrimSpace(x)
		if !numeric.MatchString(s) {
			return 0, false
		}
	default:
		return 0, false
	}
	f, err := strconv.ParseFloat(s, 64)
	if err != nil && !errors.Is(err, strconv.ErrRange) {
		return 0, false
	}
	if math.IsInf(f, 0) {
		f = math.Copysign(math.MaxFloat64, f)
	}
	return f, true
}

// Pct reads a percentage: floored, and 0 when negative.
func Pct(v any) (int, bool) {
	f, ok := Num(v)
	if !ok {
		return 0, false
	}
	f = math.Floor(f)
	if f < 0 {
		return 0, true
	}
	if f > math.MaxInt32 {
		f = math.MaxInt32
	}
	return int(f), true
}

// Text renders a value as plain terminal text: strings as they are, other
// values as JSON, with control characters (escape sequences) removed.
func Text(v any) string {
	var s string
	switch x := v.(type) {
	case nil:
		return ""
	case string:
		s = x
	case json.Number:
		f, _ := Num(x)
		s = FormatNumber(f)
	default:
		var b bytes.Buffer
		enc := json.NewEncoder(&b)
		enc.SetEscapeHTML(false)
		if enc.Encode(x) != nil {
			return ""
		}
		s = strings.TrimSuffix(b.String(), "\n")
	}
	return strings.Map(func(r rune) rune {
		if unicode.IsControl(r) {
			return -1
		}
		return r
	}, s)
}

// FormatNumber prints a number the way jq does: whole numbers without a
// fraction or exponent, others in their shortest form.
func FormatNumber(f float64) string {
	if f == math.Trunc(f) && math.Abs(f) < 1e17 {
		return strconv.FormatFloat(f, 'f', -1, 64)
	}
	return strconv.FormatFloat(f, 'g', -1, 64)
}

// Path renders a path as text with forward slashes and no trailing slash,
// so a Windows C:\Users\me\proj\ reads C:/Users/me/proj. A lone "/" stays.
func Path(v any) string {
	p := strings.ReplaceAll(Text(v), `\`, "/")
	if len(p) > 1 && strings.HasSuffix(p, "/") {
		p = strings.TrimRight(p, "/")
	}
	return p
}
