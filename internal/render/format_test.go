package render

import (
	"encoding/json"
	"testing"
)

func TestHuman(t *testing.T) {
	cases := map[any]string{
		nil:                     "",
		"x":                     "",
		json.Number("0"):        "0",
		json.Number("999.7"):    "999",
		json.Number("1000"):     "1k",
		json.Number("1500"):     "2k",
		json.Number("999400"):   "999k",
		json.Number("999600"):   "1M",
		json.Number("1950000"):  "1.9M",
		json.Number("2000000"):  "2M",
		json.Number("12345678"): "12.3M",
		"200000":                "200k",
	}
	for in, want := range cases {
		if got := Human(in); got != want {
			t.Errorf("Human(%#v) = %q, want %q", in, got, want)
		}
	}
}

func TestDuration(t *testing.T) {
	cases := map[float64]string{
		0:      "0s",
		1.9:    "1s",
		59:     "59s",
		60:     "1m",
		960:    "16m",
		3600:   "1h00m",
		4500:   "1h15m",
		86400:  "1d0h",
		252000: "2d22h",
	}
	for in, want := range cases {
		if got := Duration(in); got != want {
			t.Errorf("Duration(%v) = %q, want %q", in, got, want)
		}
	}
}

func TestUntil(t *testing.T) {
	const now = 1_000_000.25
	cases := map[any]string{
		nil:                    "",
		"soon":                 "",
		json.Number("999999"):  "now",
		json.Number("1000000"): "now",
		json.Number("1000060"): "59s",
		json.Number("1004500"): "1h14m",
		"1252000":              "2d21h",
	}
	for in, want := range cases {
		if got := Until(in, now); got != want {
			t.Errorf("Until(%#v) = %q, want %q", in, got, want)
		}
	}
}

func TestMillis(t *testing.T) {
	cases := map[any]string{
		nil:                    "",
		json.Number("1500"):    "1s",
		json.Number("4500000"): "1h15m",
	}
	for in, want := range cases {
		if got := Millis(in); got != want {
			t.Errorf("Millis(%#v) = %q, want %q", in, got, want)
		}
	}
}

func TestCents(t *testing.T) {
	cases := []struct {
		in   any
		want int64
		ok   bool
	}{
		{json.Number("12.345"), 1235, true},
		{json.Number("64.64"), 6464, true},
		{"0.005", 1, true},
		{json.Number("-3"), 0, true},
		{json.Number("1e13"), 0, false},
		{nil, 0, false},
		{"x", 0, false},
	}
	for _, c := range cases {
		got, ok := Cents(c.in)
		if ok != c.ok || got != c.want {
			t.Errorf("Cents(%#v) = %v, %v; want %v, %v", c.in, got, ok, c.want, c.ok)
		}
	}
}

func TestThresholdCents(t *testing.T) {
	cases := []struct {
		in   string
		def  int64
		want int64
	}{
		{"10", 1000, 1000},
		{"12.345", 0, 1235},
		{"0.5", 0, 50},
		{"7", 0, 700},
		{"", 5000, 5000},
		{"1e2", 5000, 5000},
		{"-5", 5000, 5000},
		{"1,5", 1000, 1000},
		{" 10", 1000, 1000},
	}
	for _, c := range cases {
		if got := ThresholdCents(c.in, c.def); got != c.want {
			t.Errorf("ThresholdCents(%q, %v) = %v, want %v", c.in, c.def, got, c.want)
		}
	}
}
