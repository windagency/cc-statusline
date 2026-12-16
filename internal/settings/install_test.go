package settings

import (
	"bytes"
	"errors"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
	"time"
)

const program = "/opt/homebrew/bin/cc-statusline"

type fixture struct {
	t   *testing.T
	dir string
	out *bytes.Buffer
	at  time.Time
}

func newFixture(t *testing.T) *fixture {
	return &fixture{t: t, dir: filepath.Join(t.TempDir(), ".claude"), out: &bytes.Buffer{},
		at: time.Date(2026, 12, 16, 9, 30, 0, 0, time.UTC)}
}

func (f *fixture) installer() Installer {
	return Installer{ConfigDir: f.dir, Command: program, Out: f.out, Now: func() time.Time { return f.at }}
}

func (f *fixture) settings() string { return filepath.Join(f.dir, "settings.json") }

func (f *fixture) write(name, content string) {
	f.t.Helper()
	if err := os.MkdirAll(f.dir, 0o755); err != nil {
		f.t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(f.dir, name), []byte(content), 0o644); err != nil {
		f.t.Fatal(err)
	}
}

func (f *fixture) read(name string) string {
	f.t.Helper()
	b, err := os.ReadFile(filepath.Join(f.dir, name))
	if err != nil {
		f.t.Fatal(err)
	}
	return string(b)
}

func (f *fixture) command() string {
	f.t.Helper()
	d, err := ParseDocument([]byte(f.read("settings.json")))
	if err != nil {
		f.t.Fatal(err)
	}
	return d.StatusLineCommand()
}

func (f *fixture) backups() []string {
	m, _ := filepath.Glob(filepath.Join(f.dir, "*.bak-*"))
	return m
}

func TestInstallIntoAMissingFolder(t *testing.T) {
	f := newFixture(t)
	if err := f.installer().Install(); err != nil {
		t.Fatal(err)
	}
	if got := f.command(); got != program {
		t.Errorf("command = %q", got)
	}
	if b := f.backups(); len(b) != 0 {
		t.Errorf("backups of nothing: %v", b)
	}
	if !strings.Contains(f.out.String(), "Installed") {
		t.Errorf("output: %q", f.out)
	}
}

func TestInstallIntoAnEmptyFile(t *testing.T) {
	f := newFixture(t)
	f.write("settings.json", "")
	if err := f.installer().Install(); err != nil {
		t.Fatal(err)
	}
	if got := f.command(); got != program {
		t.Errorf("command = %q", got)
	}
}

func TestInstallKeepsOtherSettingsAndBacksUpOnce(t *testing.T) {
	f := newFixture(t)
	f.write("settings.json", `{"theme":"dark","model":"opus"}`)
	if err := f.installer().Install(); err != nil {
		t.Fatal(err)
	}
	want := "{\n  \"theme\": \"dark\",\n  \"model\": \"opus\",\n  \"statusLine\": {\n    \"type\": \"command\",\n" +
		"    \"command\": \"" + program + "\",\n    \"padding\": 0\n  }\n}\n"
	if got := f.read("settings.json"); got != want {
		t.Errorf("settings:\n%s", got)
	}
	backups := f.backups()
	if len(backups) != 1 || filepath.Base(backups[0]) != "settings.json.bak-20261216093000" {
		t.Fatalf("backups: %v", backups)
	}
	if got := f.read(filepath.Base(backups[0])); got != `{"theme":"dark","model":"opus"}` {
		t.Errorf("backup holds %q", got)
	}

	f.at = f.at.Add(time.Minute)
	f.out.Reset()
	if err := f.installer().Install(); err != nil {
		t.Fatal(err)
	}
	if b := f.backups(); len(b) != 1 {
		t.Errorf("a second install made another backup: %v", b)
	}
	if strings.Contains(f.out.String(), "Replacing") {
		t.Errorf("reinstall warned: %q", f.out)
	}
}

func TestInstallWarnsWhenReplacingAnotherStatusline(t *testing.T) {
	f := newFixture(t)
	f.write("settings.json", `{"statusLine":{"type":"command","command":"~/bin/my-line"}}`)
	if err := f.installer().Install(); err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(f.out.String(), "Replacing statusLine command '~/bin/my-line'") {
		t.Errorf("output: %q", f.out)
	}
}

func TestInstallTakesOverTheBashVersionQuietly(t *testing.T) {
	for _, old := range []string{
		"LINK", // filled in below: <config>/statusline.sh
		`bash 'C:/Users/me/cc-statusline/statusline.sh'`,
		`bash '/home/me/it'\''s/statusline.sh'`,
		"/usr/local/bin/cc-statusline",
		`'C:/Program Files/cc-statusline/cc-statusline.exe'`,
	} {
		f := newFixture(t)
		if old == "LINK" {
			old = filepath.Join(f.dir, "statusline.sh")
		}
		f.write("settings.json", `{"statusLine":{"type":"command","command":`+quoteJSON(old)+`}}`)
		if err := f.installer().Install(); err != nil {
			t.Fatal(err)
		}
		if strings.Contains(f.out.String(), "Replacing") {
			t.Errorf("%s: warned: %q", old, f.out)
		}
		if got := f.command(); got != program {
			t.Errorf("%s: command = %q", old, got)
		}
	}
}

func TestInstallRemovesTheBashLinkButNotARealScript(t *testing.T) {
	f := newFixture(t)
	f.write("settings.json", "{}")
	link := filepath.Join(f.dir, "statusline.sh")
	if err := os.Symlink("/home/me/repo/statusline.sh", link); err != nil {
		t.Skip("no symlinks:", err)
	}
	if err := f.installer().Install(); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Lstat(link); !os.IsNotExist(err) {
		t.Errorf("the old link is still there: %v", err)
	}

	g := newFixture(t)
	g.write("statusline.sh", "#!/bin/sh\necho mine\n")
	if err := g.installer().Install(); err != nil {
		t.Fatal(err)
	}
	if got := g.read("statusline.sh"); got != "#!/bin/sh\necho mine\n" {
		t.Errorf("a real script was touched: %q", got)
	}
}

func TestInstallRefusesAnythingButOneObject(t *testing.T) {
	for _, content := range []string{"[]", "{}{}", " \n", `{"a":`, "null"} {
		f := newFixture(t)
		f.write("settings.json", content)
		err := f.installer().Install()
		if !errors.Is(err, ErrNotAnObject) {
			t.Errorf("%q: err = %v", content, err)
		}
		if got := f.read("settings.json"); got != content {
			t.Errorf("%q: file changed to %q", content, got)
		}
		if b := f.backups(); len(b) != 0 {
			t.Errorf("%q: backups %v", content, b)
		}
	}
}

func TestInstallWritesThroughASymlinkAndKeepsPermissions(t *testing.T) {
	f := newFixture(t)
	dotfiles := filepath.Join(t.TempDir(), "settings.json")
	if err := os.WriteFile(dotfiles, []byte(`{"theme":"dark"}`), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.MkdirAll(f.dir, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(dotfiles, f.settings()); err != nil {
		t.Skip("no symlinks:", err)
	}
	if err := f.installer().Install(); err != nil {
		t.Fatal(err)
	}
	if fi, err := os.Lstat(f.settings()); err != nil || fi.Mode()&os.ModeSymlink == 0 {
		t.Errorf("settings.json is no longer a link: %v", err)
	}
	b, _ := os.ReadFile(dotfiles)
	if !strings.Contains(string(b), program) {
		t.Errorf("the link target was not updated: %s", b)
	}
	if fi, _ := os.Stat(dotfiles); runtime.GOOS != "windows" && fi.Mode().Perm() != 0o600 {
		t.Errorf("permissions changed to %o", fi.Mode().Perm())
	}
}

func TestUninstallRemovesOnlyOurs(t *testing.T) {
	f := newFixture(t)
	f.write("settings.json", `{"theme":"dark"}`)
	if err := f.installer().Install(); err != nil {
		t.Fatal(err)
	}
	if err := f.installer().Uninstall(); err != nil {
		t.Fatal(err)
	}
	if got := f.read("settings.json"); got != "{\n  \"theme\": \"dark\"\n}\n" {
		t.Errorf("settings: %q", got)
	}

	g := newFixture(t)
	g.write("settings.json", `{"statusLine":{"command":"~/bin/my-line"}}`)
	if err := g.installer().Uninstall(); err != nil {
		t.Fatal(err)
	}
	if got := g.command(); got != "~/bin/my-line" {
		t.Errorf("another statusline was removed: %q", got)
	}
	if !strings.Contains(g.out.String(), "Kept statusLine") {
		t.Errorf("output: %q", g.out)
	}
}

func TestUninstallRemovesTheBashVersionToo(t *testing.T) {
	f := newFixture(t)
	f.write("settings.json", `{"statusLine":{"command":"bash '/r/statusline.sh'"}}`)
	if err := f.installer().Uninstall(); err != nil {
		t.Fatal(err)
	}
	if got := f.command(); got != "" {
		t.Errorf("command = %q", got)
	}
}

func TestUninstallCreatesNothing(t *testing.T) {
	f := newFixture(t)
	if err := f.installer().Uninstall(); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(f.dir); !os.IsNotExist(err) {
		t.Errorf("uninstall created the config folder: %v", err)
	}
	g := newFixture(t)
	g.write("settings.json", "")
	if err := g.installer().Uninstall(); err != nil {
		t.Fatal(err)
	}
	if got := g.read("settings.json"); got != "" {
		t.Errorf("empty settings became %q", got)
	}
}

func TestCommandFor(t *testing.T) {
	cases := map[string]string{
		"/opt/homebrew/bin/cc-statusline":                  "/opt/homebrew/bin/cc-statusline",
		`C:\Users\me\AppData\Local\cc\cc-statusline.exe`:   "C:/Users/me/AppData/Local/cc/cc-statusline.exe",
		`C:\Program Files\cc-statusline\cc-statusline.exe`: "'C:/Program Files/cc-statusline/cc-statusline.exe'",
		"/home/o'neil/bin/cc-statusline":                   `'/home/o'\''neil/bin/cc-statusline'`,
	}
	for in, want := range cases {
		if got := CommandFor(in); got != want {
			t.Errorf("CommandFor(%q) = %q, want %q", in, got, want)
		}
	}
}

func quoteJSON(s string) string {
	var b strings.Builder
	writeString(&b, s)
	return b.String()
}

func TestBackupsInTheSameSecondDontOverwriteEachOther(t *testing.T) {
	f := newFixture(t)
	f.write("settings.json", `{"theme":"dark"}`)
	if err := f.installer().Install(); err != nil {
		t.Fatal(err)
	}
	if err := f.installer().Uninstall(); err != nil {
		t.Fatal(err)
	}
	backups := f.backups()
	if len(backups) != 2 {
		t.Fatalf("backups: %v", backups)
	}
	if got := f.read("settings.json.bak-20261216093000"); got != `{"theme":"dark"}` {
		t.Errorf("the first backup was overwritten: %q", got)
	}
}
