"""Tests for dev/rebuild_ledger.py. Run: dev/run.sh python3 -m unittest discover -s dev -p '*_test.py'"""
import io
import json
import os
import stat
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import rebuild_ledger as rl  # noqa: E402

M = 1_000_000


def response(session, ts, mid, model="claude-opus-5-5", **usage):
    return {"type": "assistant", "sessionId": session, "timestamp": ts,
            "message": {"id": mid, "model": model, "usage": usage}}


class Config:
    """A temporary Claude config folder with transcripts and a ledger."""

    def __init__(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = self.tmp.name
        self.spend = os.path.join(self.dir, "cc-statusline", "spend")

    def transcript(self, name, *records, project="p"):
        path = os.path.join(self.dir, "projects", project, name + ".jsonl")
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "a") as f:
            for r in records:
                f.write((r if isinstance(r, str) else json.dumps(r)) + "\n")

    def entry(self, month, session, line):
        folder = os.path.join(self.spend, month)
        os.makedirs(folder, exist_ok=True)
        with open(os.path.join(folder, session), "w") as f:
            f.write(line)

    def ledger(self, month):
        folder = os.path.join(self.spend, month)
        out = {}
        for name in sorted(os.listdir(folder)):
            with open(os.path.join(folder, name)) as f:
                out[name] = f.read()
        return out

    def run(self, *args):
        self.out, self.err = io.StringIO(), io.StringIO()
        return rl.main(list(args), {"CLAUDE_CONFIG_DIR": self.dir}, out=self.out, err=self.err)


class PriceTest(unittest.TestCase):
    def test_opus(self):
        u = {"input_tokens": M, "output_tokens": M, "cache_read_input_tokens": M,
             "cache_creation": {"ephemeral_5m_input_tokens": M, "ephemeral_1h_input_tokens": M}}
        self.assertAlmostEqual(rl.price("claude-opus-5-5", u), 4 + 20 + 0.2 + 5 + 8)

    def test_cache_writes_without_a_split_are_5_minute(self):
        self.assertAlmostEqual(rl.price("claude-opus-5-5", {"cache_creation_input_tokens": M}), 5)

    def test_haiku_tiers_by_prompt_size(self):
        small = {"input_tokens": 60_000, "cache_read_input_tokens": 40_000, "output_tokens": M}
        large = dict(small, input_tokens=60_001)
        self.assertAlmostEqual(rl.price("claude-haiku-5-5", small), 0.006 + 0.0004 + 0.5)
        self.assertAlmostEqual(rl.price("claude-haiku-5-5", large), 0.0300005 + 0.002 + 2.5)

    def test_unknown_model(self):
        self.assertIsNone(rl.price("claude-unknown-9", {"input_tokens": 1}))

    def test_odd_values_count_as_zero(self):
        u = {"input_tokens": "1000", "output_tokens": None, "cache_read_input_tokens": True}
        self.assertEqual(rl.price("claude-opus-5-5", u), 0)


class RebuildTest(unittest.TestCase):
    def setUp(self):
        self.c = Config()
        self.addCleanup(self.c.tmp.cleanup)

    def test_dry_run_writes_nothing(self):
        self.c.transcript("s1", response("s1", "2026-12-02T10:00:00Z", "m1", output_tokens=M))
        self.assertEqual(self.c.run("--month", "2026-12"), 0)
        self.assertFalse(os.path.exists(self.c.spend))

    def test_counts_only_the_month_in_utc(self):
        self.c.transcript("s1",
                          response("s1", "2026-11-30T23:59:59Z", "m0", output_tokens=M),
                          response("s1", "2026-12-01T00:00:00Z", "m1", output_tokens=M),
                          response("s1", "2027-01-01T00:00:00Z", "m2", output_tokens=M))
        self.assertEqual(self.c.run("--month", "2026-12", "--write"), 0)
        # $20 this month; last seen is everything up to now, $60.
        self.assertEqual(self.c.ledger("2026-12"), {"s1": "2000\t6000\t0\n"})

    def test_each_response_counts_once(self):
        r = response("s1", "2026-12-02T10:00:00Z", "m1", output_tokens=M)
        self.c.transcript("s1", r, r, "not json", {"type": "user", "sessionId": "s1"})
        self.c.run("--month", "2026-12", "--write")
        self.assertEqual(self.c.ledger("2026-12"), {"s1": "2000\t2000\t0\n"})

    def test_subagents_count_for_their_session(self):
        self.c.transcript("s1", response("s1", "2026-12-02T10:00:00Z", "m1", output_tokens=M))
        self.c.transcript("s1/subagents/agent-a", response("s1", "2026-12-02T10:01:00Z", "m2", output_tokens=M))
        self.c.run("--month", "2026-12", "--write")
        self.assertEqual(self.c.ledger("2026-12"), {"s1": "4000\t4000\t0\n"})

    def test_a_copied_response_counts_for_the_session_that_started_first(self):
        shared = response("a", "2026-12-03T10:00:00Z", "m2", output_tokens=M)
        self.c.transcript("a", response("a", "2026-12-02T10:00:00Z", "m1", output_tokens=M), shared)
        self.c.transcript("b", dict(shared, sessionId="b"),
                          response("b", "2026-12-04T10:00:00Z", "m3", output_tokens=M))
        self.c.run("--month", "2026-12", "--write")
        self.assertEqual(self.c.ledger("2026-12"), {"a": "4000\t4000\t0\n", "b": "2000\t2000\t0\n"})

    def test_last_seen_is_claude_codes_own_total(self):
        self.c.transcript("s1", response("s1", "2026-12-02T10:00:00Z", "m1", output_tokens=M),
                          {"type": "cost-state", "sessionId": "s1", "totalCostUSD": 25.004},
                          {"type": "cost-state", "sessionId": "s1", "totalCostUSD": 31.5})
        self.c.run("--month", "2026-12", "--write")
        self.assertEqual(self.c.ledger("2026-12"), {"s1": "2000\t3150\t0\n"})

    def test_existing_entries_are_kept(self):
        self.c.transcript("s1", response("s1", "2026-12-02T10:00:00Z", "m1", output_tokens=M),
                          response("s2", "2026-12-02T11:00:00Z", "m2", output_tokens=M))
        self.c.entry("2026-12", "s1", "9999\t1234\t500\n")
        self.c.run("--month", "2026-12", "--write")
        self.assertEqual(self.c.ledger("2026-12"), {"s1": "9999\t1234\t500\n", "s2": "2000\t2000\t0\n"})

    def test_replace_rebuilds_the_month_and_keeps_last_and_extra(self):
        self.c.transcript("s1", response("s1", "2026-12-02T10:00:00Z", "m1", output_tokens=M))
        self.c.entry("2026-12", "s1", "9999\t1234\t500\n")
        self.c.entry("2026-12", "gone", "700\t700\t0\n")
        self.c.run("--month", "2026-12", "--replace", "--write")
        # An entry with no transcript is kept as it is.
        self.assertEqual(self.c.ledger("2026-12"), {"gone": "700\t700\t0\n", "s1": "2000\t1234\t500\n"})

    def test_backs_the_month_up_first(self):
        self.c.transcript("s1", response("s1", "2026-12-02T10:00:00Z", "m1", output_tokens=M))
        self.c.entry("2026-12", "s1", "9999\t1234\t0\n")
        self.c.run("--month", "2026-12", "--write")
        backups = [d for d in os.listdir(os.path.dirname(self.c.spend)) if d.startswith("backup-")]
        self.assertEqual(len(backups), 1)
        with open(os.path.join(os.path.dirname(self.c.spend), backups[0], "s1")) as f:
            self.assertEqual(f.read(), "9999\t1234\t0\n")

    def test_files_are_private(self):
        self.c.transcript("s1", response("s1", "2026-12-02T10:00:00Z", "m1", output_tokens=M))
        self.c.run("--month", "2026-12", "--write")
        folder = os.path.join(self.c.spend, "2026-12")
        self.assertEqual(stat.S_IMODE(os.stat(folder).st_mode), 0o700)
        self.assertEqual(stat.S_IMODE(os.stat(os.path.join(folder, "s1")).st_mode), 0o600)
        self.assertEqual(os.listdir(folder), ["s1"])

    def test_session_names_are_plain_file_names(self):
        sid = "../x y/" + "z" * 80
        self.c.transcript("s1", response(sid, "2026-12-02T10:00:00Z", "m1", output_tokens=M))
        self.c.run("--month", "2026-12", "--write")
        self.assertEqual(list(self.c.ledger("2026-12")), ["xy" + "z" * 62])

    def test_unknown_model_in_the_month_refuses_to_write(self):
        self.c.transcript("s1", response("s1", "2026-12-02T10:00:00Z", "m1", model="claude-unknown-9", output_tokens=M))
        self.assertEqual(self.c.run("--month", "2026-12", "--write"), 1)
        self.assertIn("claude-unknown-9", self.c.err.getvalue())
        self.assertFalse(os.path.exists(self.c.spend))

    def test_unknown_model_outside_the_month_is_fine(self):
        self.c.transcript("s1", response("s1", "2026-11-02T10:00:00Z", "m0", model="claude-unknown-9", output_tokens=M),
                          response("s1", "2026-12-02T10:00:00Z", "m1", output_tokens=M))
        self.assertEqual(self.c.run("--month", "2026-12", "--write"), 0)
        self.assertEqual(self.c.ledger("2026-12"), {"s1": "2000\t2000\t0\n"})

    def test_help(self):
        for arg in ("--help", "-h"):
            self.assertEqual(self.c.run(arg), 0)
            self.assertIn("--replace", self.c.out.getvalue())
            self.assertIn("Limits:", self.c.out.getvalue())

    def test_bad_arguments(self):
        for args in (["--month", "2026-13"], ["--month", "26-12"], ["--bogus"], ["--month"]):
            self.assertEqual(self.c.run(*args), 2, args)
            self.assertIn("YYYY-MM", self.c.err.getvalue())


if __name__ == "__main__":
    unittest.main()
