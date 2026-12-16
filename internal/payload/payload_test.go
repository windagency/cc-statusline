package payload

import (
	"encoding/json"
	"strings"
	"testing"
)

func decode(t *testing.T, s string) any {
	t.Helper()
	v, err := Parse(strings.NewReader(s))
	if err != nil {
		t.Fatalf("Parse(%q): %v", s, err)
	}
	return v
}

func TestParseRejectsNonJSON(t *testing.T) {
	for _, s := range []string{"", "not json", "{", `{"a":1}{"b":2}`} {
		if _, err := Parse(strings.NewReader(s)); err == nil {
			t.Errorf("Parse(%q): want an error", s)
		}
	}
}

func TestParseKeepsHugeNumbers(t *testing.T) {
	v := decode(t, `{"a":1e400}`)
	if _, ok := Num(At(v, "a")); !ok {
		t.Error("a number beyond float64 must still parse")
	}
}

func TestAt(t *testing.T) {
	v := decode(t, `{"a":{"b":{"c":3}},"s":"x"}`)
	if got, _ := Num(At(v, "a", "b", "c")); got != 3 {
		t.Errorf("At(a.b.c) = %v, want 3", got)
	}
	for _, path := range [][]string{{"missing"}, {"a", "missing"}, {"s", "b"}, {"a", "b", "c", "d"}} {
		if got := At(v, path...); got != nil {
			t.Errorf("At(%v) = %v, want nil", path, got)
		}
	}
}

func TestOr(t *testing.T) {
	// jq's // skips null and false.
	if got := Or(nil, false, "x", "y"); got != "x" {
		t.Errorf("Or = %v, want x", got)
	}
	if got := Or(nil, false); got != nil {
		t.Errorf("Or = %v, want nil", got)
	}
	if got := Or(json.Number("0"), "y"); got != json.Number("0") {
		t.Errorf("Or must keep 0, got %v", got)
	}
}

func TestNum(t *testing.T) {
	cases := []struct {
		in   any
		want float64
		ok   bool
	}{
		{json.Number("16"), 16, true},
		{json.Number("-2.5"), -2.5, true},
		{json.Number("1e400"), 1.7976931348623157e308, true},
		{"42", 42, true},
		{" 42 ", 42, true},
		{"12.5e1", 125, true},
		{".5", 0.5, true},
		{"5.", 5, true},
		{"", 0, false},
		{"abc", 0, false},
		{"0x10", 0, false},
		{"1_0", 0, false},
		{true, 0, false},
		{nil, 0, false},
		{map[string]any{}, 0, false},
	}
	for _, c := range cases {
		got, ok := Num(c.in)
		if ok != c.ok || got != c.want {
			t.Errorf("Num(%#v) = %v, %v; want %v, %v", c.in, got, ok, c.want, c.ok)
		}
	}
}

func TestPct(t *testing.T) {
	cases := []struct {
		in   any
		want int
		ok   bool
	}{
		{json.Number("42.9"), 42, true},
		{"64", 64, true},
		{json.Number("-3"), 0, true},
		{json.Number("150"), 150, true},
		{nil, 0, false},
		{"x", 0, false},
	}
	for _, c := range cases {
		got, ok := Pct(c.in)
		if ok != c.ok || got != c.want {
			t.Errorf("Pct(%#v) = %v, %v; want %v, %v", c.in, got, ok, c.want, c.ok)
		}
	}
}

func TestText(t *testing.T) {
	cases := []struct {
		in   any
		want string
	}{
		{nil, ""},
		{"plain", "plain"},
		{"a\x1b[31mb\tc\u0085d", "a[31mbcd"},
		{"a\u200db", "a\u200db"}, // a joiner is not a control character
		{json.Number("1.5"), "1.5"},
		{json.Number("1e3"), "1000"},
		{true, "true"},
		{map[string]any{"x": json.Number("1")}, `{"x":1}`},
	}
	for _, c := range cases {
		if got := Text(c.in); got != c.want {
			t.Errorf("Text(%#v) = %q, want %q", c.in, got, c.want)
		}
	}
}

func TestPath(t *testing.T) {
	cases := map[string]string{
		`C:\Users\me\proj\`: "C:/Users/me/proj",
		"/home/me/proj//":   "/home/me/proj",
		"/":                 "/",
		"":                  "",
	}
	for in, want := range cases {
		if got := Path(in); got != want {
			t.Errorf("Path(%q) = %q, want %q", in, got, want)
		}
	}
}
