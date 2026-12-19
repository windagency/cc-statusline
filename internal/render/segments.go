package render

import (
	"fmt"
	"strings"
)

// Style holds the ANSI codes; every one is empty when colour is off.
type Style struct {
	Reset, Bold, Dim                        string
	Red, Yellow, Green, Cyan, Magenta, Blue string
}

// NewStyle returns the colour codes, or empty ones for NO_COLOR.
func NewStyle(colour bool) Style {
	if !colour {
		return Style{}
	}
	return Style{
		Reset: "\x1b[0m", Bold: "\x1b[1m", Dim: "\x1b[2m",
		Red: "\x1b[31m", Yellow: "\x1b[33m", Green: "\x1b[32m",
		Cyan: "\x1b[36m", Magenta: "\x1b[35m", Blue: "\x1b[34m",
	}
}

// Sep separates segments on a line.
func (s Style) Sep() string { return " " + s.Dim + "│" + s.Reset + " " }

// Level is the colour for a usage percentage: red from 80, yellow from 50.
func (s Style) Level(pct int) string {
	switch {
	case pct >= 80:
		return s.Red
	case pct >= 50:
		return s.Yellow
	default:
		return s.Green
	}
}

// Bar draws a percentage as width cells, rounded to the nearest cell.
func Bar(pct, width int) string {
	pct = min(pct, 100)
	filled := (pct*width + 50) / 100
	return strings.Repeat("▰", filled) + strings.Repeat("▱", width-filled)
}

// Context is "ctx <bar> <pct>%", or an empty dim bar when unknown.
func (s Style) Context(pct int, known bool) string {
	if !known {
		return "ctx " + s.Dim + Bar(0, 10) + " –" + s.Reset
	}
	return fmt.Sprintf("ctx %s%s %d%%%s", s.Level(pct), Bar(pct, 10), pct, s.Reset)
}

// Cost is "$12.34", coloured against the warn and crit thresholds in cents.
func (s Style) Cost(cents, warn, crit int64) string {
	colour := s.Green
	switch {
	case cents >= crit:
		colour = s.Red
	case cents >= warn:
		colour = s.Yellow
	}
	return colour + Money(cents) + s.Reset
}

// Limit is a limit the user set: "$50" in whole dollars, else "$12.50".
func Limit(cents int64) string {
	if cents%100 == 0 {
		return fmt.Sprintf("$%d", cents/100)
	}
	return Money(cents)
}

// Money is "$12.34", from whole cents.
func Money(cents int64) string { return fmt.Sprintf("$%d.%02d", cents/100, cents%100) }
