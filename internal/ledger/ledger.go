// Package ledger keeps a running total of what every session cost this
// month, on this machine, so the statusline can show more than the current
// session. statusline.sh reads and writes the same files.
//
// Each session has its own file, <Dir>/<YYYY-MM>/<session id>, holding one
// line of three whole-cent amounts separated by tabs:
//
//	<spent this month> <session cost when last seen> <extra this month>
//
// Only the session itself writes its file, so sessions never contend. A
// render adds the rise in the session's cost since it was last seen. While a
// plan limit is used up, that rise also counts as extra: on a Team or
// Enterprise seat, that is when usage credits are spent. Months are UTC
// calendar months. Amounts are Claude Code's list-price estimates, not a bill.
package ledger

import (
	"io"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"time"
)

// MaxCents caps every amount at 15 digits, so sums never overflow and both
// versions read the files alike.
const MaxCents = 999999999999999

// Ledger is the folder that holds the monthly folders.
type Ledger struct{ Dir string }

// Totals are this month's amounts across every session, in cents.
type Totals struct{ Month, Extra int64 }

// entry is a session's line: spent this month, last cost seen, extra.
type entry struct{ month, last, extra int64 }

var line = regexp.MustCompile(`^([0-9]{1,15})\t([0-9]{1,15})\t([0-9]{1,15})$`)

// Months returns the current and previous months, in UTC, as YYYY-MM.
func Months(now time.Time) (cur, prev string) {
	now = now.UTC()
	first := time.Date(now.Year(), now.Month(), 1, 0, 0, 0, 0, time.UTC)
	return first.Format("2006-01"), first.AddDate(0, -1, 0).Format("2006-01")
}

// SessionName keeps the letters, digits, dashes and underscores of a
// session id, at most 64 of them, so it is always a plain file name.
func SessionName(id string) string {
	var b strings.Builder
	for _, r := range id {
		if b.Len() == 64 {
			break
		}
		if r == '-' || r == '_' || ('0' <= r && r <= '9') || ('a' <= r && r <= 'z') || ('A' <= r && r <= 'Z') {
			b.WriteRune(r)
		}
	}
	return b.String()
}

// Record notes the session's cost so far and returns this month's totals.
// It is not ok when there is no folder, no usable session id, or the
// month's folder cannot be made.
func (l Ledger) Record(now time.Time, session string, cents int64, exhausted bool) (Totals, bool) {
	session = SessionName(session)
	if l.Dir == "" || session == "" {
		return Totals{}, false
	}
	cents = capped(cents)
	cur, prev := Months(now)
	dir := filepath.Join(l.Dir, cur)
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return Totals{}, false
	}
	entries, err := os.ReadDir(dir)
	if err != nil {
		return Totals{}, false
	}

	var total Totals
	var own entry
	found := false
	for _, e := range entries {
		name := e.Name()
		if strings.HasPrefix(name, ".") {
			continue
		}
		got, ok := readEntry(filepath.Join(dir, name))
		if !ok {
			continue
		}
		if name == session {
			own, found = got, true
			continue
		}
		total = add(total, got)
	}
	if !found {
		// A session that began last month counts only what it spends now.
		if before, ok := readEntry(filepath.Join(l.Dir, prev, session)); ok {
			own.last = before.last
		}
	}

	next := own
	delta := cents - own.last
	if cents < own.last {
		delta = cents // the cost started again from zero
	}
	next.month = capped(own.month + delta)
	if exhausted {
		next.extra = capped(own.extra + delta)
	}
	next.last = cents
	if !found || next != own {
		writeEntry(dir, session, next)
	}
	return add(total, next), true
}

func add(t Totals, e entry) Totals {
	return Totals{Month: capped(t.Month + e.month), Extra: capped(t.Extra + e.extra)}
}

func capped(n int64) int64 {
	switch {
	case n > MaxCents:
		return MaxCents
	case n < 0:
		return 0
	}
	return n
}

// readEntry reads a file's first line, which must be exactly three amounts.
func readEntry(path string) (entry, bool) {
	f, err := os.Open(path)
	if err != nil {
		return entry{}, false
	}
	defer f.Close()
	buf := make([]byte, 128)
	n, _ := io.ReadFull(f, buf)
	text, _, _ := strings.Cut(string(buf[:n]), "\n")
	m := line.FindStringSubmatch(text)
	if m == nil {
		return entry{}, false
	}
	var e entry
	e.month, _ = strconv.ParseInt(m[1], 10, 64)
	e.last, _ = strconv.ParseInt(m[2], 10, 64)
	e.extra, _ = strconv.ParseInt(m[3], 10, 64)
	return e, true
}

// writeEntry writes then renames, so a reader never sees half a file. A
// failure is ignored: the next render tries again.
func writeEntry(dir, session string, e entry) {
	tmp, err := os.CreateTemp(dir, "."+session+".*")
	if err != nil {
		return
	}
	_, err = tmp.WriteString(strconv.FormatInt(e.month, 10) + "\t" + strconv.FormatInt(e.last, 10) + "\t" + strconv.FormatInt(e.extra, 10) + "\n")
	if cerr := tmp.Close(); err == nil {
		err = cerr
	}
	if err == nil {
		err = os.Rename(tmp.Name(), filepath.Join(dir, session))
	}
	if err != nil {
		os.Remove(tmp.Name())
	}
}
