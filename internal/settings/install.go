package settings

import (
	"bytes"
	"errors"
	"fmt"
	"io"
	"os"
	"path"
	"path/filepath"
	"regexp"
	"strings"
	"time"
)

// Installer sets or removes the statusline in <ConfigDir>/settings.json.
type Installer struct {
	ConfigDir string // CLAUDE_CONFIG_DIR, or ~/.claude
	Command   string // what settings.json runs, from CommandFor
	Out       io.Writer
	Now       func() time.Time // stamps backups
}

func (in Installer) settingsPath() string { return filepath.Join(in.ConfigDir, "settings.json") }

// bashLink is where install.sh links the script in link mode.
func (in Installer) bashLink() string { return filepath.Join(in.ConfigDir, "statusline.sh") }

// Install points statusLine at the program. A missing or empty
// settings.json starts as {}; the file is backed up only when it changes.
func (in Installer) Install() error {
	if err := os.MkdirAll(in.ConfigDir, 0o755); err != nil {
		return err
	}
	doc, original, err := in.load()
	if err != nil {
		return err
	}
	if doc == nil {
		doc = &Document{root: &object{vals: map[string]any{}}}
	}
	if current := doc.StatusLineCommand(); current != "" && !in.ours(current) {
		fmt.Fprintf(in.Out, "Replacing statusLine command '%s' (kept in the settings backup)\n", current)
	}
	doc.SetStatusLine(in.Command)
	if err := in.save(doc, original); err != nil {
		return err
	}
	in.removeBashLink()
	fmt.Fprintf(in.Out, "Installed: settings.json runs %s\n", in.Command)
	fmt.Fprintln(in.Out, "Active in all sessions on their next render; no restart needed.")
	return nil
}

// Uninstall removes statusLine when it runs this statusline, either
// version; anything else is left alone. It never creates a file.
func (in Installer) Uninstall() error {
	doc, original, err := in.load()
	if err != nil || doc == nil {
		return err
	}
	switch current := doc.StatusLineCommand(); {
	case current != "" && in.ours(current):
		doc.DeleteStatusLine()
		if err := in.save(doc, original); err != nil {
			return err
		}
	case current != "":
		fmt.Fprintf(in.Out, "Kept statusLine: it runs '%s', not this statusline\n", current)
	}
	in.removeBashLink()
	return nil
}

// load reads settings.json: a nil document when it is missing or empty,
// an error when it is not exactly one JSON object.
func (in Installer) load() (*Document, []byte, error) {
	b, err := os.ReadFile(in.settingsPath())
	if errors.Is(err, os.ErrNotExist) || err == nil && len(b) == 0 {
		return nil, b, nil
	}
	if err != nil {
		return nil, nil, err
	}
	doc, err := ParseDocument(b)
	if err != nil {
		return nil, nil, fmt.Errorf("%s: %w, aborting", in.settingsPath(), ErrNotAnObject)
	}
	return doc, b, nil
}

// save writes the document when it differs from the original, after a
// backup of a non-empty original. It writes through the file rather than
// replacing it, so a symlinked settings.json (dotfiles) stays a link and
// keeps its permissions.
func (in Installer) save(doc *Document, original []byte) error {
	updated := doc.Marshal()
	if bytes.Equal(updated, original) {
		return nil
	}
	p := in.settingsPath()
	note := ""
	if len(original) > 0 {
		backup, err := writeBackup(p+".bak-"+in.Now().Format("20060102150405"), original)
		if err != nil {
			return err
		}
		note = " (backup: " + backup + ")"
	}
	f, err := os.OpenFile(p, os.O_WRONLY|os.O_CREATE|os.O_TRUNC, 0o644)
	if err != nil {
		return err
	}
	if _, err := f.Write(updated); err != nil {
		f.Close()
		return err
	}
	if err := f.Close(); err != nil {
		return err
	}
	fmt.Fprintf(in.Out, "Settings:  %s%s\n", p, note)
	return nil
}

// writeBackup writes a new backup file, never over an existing one: a
// second change in the same second gets name-2, then name-3, and so on.
func writeBackup(name string, content []byte) (string, error) {
	for n := 1; n <= 100; n++ {
		backup := name
		if n > 1 {
			backup = fmt.Sprintf("%s-%d", name, n)
		}
		f, err := os.OpenFile(backup, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0o600)
		if errors.Is(err, os.ErrExist) {
			continue
		}
		if err != nil {
			return "", err
		}
		_, err = f.Write(content)
		if cerr := f.Close(); err == nil {
			err = cerr
		}
		return backup, err
	}
	return "", fmt.Errorf("too many backups named %s-*", name)
}

// bashDirect is install.sh's direct-mode command: bash '<path>/statusline.sh'.
var bashDirect = regexp.MustCompile(`^bash '.*statusline\.sh'$`)

// ours tells whether a statusLine command runs this statusline: the
// program at any path, or the bash version as install.sh wires it.
func (in Installer) ours(cmd string) bool {
	switch {
	case cmd == in.Command, bashDirect.MatchString(cmd):
		return true
	case filepath.ToSlash(cmd) == filepath.ToSlash(in.bashLink()):
		return true
	}
	name := path.Base(filepath.ToSlash(strings.Trim(cmd, "'")))
	return name == "cc-statusline" || name == "cc-statusline.exe"
}

// removeBashLink removes install.sh's link to the script, never a real
// file the user keeps there.
func (in Installer) removeBashLink() {
	link := in.bashLink()
	target, err := os.Readlink(link)
	if err != nil || filepath.Base(target) != "statusline.sh" {
		return
	}
	if os.Remove(link) == nil {
		fmt.Fprintf(in.Out, "Removed:   %s (the bash version's link)\n", link)
	}
}

// safeInPath are the characters a command path can hold unquoted.
var safeInPath = regexp.MustCompile(`^[A-Za-z0-9_./:@+-]+$`)

// CommandFor turns the program's path into a statusLine command: forward
// slashes, as Claude Code wants on Windows, single-quoted when a shell
// would otherwise split or expand it.
func CommandFor(program string) string {
	p := strings.ReplaceAll(program, `\`, "/")
	if safeInPath.MatchString(p) {
		return p
	}
	return "'" + strings.ReplaceAll(p, "'", `'\''`) + "'"
}
