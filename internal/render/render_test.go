package render

import (
	"os"
	"strings"
	"testing"

	"github.com/windagency/cc-statusline/internal/payload"
)

// fullNow is the moment tests/fixtures/full.json was captured: its cache
// expires 2850s later, its limits reset 8010s and 309630s later.
const fullNow = 1797294811

func options(git func(string) string) Options {
	if git == nil {
		git = func(string) string { return "" }
	}
	return Options{Style: NewStyle(false), WarnCents: 1000, CritCents: 5000, Now: fullNow, Git: git}
}

func renderJSON(t *testing.T, js string, opts Options) string {
	t.Helper()
	v, err := payload.Parse(strings.NewReader(js))
	if err != nil {
		t.Fatal(err)
	}
	return Render(v, opts)
}

func fixture(t *testing.T, name string) string {
	t.Helper()
	b, err := os.ReadFile("../../tests/fixtures/" + name + ".json")
	if err != nil {
		t.Fatal(err)
	}
	return string(b)
}

func TestRenderFullFixture(t *testing.T) {
	git := func(dir string) string {
		if dir != "/tmp/demo-project" {
			t.Errorf("git asked about %q", dir)
		}
		return "main*"
	}
	want := "Opus 5.5 · medium · think │ demo-project on main* │ “Demo session” │ v2.1.334\n" +
		"ctx ▰▰▱▱▱▱▱▱▱▱ 16% 161k/1M │ ● cache 47m left ttl 1h · hit 98% │ +180 -2\n" +
		"$64.64 │ ⏱ 2d22h (api 1h15m) │ 5h ▱▱▱▱▱ 5% ↻2h13m │ 7d ▰▰▱▱▱ 35% ↻3d14h\n"
	if got := renderJSON(t, fixture(t, "full"), options(git)); got != want {
		t.Errorf("got:\n%s\nwant:\n%s", got, want)
	}
}

func TestRenderMinimalFixture(t *testing.T) {
	want := "Sonnet 5.5 │ tmp │ v1.0.0\n" +
		"ctx ▱▱▱▱▱▱▱▱▱▱ – │ +0 -0\n" +
		"$0.00 │ ⏱ 1s (api 0s)\n"
	if got := renderJSON(t, fixture(t, "minimal"), options(nil)); got != want {
		t.Errorf("got:\n%s\nwant:\n%s", got, want)
	}
}

func TestRenderEmptyObject(t *testing.T) {
	want := "?\nctx ▱▱▱▱▱▱▱▱▱▱ – │ +0 -0\n"
	if got := renderJSON(t, `{}`, options(nil)); got != want {
		t.Errorf("got %q, want %q", got, want)
	}
}

func TestRenderLineOneExtras(t *testing.T) {
	js := `{"model":{"id":"m"},"fast_mode":true,"agent":{"name":"rev"},"vim":{"mode":"NORMAL"},` +
		`"output_style":{"name":"Explanatory"},"cwd":"C:\\w\\proj\\sub","workspace":{"project_dir":"C:\\w\\proj"}}`
	got := strings.SplitN(renderJSON(t, js, options(nil)), "\n", 2)[0]
	want := "m ⚡fast · agent:rev │ proj/sub │ style:Explanatory │ NORMAL"
	if got != want {
		t.Errorf("got %q, want %q", got, want)
	}
}

func TestRenderWhere(t *testing.T) {
	cases := []struct{ js, want string }{
		{`{"workspace":{"current_dir":"/a/proj","project_dir":"/a/proj"}}`, "proj"},
		{`{"workspace":{"current_dir":"/a/proj/x/y","project_dir":"/a/proj"}}`, "proj/x/y"},
		{`{"workspace":{"current_dir":"/b/other","project_dir":"/a/proj"}}`, "other"},
		{`{"workspace":{"current_dir":"/a/projects","project_dir":"/a/proj"}}`, "projects"},
		{`{"cwd":"/c/old"}`, "old"},
	}
	for _, c := range cases {
		line := strings.SplitN(renderJSON(t, c.js, options(nil)), "\n", 2)[0]
		if want := "? │ " + c.want; line != want {
			t.Errorf("%s: got %q, want %q", c.js, line, want)
		}
	}
}

func TestRenderBranchWithoutFolder(t *testing.T) {
	// git_info falls back to the project when there is no cwd.
	line := strings.SplitN(renderJSON(t, `{}`, options(func(string) string { return "dev" })), "\n", 2)[0]
	if line != "? │ on dev" {
		t.Errorf("got %q", line)
	}
}

func TestRenderContextDetails(t *testing.T) {
	js := `{"context_window":{"used_percentage":"91.7","context_window_size":200000,` +
		`"current_usage":{"input_tokens":"150000","cache_read_input_tokens":32000}},"exceeds_200k_tokens":true}`
	line := strings.Split(renderJSON(t, js, options(nil)), "\n")[1]
	if want := "ctx ▰▰▰▰▰▰▰▰▰▱ 91% 182k/200k >200k │ +0 -0"; line != want {
		t.Errorf("got %q, want %q", line, want)
	}
}

// Since Claude Code 2.1.336, used_percentage is measured against the
// auto-compact window, so it can differ from the share of the full window.
func TestRenderContextCompactAndWindow(t *testing.T) {
	for _, c := range []struct{ name, cw, want string }{
		{"they differ", `{"used_percentage":36,"context_window_size":1000000,"current_usage":{"input_tokens":144000}}`,
			"ctx ▰▰▰▰▱▱▱▱▱▱ compact 36% · window 14% 144k/1M │ +0 -0"},
		{"window rounds", `{"used_percentage":80,"context_window_size":200000,"current_usage":{"input_tokens":1,"cache_creation_input_tokens":"2","cache_read_input_tokens":28896}}`,
			"ctx ▰▰▰▰▰▰▰▰▱▱ compact 80% · window 14% 29k/200k │ +0 -0"},
		{"window rounds half up", `{"used_percentage":80,"context_window_size":200000,"current_usage":{"input_tokens":29000}}`,
			"ctx ▰▰▰▰▰▰▰▰▱▱ compact 80% · window 15% 29k/200k │ +0 -0"},
		{"rounding as Claude Code did before 2.1.336", `{"used_percentage":92,"context_window_size":200000,"current_usage":{"input_tokens":183000}}`,
			"ctx ▰▰▰▰▰▰▰▰▰▱ 92% 183k/200k │ +0 -0"},
		{"they match", `{"used_percentage":14.6,"context_window_size":1000000,"current_usage":{"input_tokens":144000}}`,
			"ctx ▰▱▱▱▱▱▱▱▱▱ 14% 144k/1M │ +0 -0"},
		{"no size", `{"used_percentage":36,"current_usage":{"input_tokens":144000}}`,
			"ctx ▰▰▰▰▱▱▱▱▱▱ 36% │ +0 -0"},
		{"zero size", `{"used_percentage":36,"context_window_size":0,"current_usage":{"input_tokens":144000}}`,
			"ctx ▰▰▰▰▱▱▱▱▱▱ 36% 144k/0 │ +0 -0"},
		{"negative size", `{"used_percentage":36,"context_window_size":-5,"current_usage":{"input_tokens":144000}}`,
			"ctx ▰▰▰▰▱▱▱▱▱▱ 36% 144k/-5 │ +0 -0"},
		{"huge tokens", `{"used_percentage":36,"context_window_size":1,"current_usage":{"input_tokens":1e300}}`,
			"ctx ▰▰▰▰▱▱▱▱▱▱ compact 36% · window 2147483647% 1e+294M/1 │ +0 -0"},
	} {
		line := strings.Split(renderJSON(t, `{"context_window":`+c.cw+`}`, options(nil)), "\n")[1]
		if line != c.want {
			t.Errorf("%s: got %q, want %q", c.name, line, c.want)
		}
	}
}

func TestRenderColdCache(t *testing.T) {
	js := `{"prompt_cache":{"warm":false,"recache_tokens_if_cold":161103,"ttl":"5m"}}`
	line := strings.Split(renderJSON(t, js, options(nil)), "\n")[1]
	if want := "ctx ▱▱▱▱▱▱▱▱▱▱ – │ ○ cache cold (re-cache 161k) ttl 5m │ +0 -0"; line != want {
		t.Errorf("got %q, want %q", line, want)
	}
}

func TestRenderStripsControlCharacters(t *testing.T) {
	out := renderJSON(t, `{"model":{"display_name":"Op\u001b[31mus"},"session_name":"a\u0007b"}`, options(nil))
	if strings.ContainsAny(out, "\x1b\x07") {
		t.Errorf("control character in %q", out)
	}
}

func TestRenderColoursEveryLineAndResets(t *testing.T) {
	opts := options(nil)
	opts.Style = NewStyle(true)
	out := renderJSON(t, fixture(t, "full"), opts)
	for _, line := range strings.Split(strings.TrimSuffix(out, "\n"), "\n") {
		if !strings.Contains(line, "\x1b[") {
			t.Errorf("no colour in %q", line)
		}
		if tail := line[strings.LastIndex(line, "\x1b[0m")+4:]; strings.Contains(tail, "\x1b[") {
			t.Errorf("colour left open in %q", line)
		}
	}
}

func TestRenderMonthAndExtra(t *testing.T) {
	type call struct {
		session   string
		cents     int64
		exhausted bool
	}
	var calls []call
	opts := options(nil)
	opts.Spend = func(session string, cents int64, exhausted bool) (int64, int64, bool) {
		calls = append(calls, call{session, cents, exhausted})
		return 14230, 420, true
	}
	js := `{"session_id":"s1","cost":{"total_cost_usd":0.81},
		"rate_limits":{"five_hour":{"used_percentage":100},"seven_day":{"used_percentage":35}}}`
	got := renderJSON(t, js, opts)
	if want := "$0.81 · month $142.30 · extra ≈$4.20 │ 5h ▰▰▰▰▰ 100%"; !strings.Contains(got, want) {
		t.Errorf("got:\n%s\nwant it to contain %q", got, want)
	}
	if len(calls) != 1 || calls[0] != (call{"s1", 81, true}) {
		t.Errorf("calls: %+v", calls)
	}
}

func TestRenderMonthWithoutExtra(t *testing.T) {
	var exhausted bool
	opts := options(nil)
	opts.Spend = func(_ string, _ int64, e bool) (int64, int64, bool) { exhausted = e; return 100, 0, true }
	got := renderJSON(t, `{"cost":{"total_cost_usd":1},"rate_limits":{"seven_day":{"used_percentage":99.9}}}`, opts)
	if !strings.Contains(got, "$1.00 · month $1.00 │ 7d") || strings.Contains(got, "extra") {
		t.Errorf("got:\n%s", got)
	}
	if exhausted {
		t.Error("99.9% counted as used up")
	}
}

func TestRenderNoMonthWithoutCostOrLedger(t *testing.T) {
	opts := options(nil)
	asked := false
	opts.Spend = func(string, int64, bool) (int64, int64, bool) { asked = true; return 0, 0, false }
	if got := renderJSON(t, `{"cost":{"total_cost_usd":1}}`, opts); strings.Contains(got, "month") {
		t.Errorf("got:\n%s", got)
	}
	asked = false
	renderJSON(t, `{"cost":{}}`, opts)
	if asked {
		t.Error("asked for totals without a session cost")
	}
}

func TestRenderMonthColours(t *testing.T) {
	opts := options(nil)
	opts.Style = NewStyle(true)
	opts.Spend = func(string, int64, bool) (int64, int64, bool) { return 100, 50, true }
	got := renderJSON(t, `{"cost":{"total_cost_usd":1}}`, opts)
	want := " \x1b[2m·\x1b[0m \x1b[2mmonth\x1b[0m $1.00 \x1b[2m·\x1b[0m \x1b[33mextra ≈$0.50\x1b[0m"
	if !strings.Contains(got, want) {
		t.Errorf("got %q", got)
	}
}

func TestRenderExtraAgainstALimit(t *testing.T) {
	for _, c := range []struct {
		extra, limit int64
		want         string
	}{
		{2140, 5000, "$1.00 · month $1.00 · extra ▰▰▱▱▱ ≈$21.40/$50\n"},
		{0, 5000, "$1.00 · month $1.00 · extra ▱▱▱▱▱ ≈$0.00/$50\n"},
		{300, 1250, "$1.00 · month $1.00 · extra ▰▱▱▱▱ ≈$3.00/$12.50\n"},
		{6000, 5000, "$1.00 · month $1.00 · extra ▰▰▰▰▰ ≈$60.00/$50\n"},
		{2140, 0, "$1.00 · month $1.00 · extra ≈$21.40\n"},
	} {
		opts := options(nil)
		opts.ExtraLimitCents = c.limit
		extra := c.extra
		opts.Spend = func(string, int64, bool) (int64, int64, bool) { return 100, extra, true }
		got := renderJSON(t, `{"cost":{"total_cost_usd":1}}`, opts)
		if !strings.HasSuffix(got, c.want) {
			t.Errorf("extra %d, limit %d: got\n%s\nwant it to end with %q", c.extra, c.limit, got, c.want)
		}
	}
}

func TestRenderExtraLimitColours(t *testing.T) {
	for _, c := range []struct {
		extra int64
		want  string
	}{
		{2000, " \x1b[2m·\x1b[0m extra \x1b[32m▰▰▱▱▱ ≈$20.00/$50\x1b[0m"},
		{2600, " \x1b[2m·\x1b[0m extra \x1b[33m▰▰▰▱▱ ≈$26.00/$50\x1b[0m"},
		{4000, " \x1b[2m·\x1b[0m extra \x1b[31m▰▰▰▰▱ ≈$40.00/$50\x1b[0m"},
	} {
		opts := options(nil)
		opts.Style = NewStyle(true)
		opts.ExtraLimitCents = 5000
		extra := c.extra
		opts.Spend = func(string, int64, bool) (int64, int64, bool) { return 100, extra, true }
		if got := renderJSON(t, `{"cost":{"total_cost_usd":1}}`, opts); !strings.Contains(got, c.want) {
			t.Errorf("extra %d: got %q, want %q in it", c.extra, got, c.want)
		}
	}
}
