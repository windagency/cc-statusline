package gitinfo

import (
	"os"
	"path/filepath"
	"regexp"
	"strings"
)

// objectID is a commit id: SHA-1 (40 hex) or SHA-256 (64 hex).
var objectID = regexp.MustCompile(`^([0-9a-f]{40}|[0-9a-f]{64})$`)

// headFromFiles reads the branch from the repository's HEAD file, for when
// git is not installed: "branch", "@sha7" when detached, "" outside a
// repository. Without git there is no telling whether anything changed,
// so there is never a trailing *.
func headFromFiles(dir string) string {
	gitDir := findGitDir(dir)
	if gitDir == "" {
		return ""
	}
	b, err := os.ReadFile(filepath.Join(gitDir, "HEAD"))
	if err != nil {
		return ""
	}
	head := strings.TrimSpace(string(b))
	if ref, ok := strings.CutPrefix(head, "ref: refs/heads/"); ok {
		return ref
	}
	if objectID.MatchString(head) {
		return "@" + head[:7]
	}
	return ""
}

// findGitDir walks up from dir to the nearest .git: a folder, or a file
// holding "gitdir: <path>" as in a worktree.
func findGitDir(dir string) string {
	dir, err := filepath.Abs(dir)
	if err != nil {
		return ""
	}
	for {
		dotGit := filepath.Join(dir, ".git")
		if fi, err := os.Stat(dotGit); err == nil {
			if fi.IsDir() {
				return dotGit
			}
			b, err := os.ReadFile(dotGit)
			if err != nil {
				return ""
			}
			target, ok := strings.CutPrefix(strings.TrimSpace(string(b)), "gitdir: ")
			if !ok {
				return ""
			}
			if !filepath.IsAbs(target) {
				target = filepath.Join(dir, target)
			}
			return target
		}
		parent := filepath.Dir(dir)
		if parent == dir {
			return ""
		}
		dir = parent
	}
}
