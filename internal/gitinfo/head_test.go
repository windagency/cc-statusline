package gitinfo

import (
	"os"
	"path/filepath"
	"testing"
)

func write(t *testing.T, path, content string) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte(content), 0o644); err != nil {
		t.Fatal(err)
	}
}

func TestHeadFromFiles(t *testing.T) {
	root := t.TempDir()
	write(t, filepath.Join(root, ".git", "HEAD"), "ref: refs/heads/feat/go-port\n")
	if err := os.MkdirAll(filepath.Join(root, "a", "b"), 0o755); err != nil {
		t.Fatal(err)
	}
	if got := headFromFiles(root); got != "feat/go-port" {
		t.Errorf("at the root: got %q", got)
	}
	if got := headFromFiles(filepath.Join(root, "a", "b")); got != "feat/go-port" {
		t.Errorf("in a subfolder: got %q", got)
	}
}

func TestHeadFromFilesDetached(t *testing.T) {
	root := t.TempDir()
	write(t, filepath.Join(root, ".git", "HEAD"), "0123456789abcdef0123456789abcdef01234567\r\n")
	if got := headFromFiles(root); got != "@0123456" {
		t.Errorf("got %q", got)
	}
}

func TestHeadFromFilesWorktree(t *testing.T) {
	// A worktree's .git is a file pointing at its own git folder, which
	// may be relative.
	base := t.TempDir()
	write(t, filepath.Join(base, "main", ".git", "worktrees", "wt", "HEAD"), "ref: refs/heads/topic\n")
	write(t, filepath.Join(base, "wt", ".git"), "gitdir: ../main/.git/worktrees/wt\n")
	if got := headFromFiles(filepath.Join(base, "wt")); got != "topic" {
		t.Errorf("relative gitdir: got %q", got)
	}
	write(t, filepath.Join(base, "wt", ".git"), "gitdir: "+filepath.Join(base, "main", ".git", "worktrees", "wt")+"\n")
	if got := headFromFiles(filepath.Join(base, "wt")); got != "topic" {
		t.Errorf("absolute gitdir: got %q", got)
	}
}

func TestHeadFromFilesOutsideARepository(t *testing.T) {
	if got := headFromFiles(t.TempDir()); got != "" {
		t.Errorf("got %q", got)
	}
	root := t.TempDir()
	write(t, filepath.Join(root, ".git", "HEAD"), "garbage\n")
	if got := headFromFiles(root); got != "" {
		t.Errorf("unreadable HEAD: got %q", got)
	}
}

func TestInfoWithoutGitReadsHead(t *testing.T) {
	root := t.TempDir()
	write(t, filepath.Join(root, ".git", "HEAD"), "ref: refs/heads/main\n")
	t.Setenv("PATH", t.TempDir()) // no git on PATH
	if got := lookup(t, 0).Info(root); got != "main" {
		t.Errorf("got %q, want main", got)
	}
}
