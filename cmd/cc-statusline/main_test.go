package main

import (
	"bytes"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func runWith(t *testing.T, args []string, stdin string, env map[string]string) (string, int) {
	t.Helper()
	out, _, code := runFull(t, args, stdin, env)
	return out, code
}

func runFull(t *testing.T, args []string, stdin string, env map[string]string) (string, string, int) {
	t.Helper()
	if env == nil {
		env = map[string]string{}
	}
	if _, set := env["XDG_RUNTIME_DIR"]; !set {
		env["XDG_RUNTIME_DIR"] = t.TempDir()
	}
	var out, errOut bytes.Buffer
	code := run(args, strings.NewReader(stdin), &out, &errOut, func(k string) string { return env[k] }, time.Unix(1797294811, 0))
	return out.String(), errOut.String(), code
}

func TestRendersThePayload(t *testing.T) {
	out, code := runWith(t, nil, `{"model":{"display_name":"Opus"}}`, map[string]string{"NO_COLOR": "1"})
	if code != 0 || out != "Opus\nctx ▱▱▱▱▱▱▱▱▱▱ – │ +0 -0\n" {
		t.Errorf("exit %d, output %q", code, out)
	}
}

func TestColourUnlessNoColor(t *testing.T) {
	out, _ := runWith(t, nil, `{}`, nil)
	if !strings.Contains(out, "\x1b[") {
		t.Errorf("no colour without NO_COLOR: %q", out)
	}
	out, _ = runWith(t, nil, `{}`, map[string]string{"NO_COLOR": "1"})
	if strings.Contains(out, "\x1b[") {
		t.Errorf("colour despite NO_COLOR: %q", out)
	}
}

func TestUnreadableInput(t *testing.T) {
	for _, in := range []string{"", "not json", `{"model":`, "[1,2]", `"text"`, "42"} {
		out, code := runWith(t, nil, in, nil)
		if code != 0 || out != "statusline: unreadable input\n" {
			t.Errorf("%q: exit %d, output %q", in, code, out)
		}
	}
}

func TestNullRendersLikeAnEmptyObject(t *testing.T) {
	// jq reads fields of null as null, so the script renders it.
	null, _ := runWith(t, nil, "null", nil)
	empty, _ := runWith(t, nil, "{}", nil)
	if null != empty {
		t.Errorf("null: %q, {}: %q", null, empty)
	}
}

func TestCostThresholds(t *testing.T) {
	js := `{"cost":{"total_cost_usd":7}}`
	cases := []struct {
		env    map[string]string
		colour string
	}{
		{map[string]string{}, "\x1b[32m$7.00"},
		{map[string]string{"STATUSLINE_COST_WARN": "5"}, "\x1b[33m$7.00"},
		{map[string]string{"STATUSLINE_COST_WARN": "1", "STATUSLINE_COST_CRIT": "6.995"}, "\x1b[31m$7.00"},
		{map[string]string{"STATUSLINE_COST_WARN": "5,0"}, "\x1b[32m$7.00"},
	}
	for _, c := range cases {
		out, _ := runWith(t, nil, js, c.env)
		if !strings.Contains(out, c.colour) {
			t.Errorf("%v: want %q in %q", c.env, c.colour, out)
		}
	}
}

func TestGitTTL(t *testing.T) {
	cases := map[string]int64{"": 5, "0": 0, "30": 30, "x": 5, "-1": 5, "1.5": 5}
	for in, want := range cases {
		if got := gitTTL(in); got != want {
			t.Errorf("gitTTL(%q) = %d, want %d", in, got, want)
		}
	}
}

func TestVersion(t *testing.T) {
	out, code := runWith(t, []string{"version"}, "", nil)
	if code != 0 || out != "cc-statusline "+version+"\n" {
		t.Errorf("exit %d, output %q", code, out)
	}
}

func TestUnknownCommand(t *testing.T) {
	out, errOut, code := runFull(t, []string{"frobnicate"}, "", nil)
	if code != 2 || out != "" || !strings.Contains(errOut, "usage") {
		t.Errorf("exit %d, stdout %q, stderr %q", code, out, errOut)
	}
}

func TestInstallAndUninstall(t *testing.T) {
	cfg := filepath.Join(t.TempDir(), ".claude")
	env := map[string]string{"CLAUDE_CONFIG_DIR": cfg}
	out, errOut, code := runFull(t, []string{"install"}, "", env)
	if code != 0 || !strings.Contains(out, "Installed") {
		t.Fatalf("install: exit %d, stdout %q, stderr %q", code, out, errOut)
	}
	b, err := os.ReadFile(filepath.Join(cfg, "settings.json"))
	if err != nil || !strings.Contains(string(b), `"statusLine"`) {
		t.Fatalf("settings after install: %s, %v", b, err)
	}
	if _, _, code := runFull(t, []string{"uninstall"}, "", env); code != 0 {
		t.Fatalf("uninstall: exit %d", code)
	}
	if b, _ := os.ReadFile(filepath.Join(cfg, "settings.json")); strings.Contains(string(b), "statusLine") {
		t.Errorf("settings after uninstall: %s", b)
	}
}

func TestInstallDefaultsToTheHomeFolder(t *testing.T) {
	home := t.TempDir()
	if _, _, code := runFull(t, []string{"install"}, "", map[string]string{"HOME": home, "USERPROFILE": home}); code != 0 {
		t.Fatalf("exit %d", code)
	}
	if _, err := os.Stat(filepath.Join(home, ".claude", "settings.json")); err != nil {
		t.Error(err)
	}
}

func TestInstallRefusesBadSettings(t *testing.T) {
	cfg := t.TempDir()
	if err := os.WriteFile(filepath.Join(cfg, "settings.json"), []byte("[]"), 0o644); err != nil {
		t.Fatal(err)
	}
	_, errOut, code := runFull(t, []string{"install"}, "", map[string]string{"CLAUDE_CONFIG_DIR": cfg})
	if code != 1 || !strings.Contains(errOut, "must hold a single JSON object") {
		t.Errorf("exit %d, stderr %q", code, errOut)
	}
}

func TestHelp(t *testing.T) {
	for _, arg := range []string{"help", "-h", "--help"} {
		out, _, code := runFull(t, []string{arg}, "", nil)
		if code != 0 || !strings.Contains(out, "install") {
			t.Errorf("%s: exit %d, output %q", arg, code, out)
		}
	}
}

func TestUsageListsEveryCommand(t *testing.T) {
	out, _, _ := runFull(t, []string{"help"}, "", nil)
	for _, cmd := range []string{"install", "uninstall", "version", "help"} {
		if !strings.Contains(out, "\n  "+cmd+" ") {
			t.Errorf("usage does not list %q:\n%s", cmd, out)
		}
	}
}

func TestStablePath(t *testing.T) {
	dir := t.TempDir()
	real := filepath.Join(dir, "Cellar", "1.0", "cc-statusline")
	other := filepath.Join(dir, "other", "cc-statusline")
	for _, p := range []string{real, other} {
		if err := os.MkdirAll(filepath.Dir(p), 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(p, []byte("x"), 0o755); err != nil {
			t.Fatal(err)
		}
	}
	onPath := filepath.Join(dir, "bin", "cc-statusline")
	if err := os.MkdirAll(filepath.Dir(onPath), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(real, onPath); err != nil {
		t.Skip("no symlinks:", err)
	}
	found := func(string) (string, error) { return onPath, nil }
	if got := stablePath(real, found); got != onPath {
		t.Errorf("same program on PATH: got %q, want %q", got, onPath)
	}
	if got := stablePath(other, found); got != other {
		t.Errorf("a different program on PATH: got %q, want %q", got, other)
	}
	missing := func(string) (string, error) { return "", os.ErrNotExist }
	if got := stablePath(real, missing); got != real {
		t.Errorf("not on PATH: got %q", got)
	}
}

func TestMonthlySpendIsKeptInTheConfigFolder(t *testing.T) {
	cfg := t.TempDir()
	env := map[string]string{"NO_COLOR": "1", "CLAUDE_CONFIG_DIR": cfg}
	out, _ := runWith(t, nil, `{"session_id":"s1","cost":{"total_cost_usd":1.25}}`, env)
	if !strings.Contains(out, "$1.25 · month $1.25\n") {
		t.Errorf("output %q", out)
	}
	// time.Unix(1797294811) is in December 2026.
	b, err := os.ReadFile(filepath.Join(cfg, "cc-statusline", "spend", "2026-12", "s1"))
	if err != nil || string(b) != "125\t125\t0\n" {
		t.Errorf("ledger %q, %v", b, err)
	}
	out, _ = runWith(t, nil, `{"session_id":"s2","cost":{"total_cost_usd":2},"rate_limits":{"five_hour":{"used_percentage":100}}}`, env)
	if !strings.Contains(out, "$2.00 · month $3.25 · extra ≈$2.00 │") {
		t.Errorf("output %q", out)
	}
}

func TestMonthlySpendDefaultsToTheHomeFolder(t *testing.T) {
	home := t.TempDir()
	runWith(t, nil, `{"session_id":"s1","cost":{"total_cost_usd":1}}`, map[string]string{"HOME": home})
	if _, err := os.Stat(filepath.Join(home, ".claude", "cc-statusline", "spend", "2026-12", "s1")); err != nil {
		t.Error(err)
	}
}

func TestNoMonthlySpendWithoutAFolder(t *testing.T) {
	out, _ := runWith(t, nil, `{"session_id":"s1","cost":{"total_cost_usd":1}}`, map[string]string{"NO_COLOR": "1"})
	if strings.Contains(out, "month") {
		t.Errorf("output %q", out)
	}
}

func TestExtraLimit(t *testing.T) {
	js := `{"session_id":"s1","cost":{"total_cost_usd":1}}`
	for limit, want := range map[string]string{
		"50":             " · extra ▱▱▱▱▱ ≈$0.00/$50\n",
		"12.5":           " · extra ▱▱▱▱▱ ≈$0.00/$12.50\n",
		"":               " · month $1.00\n",
		"0":              " · month $1.00\n",
		"0.004":          " · month $1.00\n",
		"-5":             " · month $1.00\n",
		"1e2":            " · month $1.00\n",
		"5,0":            " · month $1.00\n",
		"bogus":          " · month $1.00\n",
		"9999999999999":  " · extra ▱▱▱▱▱ ≈$0.00/$9999999999999\n",
		"10000000000000": " · month $1.00\n",
	} {
		env := map[string]string{"NO_COLOR": "1", "CLAUDE_CONFIG_DIR": t.TempDir(), "STATUSLINE_EXTRA_LIMIT": limit}
		if out, _ := runWith(t, nil, js, env); !strings.HasSuffix(out, want) {
			t.Errorf("limit %q: output %q, want it to end with %q", limit, out, want)
		}
	}
}
