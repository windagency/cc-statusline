package render

import (
	"math"
	"strconv"
	"strings"

	"github.com/windagency/cc-statusline/internal/payload"
)

// Options carries everything a render needs besides the payload.
type Options struct {
	Style     Style
	WarnCents int64   // session cost turning yellow
	CritCents int64   // session cost turning red
	Now       float64 // epoch seconds, for countdowns
	// Git returns "branch[*]" or "@sha7[*]" for a folder, or "" when it is
	// not a repository.
	Git func(dir string) string
	// Spend records the session's cost, in cents, and returns this month's
	// totals across sessions, in cents. exhausted is true while a plan
	// limit is used up. Nil, or not ok, leaves the totals out.
	Spend func(session string, cents int64, exhausted bool) (month, extra int64, ok bool)
	// ExtraLimitCents is the user's spend limit for usage credits, in
	// cents; above 0, the extra is shown against it with a bar.
	ExtraLimitCents int64
}

// Render returns the statusline: two or three lines, each ending in \n.
func Render(v any, o Options) string {
	lines := []string{lineOne(v, o), lineTwo(v, o)}
	if l3 := lineThree(v, o); l3 != "" {
		lines = append(lines, l3)
	}
	return strings.Join(lines, "\n") + "\n"
}

// isTrue mirrors bash's [[ $x == true ]] on a value jq printed.
func isTrue(v any) bool { return payload.Text(v) == "true" }

func lineOne(v any, o Options) string {
	s := o.Style
	dot := " " + s.Dim + "·" + s.Reset + " "

	var b strings.Builder
	b.WriteString(s.Bold + s.Magenta + payload.Text(payload.Or(payload.At(v, "model", "display_name"), payload.At(v, "model", "id"), "?")) + s.Reset)
	if effort := payload.Text(payload.At(v, "effort", "level")); effort != "" {
		b.WriteString(dot + effort)
	}
	if isTrue(payload.At(v, "thinking", "enabled")) {
		b.WriteString(dot + "think")
	}
	if isTrue(payload.At(v, "fast_mode")) {
		b.WriteString(" " + s.Yellow + "⚡fast" + s.Reset)
	}
	if agent := payload.Text(payload.At(v, "agent", "name")); agent != "" {
		b.WriteString(dot + s.Cyan + "agent:" + agent + s.Reset)
	}

	if where := where(v, o); where != "" {
		b.WriteString(s.Sep() + where)
	}
	if session := payload.Text(payload.At(v, "session_name")); session != "" {
		b.WriteString(s.Sep() + s.Dim + "“" + session + "”" + s.Reset)
	}
	if style := payload.Text(payload.Or(payload.At(v, "output_style", "name"), "default")); style != "default" {
		b.WriteString(s.Sep() + "style:" + style)
	}
	if vim := payload.Text(payload.At(v, "vim", "mode")); vim != "" {
		b.WriteString(s.Sep() + vim)
	}
	if version := payload.Text(payload.At(v, "version")); version != "" {
		b.WriteString(s.Sep() + s.Dim + "v" + version + s.Reset)
	}
	return b.String()
}

// where is "folder[/subfolder] on branch[*]".
func where(v any, o Options) string {
	s := o.Style
	ws := payload.At(v, "workspace")
	cwd := payload.Path(payload.Or(payload.At(ws, "current_dir"), payload.At(v, "cwd")))
	proj := payload.Path(payload.Or(payload.At(ws, "project_dir"), payload.At(ws, "current_dir"), payload.At(v, "cwd")))

	out := ""
	switch {
	case cwd != "" && cwd != proj && strings.HasPrefix(cwd, proj+"/"):
		out = s.Blue + base(proj) + s.Reset + s.Dim + "/" + strings.TrimPrefix(cwd, proj+"/") + s.Reset
	case cwd != "" && cwd != proj:
		out = s.Blue + base(cwd) + s.Reset
	case proj != "":
		out = s.Blue + base(proj) + s.Reset
	}

	dir := cwd
	if dir == "" {
		dir = proj
	}
	if info := o.Git(dir); info != "" {
		if out != "" {
			out += " "
		}
		out += s.Dim + "on" + s.Reset + " " + s.Cyan + info + s.Reset
	}
	return out
}

// base is the last path element, like bash's ${p##*/}.
func base(p string) string { return p[strings.LastIndex(p, "/")+1:] }

func lineTwo(v any, o Options) string {
	s := o.Style
	cw := payload.At(v, "context_window")
	pct, known := payload.Pct(payload.At(cw, "used_percentage"))

	var b strings.Builder
	if !known {
		b.WriteString(s.Context(0, false))
	} else if size := Human(payload.At(cw, "context_window_size")); size == "" {
		b.WriteString(s.Context(pct, true))
	} else {
		u := payload.At(cw, "current_usage")
		used := 0.0
		for _, k := range []string{"input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens"} {
			n, _ := payload.Num(payload.At(u, k))
			used += n
		}
		tokens := humanCount(used) + "/" + size
		// Since Claude Code 2.1.336, used_percentage is of the auto-compact
		// window: when the full window's share differs, show both.
		if window, ok := windowPct(used, payload.At(cw, "context_window_size")); ok && window != pct {
			b.WriteString("ctx " + s.Level(pct) + Bar(pct, 10) + " compact " + strconv.Itoa(pct) + "%" + s.Reset +
				" " + s.Dim + "·" + s.Reset + " " + s.Dim + "window " + strconv.Itoa(window) + "% " + tokens + s.Reset)
		} else {
			b.WriteString(s.Context(pct, true) + " " + s.Dim + tokens + s.Reset)
		}
	}
	if known && isTrue(payload.At(v, "exceeds_200k_tokens")) {
		b.WriteString(" " + s.Yellow + ">200k" + s.Reset)
	}

	if pc := payload.At(v, "prompt_cache"); pc != nil {
		b.WriteString(s.Sep() + cache(pc, o))
	}
	b.WriteString(s.Sep() + s.Green + "+" + wholeOrZero(payload.At(v, "cost", "total_lines_added")) + s.Reset +
		" " + s.Red + "-" + wholeOrZero(payload.At(v, "cost", "total_lines_removed")) + s.Reset)
	return b.String()
}

// windowPct is the share of the full window that used tokens fill, rounded
// as Claude Code rounds used_percentage of the full window: 0 when negative,
// at most math.MaxInt32, and not ok without a positive size.
func windowPct(used float64, size any) (int, bool) {
	n, ok := payload.Num(size)
	if !ok || n <= 0 {
		return 0, false
	}
	f := math.Round(used * 100 / n)
	if f < 0 || math.IsNaN(f) {
		return 0, true
	}
	return int(math.Min(f, math.MaxInt32)), true
}

func cache(pc any, o Options) string {
	s := o.Style
	var out string
	if isTrue(payload.At(pc, "warm")) {
		out = s.Green + "● cache" + s.Reset
		if left := Until(payload.At(pc, "expires_at"), o.Now); left != "" {
			out += " " + left + " left"
		}
	} else {
		out = s.Yellow + "○ cache cold" + s.Reset
		if cold := Human(payload.At(pc, "recache_tokens_if_cold")); cold != "" {
			out += " " + s.Dim + "(re-cache " + cold + ")" + s.Reset
		}
	}
	if ttl := payload.Text(payload.At(pc, "ttl")); ttl != "" {
		out += " " + s.Dim + "ttl " + ttl + s.Reset
	}
	if hit, ok := payload.Num(payload.At(pc, "hit_ratio")); ok {
		out += " " + s.Dim + "·" + s.Reset + " hit " + payload.FormatNumber(math.Floor(hit*100)) + "%"
	}
	return out
}

// wholeOrZero is a floored number, or 0 when it is not one.
func wholeOrZero(v any) string {
	n, _ := payload.Num(v)
	return payload.FormatNumber(math.Floor(n))
}

// spend is " · month $142.30 · extra ≈$4.20", or "" without totals. The
// extra shows once there is some, or always with a limit, as
// "extra ▰▰▱▱▱ ≈$21.40/$50", coloured like the plan limits.
func spend(v any, cents int64, o Options) string {
	if o.Spend == nil {
		return ""
	}
	exhausted := false
	for _, key := range []string{"five_hour", "seven_day"} {
		if pct, ok := payload.Pct(payload.At(v, "rate_limits", key, "used_percentage")); ok && pct >= 100 {
			exhausted = true
		}
	}
	month, extra, ok := o.Spend(payload.Text(payload.At(v, "session_id")), cents, exhausted)
	if !ok {
		return ""
	}
	s := o.Style
	dot := " " + s.Dim + "·" + s.Reset + " "
	out := dot + s.Dim + "month" + s.Reset + " " + Money(month)
	switch {
	case o.ExtraLimitCents > 0:
		pct := int(min(extra*100/o.ExtraLimitCents, 1000))
		out += dot + "extra " + s.Level(pct) + Bar(pct, 5) + " ≈" + Money(extra) + "/" + Limit(o.ExtraLimitCents) + s.Reset
	case extra > 0:
		out += dot + s.Yellow + "extra ≈" + Money(extra) + s.Reset
	}
	return out
}

func lineThree(v any, o Options) string {
	s := o.Style
	var segs []string
	if cents, ok := Cents(payload.At(v, "cost", "total_cost_usd")); ok {
		segs = append(segs, s.Cost(cents, o.WarnCents, o.CritCents)+spend(v, cents, o))
	}
	if wall := Millis(payload.At(v, "cost", "total_duration_ms")); wall != "" {
		t := "⏱ " + wall
		if api := Millis(payload.At(v, "cost", "total_api_duration_ms")); api != "" {
			t += " " + s.Dim + "(api " + api + ")" + s.Reset
		}
		segs = append(segs, t)
	}
	for _, w := range []struct{ label, key string }{{"5h", "five_hour"}, {"7d", "seven_day"}} {
		limit := payload.At(v, "rate_limits", w.key)
		pct, ok := payload.Pct(payload.At(limit, "used_percentage"))
		if !ok {
			continue
		}
		seg := w.label + " " + s.Level(pct) + Bar(pct, 5) + " " + payload.FormatNumber(float64(pct)) + "%" + s.Reset
		if reset := Until(payload.At(limit, "resets_at"), o.Now); reset != "" {
			seg += " " + s.Dim + "↻" + reset + s.Reset
		}
		segs = append(segs, seg)
	}
	return strings.Join(segs, s.Sep())
}
