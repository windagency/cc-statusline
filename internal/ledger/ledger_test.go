package ledger

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

var december = time.Date(2026, 12, 18, 10, 0, 0, 0, time.UTC)

func write(t *testing.T, path, content string) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte(content), 0o600); err != nil {
		t.Fatal(err)
	}
}

func read(t *testing.T, path string) string {
	t.Helper()
	b, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	return string(b)
}

func record(t *testing.T, l Ledger, session string, cents int64, exhausted bool) Totals {
	t.Helper()
	got, ok := l.Record(december, session, cents, exhausted)
	if !ok {
		t.Fatalf("Record(%q, %d) not ok", session, cents)
	}
	return got
}

func TestFirstRenderCountsTheWholeSession(t *testing.T) {
	l := Ledger{Dir: t.TempDir()}
	if got := record(t, l, "s1", 250, false); got != (Totals{Month: 250}) {
		t.Errorf("got %+v", got)
	}
	if got := read(t, filepath.Join(l.Dir, "2026-12", "s1")); got != "250\t250\t0\n" {
		t.Errorf("file holds %q", got)
	}
}

func TestLaterRendersAddTheDifference(t *testing.T) {
	l := Ledger{Dir: t.TempDir()}
	record(t, l, "s1", 250, false)
	if got := record(t, l, "s1", 400, false); got != (Totals{Month: 400}) {
		t.Errorf("got %+v", got)
	}
}

func TestSpendWhileALimitIsUsedUpIsExtra(t *testing.T) {
	l := Ledger{Dir: t.TempDir()}
	record(t, l, "s1", 250, false)
	if got := record(t, l, "s1", 400, true); got != (Totals{Month: 400, Extra: 150}) {
		t.Errorf("got %+v", got)
	}
	if got := record(t, l, "s1", 400, true); got != (Totals{Month: 400, Extra: 150}) {
		t.Errorf("no new spend, got %+v", got)
	}
}

func TestACostThatGoesDownStartsAgain(t *testing.T) {
	l := Ledger{Dir: t.TempDir()}
	record(t, l, "s1", 500, false)
	if got := record(t, l, "s1", 100, false); got != (Totals{Month: 600}) {
		t.Errorf("got %+v", got)
	}
}

func TestAddsUpEverySession(t *testing.T) {
	l := Ledger{Dir: t.TempDir()}
	month := filepath.Join(l.Dir, "2026-12")
	write(t, filepath.Join(month, "other"), "1000\t1200\t300\n")
	write(t, filepath.Join(month, "old"), "007\t7\t0")              // no newline, leading zeros
	write(t, filepath.Join(month, ".s1.123"), "9999\t9999\t9999\n") // a write in progress
	write(t, filepath.Join(month, "bad1"), "1\t2\n")
	write(t, filepath.Join(month, "bad2"), "1\t\t2\t3\n")
	write(t, filepath.Join(month, "bad3"), "-1\t2\t3\n")
	write(t, filepath.Join(month, "bad4"), "1\t2\t3\t4\n")
	write(t, filepath.Join(month, "bad5"), "1234567890123456\t2\t3\n")
	write(t, filepath.Join(month, "bad6"), "1\t2\t3\r\n")
	if err := os.Mkdir(filepath.Join(month, "dir"), 0o700); err != nil {
		t.Fatal(err)
	}
	if got := record(t, l, "s1", 50, true); got != (Totals{Month: 1057, Extra: 350}) {
		t.Errorf("got %+v", got)
	}
}

func TestASessionCarriedIntoANewMonthCountsOnlyNewSpend(t *testing.T) {
	l := Ledger{Dir: t.TempDir()}
	write(t, filepath.Join(l.Dir, "2026-11", "s1"), "900\t900\t0\n")
	if got := record(t, l, "s1", 1000, false); got != (Totals{Month: 100}) {
		t.Errorf("got %+v", got)
	}
}

func TestJanuaryLooksBackToDecember(t *testing.T) {
	l := Ledger{Dir: t.TempDir()}
	write(t, filepath.Join(l.Dir, "2026-12", "s1"), "900\t900\t0\n")
	got, ok := l.Record(time.Date(2027, 1, 1, 0, 0, 1, 0, time.UTC), "s1", 1000, false)
	if !ok || got != (Totals{Month: 100}) {
		t.Errorf("got %+v, %v", got, ok)
	}
	if _, err := os.Stat(filepath.Join(l.Dir, "2027-01", "s1")); err != nil {
		t.Error(err)
	}
}

func TestMonthsAreUTC(t *testing.T) {
	tokyo := time.FixedZone("JST", 9*3600)
	cur, prev := Months(time.Date(2027, 1, 1, 8, 0, 0, 0, tokyo)) // still 2026-12 in UTC
	if cur != "2026-12" || prev != "2026-11" {
		t.Errorf("got %s, %s", cur, prev)
	}
}

func TestACorruptOwnFileStartsAfresh(t *testing.T) {
	l := Ledger{Dir: t.TempDir()}
	write(t, filepath.Join(l.Dir, "2026-12", "s1"), "garbage\n")
	if got := record(t, l, "s1", 70, false); got != (Totals{Month: 70}) {
		t.Errorf("got %+v", got)
	}
}

func TestSessionNamesAreSanitised(t *testing.T) {
	for in, want := range map[string]string{
		"00000000-0000-0000-0000-000000000000": "00000000-0000-0000-0000-000000000000",
		"../../etc/passwd":                     "etcpasswd",
		"a b\x1bc_d":                           "abc_d",
		strings.Repeat("x", 80):                strings.Repeat("x", 64),
		"…":                                    "",
	} {
		if got := SessionName(in); got != want {
			t.Errorf("SessionName(%q) = %q, want %q", in, got, want)
		}
	}
}

func TestNoSessionNoTotals(t *testing.T) {
	l := Ledger{Dir: t.TempDir()}
	if _, ok := l.Record(december, "../", 100, false); ok {
		t.Error("ok without a usable session id")
	}
	if _, ok := (Ledger{}).Record(december, "s1", 100, false); ok {
		t.Error("ok without a folder")
	}
}

func TestAFolderThatCannotBeMadeGivesNoTotals(t *testing.T) {
	file := filepath.Join(t.TempDir(), "file")
	write(t, file, "x")
	if _, ok := (Ledger{Dir: file}).Record(december, "s1", 100, false); ok {
		t.Error("ok with a file in place of the folder")
	}
}

func TestLeavesNoTemporaryFiles(t *testing.T) {
	l := Ledger{Dir: t.TempDir()}
	record(t, l, "s1", 1, false)
	record(t, l, "s1", 2, true)
	entries, err := os.ReadDir(filepath.Join(l.Dir, "2026-12"))
	if err != nil {
		t.Fatal(err)
	}
	if len(entries) != 1 || entries[0].Name() != "s1" {
		t.Errorf("entries: %v", entries)
	}
}

func TestHugeAmountsAreCapped(t *testing.T) {
	l := Ledger{Dir: t.TempDir()}
	got := record(t, l, "s1", 5e15, false)
	if got.Month != MaxCents {
		t.Errorf("got %+v", got)
	}
	if got := read(t, filepath.Join(l.Dir, "2026-12", "s1")); got != "999999999999999\t999999999999999\t0\n" {
		t.Errorf("file holds %q", got)
	}
}
