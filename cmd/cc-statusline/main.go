// Command cc-statusline prints Claude Code's statusline: model, context,
// cache, cost and plan limits at a glance. Claude Code runs it with the
// session JSON on stdin. Rendering never fails: a missing or malformed
// field is simply left out.
//
// Settings (environment):
//
//	STATUSLINE_COST_WARN   session cost turning yellow, USD (default 10)
//	STATUSLINE_COST_CRIT   session cost turning red, USD    (default 50)
//	STATUSLINE_GIT_TTL     seconds to cache git status      (default 5)
//	NO_COLOR               disable ANSI colours when set
package main

import (
	"fmt"
	"io"
	"os"
	"regexp"
	"runtime"
	"strconv"
	"time"

	"github.com/windagency/cc-statusline/internal/gitinfo"
	"github.com/windagency/cc-statusline/internal/payload"
	"github.com/windagency/cc-statusline/internal/render"
)

// version is set at build time with -ldflags "-X main.version=...".
var version = "dev"

const usage = "usage: cc-statusline [version]\n" +
	"  with no command, reads Claude Code's session JSON on stdin and prints the statusline\n"

func main() {
	os.Exit(run(os.Args[1:], os.Stdin, os.Stdout, os.Stderr, getenv, time.Now()))
}

// getenv is os.Getenv, with the temp folder Windows uses in place of TMPDIR.
func getenv(key string) string {
	v := os.Getenv(key)
	if v == "" && key == "TMPDIR" && runtime.GOOS == "windows" {
		v = os.TempDir()
	}
	return v
}

func run(args []string, stdin io.Reader, stdout, stderr io.Writer, getenv func(string) string, now time.Time) int {
	switch {
	case len(args) == 0:
		fmt.Fprint(stdout, statusline(stdin, getenv, now))
		return 0
	case len(args) == 1 && args[0] == "version":
		fmt.Fprintf(stdout, "cc-statusline %s\n", version)
		return 0
	default:
		fmt.Fprint(stderr, usage)
		return 2
	}
}

func statusline(stdin io.Reader, getenv func(string) string, now time.Time) string {
	v, err := payload.Parse(stdin)
	if _, isObject := v.(map[string]any); err != nil || (v != nil && !isObject) {
		return "statusline: unreadable input\n"
	}
	git := gitinfo.Lookup{
		CacheDir: gitinfo.DefaultCacheDir(getenv, strconv.Itoa(os.Getuid())),
		TTL:      gitTTL(getenv("STATUSLINE_GIT_TTL")),
		Now:      now.Unix(),
	}
	return render.Render(v, render.Options{
		Style:     render.NewStyle(getenv("NO_COLOR") == ""),
		WarnCents: render.ThresholdCents(getenv("STATUSLINE_COST_WARN"), 1000),
		CritCents: render.ThresholdCents(getenv("STATUSLINE_COST_CRIT"), 5000),
		Now:       float64(now.UnixNano()) / 1e9,
		Git:       git.Info,
	})
}

var digits = regexp.MustCompile(`^[0-9]+$`)

// gitTTL reads STATUSLINE_GIT_TTL: whole seconds, 5 when unset or invalid.
func gitTTL(s string) int64 {
	if !digits.MatchString(s) {
		return 5
	}
	n, err := strconv.ParseInt(s, 10, 64)
	if err != nil {
		return 5
	}
	return n
}
