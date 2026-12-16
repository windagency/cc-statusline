// Package gitinfo reports a folder's branch and whether it has uncommitted
// changes, cached for a few seconds so large repositories stay fast. The
// cache files are the ones statusline.sh writes, so both versions share it.
package gitinfo

import (
	"bufio"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
)

// Lookup finds git information, caching it under CacheDir for TTL seconds.
type Lookup struct {
	CacheDir string // "" disables the cache
	TTL      int64  // seconds
	Now      int64  // epoch seconds
}

// DefaultCacheDir is where statusline.sh caches too:
// ${XDG_RUNTIME_DIR:-${TMPDIR:-/tmp}}/claude-statusline-<uid>.
func DefaultCacheDir(getenv func(string) string, uid string) string {
	root := getenv("XDG_RUNTIME_DIR")
	if root == "" {
		root = getenv("TMPDIR")
	}
	if root == "" {
		root = "/tmp"
	}
	return filepath.Join(root, "claude-statusline-"+uid)
}

// Info returns "branch[*]", or "@sha7[*]" when detached; "" when dir is
// not a folder in a repository. A trailing * marks uncommitted changes.
func (l Lookup) Info(dir string) string {
	if fi, err := os.Stat(dir); dir == "" || err != nil || !fi.IsDir() {
		return ""
	}
	file := ""
	if l.usableCacheDir() {
		file = l.cacheFile(dir)
		if info, ok := l.readCache(file, dir); ok {
			return info
		}
	}
	info := status(dir)
	if file != "" {
		writeCache(file, fmt.Sprintf("%d\t%s\t%s\n", l.Now, dir, info))
	}
	return info
}

// usableCacheDir creates the cache folder if needed and reports whether
// it is a real folder owned by this user: in a shared /tmp someone else
// could have created it, or a link in its place.
func (l Lookup) usableCacheDir() bool {
	if l.CacheDir == "" {
		return false
	}
	_ = os.Mkdir(l.CacheDir, 0o700)
	fi, err := os.Lstat(l.CacheDir)
	return err == nil && fi.IsDir() && ownedByMe(fi)
}

// cacheFile flattens the folder's punctuation into the file name, as the
// bash script does, keeping its last 180 characters.
func (l Lookup) cacheFile(dir string) string {
	name := strings.Map(func(r rune) rune {
		if r >= 'a' && r <= 'z' || r >= 'A' && r <= 'Z' || r >= '0' && r <= '9' {
			return r
		}
		return '_'
	}, dir)
	if len(name) > 180 {
		name = name[len(name)-180:]
	}
	return filepath.Join(l.CacheDir, "git2-"+name)
}

// readCache returns the cached info when the entry is this folder's and
// younger than the TTL. Different folders can share a file name.
func (l Lookup) readCache(file, dir string) (string, bool) {
	f, err := os.Open(file)
	if err != nil {
		return "", false
	}
	defer f.Close()
	line, err := bufio.NewReader(f).ReadString('\n')
	if err != nil {
		return "", false
	}
	parts := strings.SplitN(strings.TrimSuffix(line, "\n"), "\t", 3)
	if len(parts) != 3 || parts[1] != dir {
		return "", false
	}
	ts, err := strconv.ParseInt(parts[0], 10, 64)
	if err != nil || ts < 0 || l.Now-ts >= l.TTL {
		return "", false
	}
	return parts[2], true
}

// writeCache writes then renames, so a parallel session never reads a
// half-written file. Failures only cost the cache.
func writeCache(file, content string) {
	tmp := fmt.Sprintf("%s.%d", file, os.Getpid())
	if os.WriteFile(tmp, []byte(content), 0o600) != nil {
		return
	}
	if os.Rename(tmp, file) != nil {
		_ = os.Remove(tmp)
	}
}

// status runs one git command: porcelain v2 status has branch, commit and
// changes. "" when git fails; the HEAD file when git is not installed.
func status(dir string) string {
	if _, err := exec.LookPath("git"); err != nil {
		return headFromFiles(dir)
	}
	out, err := exec.Command("git", "-C", dir, "--no-optional-locks", "status", "--porcelain=v2", "--branch").Output()
	if err != nil {
		return ""
	}
	var head, oid, dirty string
	for _, line := range strings.Split(string(out), "\n") {
		line = strings.TrimSuffix(line, "\r")
		switch {
		case strings.HasPrefix(line, "# branch.oid "):
			oid = strings.TrimPrefix(line, "# branch.oid ")
		case strings.HasPrefix(line, "# branch.head "):
			head = strings.TrimPrefix(line, "# branch.head ")
		case strings.HasPrefix(line, "#"), line == "":
		default:
			dirty = "*"
		}
		if dirty != "" {
			break
		}
	}
	if head == "(detached)" {
		return "@" + oid[:min(7, len(oid))] + dirty
	}
	return head + dirty
}
