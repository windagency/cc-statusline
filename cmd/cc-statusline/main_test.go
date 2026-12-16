package main

import (
	"bytes"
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
