// Package render turns a payload into the statusline's three lines.
package render

import (
	"fmt"
	"math"
	"regexp"
	"strconv"

	"github.com/windagency/cc-statusline/internal/payload"
)

// Human formats a token count: 999, 12k, 1.9M. Empty when not a number.
func Human(v any) string {
	n, ok := payload.Num(v)
	if !ok {
		return ""
	}
	return humanCount(n)
}

func humanCount(n float64) string {
	switch {
	case n >= 999500:
		// Tenths of a million, floored, and never below 1M.
		return payload.FormatNumber(math.Max(math.Floor(n/100000), 10)/10) + "M"
	case n >= 1000:
		return payload.FormatNumber(math.Round(n/1000)) + "k"
	default:
		return payload.FormatNumber(math.Floor(n))
	}
}

// Duration formats seconds compactly: 59s, 16m, 1h15m, 2d22h.
func Duration(seconds float64) string {
	s := int64(math.Floor(seconds))
	switch {
	case s >= 86400:
		return fmt.Sprintf("%dd%dh", s/86400, s%86400/3600)
	case s >= 3600:
		return fmt.Sprintf("%dh%02dm", s/3600, s%3600/60)
	case s >= 60:
		return fmt.Sprintf("%dm", s/60)
	default:
		return fmt.Sprintf("%ds", s)
	}
}

// Until formats the time left before an epoch in seconds: "now" once it
// has passed, empty when not a number.
func Until(v any, now float64) string {
	at, ok := payload.Num(v)
	if !ok {
		return ""
	}
	if at-now <= 0 {
		return "now"
	}
	return Duration(at - now)
}

// Millis formats a duration in milliseconds, empty when not a number.
func Millis(v any) string {
	ms, ok := payload.Num(v)
	if !ok {
		return ""
	}
	return Duration(ms / 1000)
}

// Cents reads a cost in US dollars as whole cents, rounded half away from
// zero. A negative cost is 0; $10 trillion or more is dropped.
func Cents(v any) (int64, bool) {
	usd, ok := payload.Num(v)
	switch {
	case !ok || usd >= 1e13:
		return 0, false
	case usd < 0:
		return 0, true
	default:
		return int64(math.Round(usd * 100)), true
	}
}

var plainDecimal = regexp.MustCompile(`^([0-9]+)(?:\.([0-9]+))?$`)

// ThresholdCents reads a cost threshold set by the user, in dollars, as
// whole cents rounded to the nearest. Only a plain decimal is accepted,
// never by locale ("1,5"): anything else gives the default.
func ThresholdCents(s string, def int64) int64 {
	m := plainDecimal.FindStringSubmatch(s)
	if m == nil {
		return def
	}
	dollars, err := strconv.ParseInt(m[1], 10, 64)
	if err != nil || dollars > math.MaxInt64/100-1 {
		return def
	}
	frac := m[2] + "000"
	cents := dollars*100 + int64(frac[0]-'0')*10 + int64(frac[1]-'0')
	if frac[2] >= '5' {
		cents++
	}
	return cents
}
