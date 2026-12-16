//go:build windows

package gitinfo

import "os"

// Windows has no shared /tmp: the temp folder is already per user.
func ownedByMe(os.FileInfo) bool { return true }
