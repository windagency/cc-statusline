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
//	STATUSLINE_EXTRA_LIMIT your spend limit for usage credits, USD (unset)
//	NO_COLOR               disable ANSI colours when set
//	CLAUDE_CONFIG_DIR      Claude Code's settings folder (default ~/.claude)
//
// The month's spend across sessions is kept in
// $CLAUDE_CONFIG_DIR/cc-statusline/spend (see internal/ledger).
package main

import (
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"runtime"
	"strconv"
	"time"

	"github.com/windagency/cc-statusline/internal/gitinfo"
	"github.com/windagency/cc-statusline/internal/ledger"
	"github.com/windagency/cc-statusline/internal/payload"
	"github.com/windagency/cc-statusline/internal/render"
	"github.com/windagency/cc-statusline/internal/settings"
)

// version is set at build time with -ldflags "-X main.version=...".
var version = "dev"

const usage = `usage: cc-statusline [command]

  (none)      read Claude Code's session JSON on stdin and print the statusline
  install     set this program as the statusline for every Claude Code session
  uninstall   remove it, leaving any other statusline alone
  version     print the version
  help        print this list (also -h, --help)
`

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
	case len(args) > 1:
		fmt.Fprint(stderr, usage)
		return 2
	}
	switch args[0] {
	case "version":
		fmt.Fprintf(stdout, "cc-statusline %s\n", version)
		return 0
	case "help", "-h", "--help":
		fmt.Fprint(stdout, usage)
		return 0
	case "install", "uninstall":
		if err := setup(args[0], stdout, getenv); err != nil {
			fmt.Fprintf(stderr, "cc-statusline: %v\n", err)
			return 1
		}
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
	spend := ledger.Ledger{}
	if dir, err := configDir(getenv); err == nil {
		spend.Dir = filepath.Join(dir, "cc-statusline", "spend")
	}
	return render.Render(v, render.Options{
		Style:           render.NewStyle(getenv("NO_COLOR") == ""),
		WarnCents:       render.ThresholdCents(getenv("STATUSLINE_COST_WARN"), 1000),
		CritCents:       render.ThresholdCents(getenv("STATUSLINE_COST_CRIT"), 5000),
		Now:             float64(now.UnixNano()) / 1e9,
		Git:             git.Info,
		ExtraLimitCents: extraLimit(getenv("STATUSLINE_EXTRA_LIMIT")),
		Spend: func(session string, cents int64, exhausted bool) (int64, int64, bool) {
			t, ok := spend.Record(now, session, cents, exhausted)
			return t.Month, t.Extra, ok
		},
	})
}

// extraLimit reads STATUSLINE_EXTRA_LIMIT, in dollars, as cents: 0, for
// no limit, unless it is a plain decimal from one cent to the ledger's cap.
func extraLimit(s string) int64 {
	if c := render.ThresholdCents(s, 0); c <= ledger.MaxCents {
		return c
	}
	return 0
}

// configDir is Claude Code's settings folder: CLAUDE_CONFIG_DIR, or
// .claude in the home folder.
func configDir(getenv func(string) string) (string, error) {
	if dir := getenv("CLAUDE_CONFIG_DIR"); dir != "" {
		return dir, nil
	}
	home := getenv("HOME")
	if home == "" {
		home = getenv("USERPROFILE") // Windows
	}
	if home == "" {
		return "", fmt.Errorf("no home folder: set CLAUDE_CONFIG_DIR")
	}
	return filepath.Join(home, ".claude"), nil
}

// setup installs or uninstalls the statusline in Claude Code's settings.
func setup(action string, stdout io.Writer, getenv func(string) string) error {
	dir, err := configDir(getenv)
	if err != nil {
		return err
	}
	exe, err := os.Executable()
	if err != nil {
		return err
	}
	in := settings.Installer{
		ConfigDir: dir,
		Command:   settings.CommandFor(stablePath(exe, exec.LookPath)),
		Out:       stdout,
		Now:       time.Now,
	}
	if action == "uninstall" {
		return in.Uninstall()
	}
	return in.Install()
}

// stablePath is the program's path as found on PATH, when that is this
// program: Homebrew's bin/cc-statusline rather than the versioned folder
// it links to, so an upgrade doesn't break the setting.
func stablePath(exe string, lookPath func(string) (string, error)) string {
	found, err := lookPath("cc-statusline")
	if err != nil {
		return exe
	}
	a, errA := os.Stat(found)
	b, errB := os.Stat(exe)
	if errA != nil || errB != nil || !os.SameFile(a, b) {
		return exe
	}
	if abs, err := filepath.Abs(found); err == nil {
		return abs
	}
	return found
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
