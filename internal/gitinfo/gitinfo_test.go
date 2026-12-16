package gitinfo

import (
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
)

func git(t *testing.T, dir string, args ...string) string {
	t.Helper()
	cmd := exec.Command("git", append([]string{"-C", dir, "-c", "user.name=t", "-c", "user.email=t@example.com"}, args...)...)
	out, err := cmd.CombinedOutput()
	if err != nil {
		t.Fatalf("git %v: %v\n%s", args, err, out)
	}
	return strings.TrimSpace(string(out))
}

// repo makes a repository on branch main with one commit.
func repo(t *testing.T) string {
	t.Helper()
	dir := t.TempDir()
	git(t, dir, "init", "-q", "-b", "main")
	git(t, dir, "commit", "-q", "--allow-empty", "-m", "first")
	return dir
}

func lookup(t *testing.T, ttl int64) Lookup {
	return Lookup{CacheDir: filepath.Join(t.TempDir(), "cache"), TTL: ttl, Now: 1000}
}

func TestInfoOutsideARepository(t *testing.T) {
	l := lookup(t, 0)
	if got := l.Info(t.TempDir()); got != "" {
		t.Errorf("plain folder: got %q", got)
	}
	if got := l.Info(filepath.Join(t.TempDir(), "missing")); got != "" {
		t.Errorf("missing folder: got %q", got)
	}
	if got := l.Info(""); got != "" {
		t.Errorf("no folder: got %q", got)
	}
}

func TestInfoBranchAndDirty(t *testing.T) {
	dir := repo(t)
	l := lookup(t, 0)
	if got := l.Info(dir); got != "main" {
		t.Errorf("clean: got %q, want main", got)
	}
	if err := os.WriteFile(filepath.Join(dir, "new.txt"), []byte("x"), 0o644); err != nil {
		t.Fatal(err)
	}
	if got := l.Info(dir); got != "main*" {
		t.Errorf("untracked file: got %q, want main*", got)
	}
}

func TestInfoDetached(t *testing.T) {
	dir := repo(t)
	sha := git(t, dir, "rev-parse", "HEAD")
	git(t, dir, "checkout", "-q", "--detach")
	if got, want := lookup(t, 0).Info(dir), "@"+sha[:7]; got != want {
		t.Errorf("got %q, want %q", got, want)
	}
}

func TestInfoIsCachedForTheTTL(t *testing.T) {
	dir := repo(t)
	l := lookup(t, 5)
	if got := l.Info(dir); got != "main" {
		t.Fatalf("got %q", got)
	}
	git(t, dir, "checkout", "-q", "-b", "feature")
	l.Now += 4
	if got := l.Info(dir); got != "main" {
		t.Errorf("within the TTL: got %q, want the cached main", got)
	}
	l.Now += 1
	if got := l.Info(dir); got != "feature" {
		t.Errorf("after the TTL: got %q, want feature", got)
	}
}

func TestCacheFileMatchesTheBashFormat(t *testing.T) {
	dir := repo(t)
	l := lookup(t, 5)
	l.Info(dir)
	name := "git2-" + strings.Map(func(r rune) rune {
		if r >= 'a' && r <= 'z' || r >= 'A' && r <= 'Z' || r >= '0' && r <= '9' {
			return r
		}
		return '_'
	}, dir)
	b, err := os.ReadFile(filepath.Join(l.CacheDir, name))
	if err != nil {
		t.Fatal(err)
	}
	if want := "1000\t" + dir + "\tmain\n"; string(b) != want {
		t.Errorf("cache file = %q, want %q", b, want)
	}
}

func TestCacheIgnoresAnotherFoldersEntry(t *testing.T) {
	// /a-b and /a_b flatten to the same file name: the stored folder decides.
	dir := repo(t)
	l := lookup(t, 5)
	l.Info(dir)
	other := dir + "-x"
	if err := os.Mkdir(other, 0o755); err != nil {
		t.Fatal(err)
	}
	same := filepath.Join(l.CacheDir, filepath.Base(l.cacheFile(other)))
	if err := os.WriteFile(same, []byte("1000\t/somewhere/else\tstale\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if got := l.Info(other); got != "" {
		t.Errorf("got %q from another folder's entry", got)
	}
}

func TestCacheDirIsPrivate(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("no POSIX permissions")
	}
	l := lookup(t, 5)
	l.Info(repo(t))
	fi, err := os.Stat(l.CacheDir)
	if err != nil {
		t.Fatal(err)
	}
	if perm := fi.Mode().Perm(); perm != 0o700 {
		t.Errorf("cache folder mode %o, want 700", perm)
	}
}

func TestCacheDirMustNotBeALink(t *testing.T) {
	target := t.TempDir()
	l := lookup(t, 5)
	if err := os.Symlink(target, l.CacheDir); err != nil {
		t.Skip("no symlinks:", err)
	}
	if got := l.Info(repo(t)); got != "main" {
		t.Errorf("got %q, want main without the cache", got)
	}
	if entries, _ := os.ReadDir(target); len(entries) != 0 {
		t.Errorf("wrote %d file(s) through the link", len(entries))
	}
}

func TestDefaultCacheDir(t *testing.T) {
	env := map[string]string{"XDG_RUNTIME_DIR": "/run/user/1000", "TMPDIR": "/var/tmp"}
	get := func(k string) string { return env[k] }
	uid := "42"
	if got := DefaultCacheDir(get, uid); got != filepath.Join("/run/user/1000", "claude-statusline-42") {
		t.Errorf("got %q", got)
	}
	delete(env, "XDG_RUNTIME_DIR")
	if got := DefaultCacheDir(get, uid); got != filepath.Join("/var/tmp", "claude-statusline-42") {
		t.Errorf("got %q", got)
	}
	delete(env, "TMPDIR")
	if got := DefaultCacheDir(get, uid); got != filepath.Join("/tmp", "claude-statusline-42") {
		t.Errorf("got %q", got)
	}
}
