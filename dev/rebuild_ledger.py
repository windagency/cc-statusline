#!/usr/bin/env python3
"""Rebuilds a month of the spend ledger from Claude Code's transcripts.

Usage: dev/rebuild_ledger.py [--month YYYY-MM] [--replace] [--write]

The statusline only learns a session's cost while it renders it, so the
ledger misses whatever was spent before it was installed. Claude Code keeps
every session's transcript under $CLAUDE_CONFIG_DIR/projects (default
~/.claude/projects), with the token counts of each response. This prices
each response at API list prices and adds up, per session, what was spent in
the month (UTC, as the ledger counts it).

Without --write it only prints what it would change. With --write it copies
the month's folder to cc-statusline/backup-<time>-<month> first, then:

- a session the ledger has no entry for gets one: the rebuilt month,
  Claude Code's own latest total for it as the last cost seen (its
  "cost-state" record, or the rebuilt total when there is none), and no
  extra;
- an entry the ledger already has stays as it is, since the statusline
  wrote it from Claude Code's own figures, which can be higher than the
  transcripts show. With --replace, it gets the rebuilt month instead, and
  keeps its last cost seen and its extra so the statusline carries on from
  it: use it to correct entries that were wrong, such as a session counted
  twice;
- an entry with nothing in the transcripts stays as it is.

Limits:
- The extra can't be rebuilt: the transcripts don't record the plan limits
  at each response, so new entries get none.
- A resumed or forked session copies earlier responses into its own
  transcript. Each response counts once, for the session that started
  first (ties go to the lower session id), so the month's total is right
  even when the split between those two sessions isn't.
- Prices are list prices in the table below. A response from a model the
  table doesn't know stops --write for that month: add the model's prices.
- Claude Code deletes transcripts after cleanupPeriodDays (30 by default),
  so rebuild a month before that.

It reads only local files, makes no network calls and needs only Python 3's
standard library. Run it on the host, where ~/.claude is: the development
container can't see it.
"""
import glob
import json
import math
import os
import re
import shutil
import sys
import time
from collections import Counter, defaultdict

MAX_CENTS = 999999999999999  # as internal/ledger

# USD per million tokens: input, output, 5-minute cache write, 1-hour cache
# write, cache read. List prices as of November 2026; Claude Code's own
# cost-state records agree with them to the cent.
PRICES = {
    "claude-opus-5-5": (4.00, 20.00, 5.00, 8.00, 0.20),
    "claude-sonnet-5-5": (2.00, 10.00, 2.50, 4.00, 0.10),
    "claude-haiku-5-5": (0.10, 0.50, 0.125, 0.20, 0.01),
}
# Claude Haiku 5.5 costs more once the prompt is over 100K tokens.
HAIKU_LARGE = (0.50, 2.50, 0.625, 1.00, 0.05)


def num(v):
    """A token count, or 0 when it isn't a number."""
    return v if isinstance(v, (int, float)) and not isinstance(v, bool) else 0


def price(model, usage):
    """A response's cost in USD, or None for a model without prices."""
    p = PRICES.get(model)
    if p is None:
        return None
    inp, out = num(usage.get("input_tokens")), num(usage.get("output_tokens"))
    read = num(usage.get("cache_read_input_tokens"))
    split = usage.get("cache_creation")
    if isinstance(split, dict):
        w5, w1 = num(split.get("ephemeral_5m_input_tokens")), num(split.get("ephemeral_1h_input_tokens"))
    else:
        w5, w1 = num(usage.get("cache_creation_input_tokens")), 0
    if model == "claude-haiku-5-5" and inp + read + w5 + w1 > 100_000:
        p = HAIKU_LARGE
    return (inp * p[0] + out * p[1] + w5 * p[2] + w1 * p[3] + read * p[4]) / 1e6


def session_name(sid):
    """As internal/ledger's SessionName: a plain file name."""
    return re.sub(r"[^A-Za-z0-9_-]", "", sid)[:64]


def cents(usd):
    return min(int(math.floor(usd * 100 + 0.5)), MAX_CENTS) if usd > 0 else 0


def scan(projects):
    """Reads every transcript: each response once, each session's first
    timestamp, and Claude Code's own latest total per session."""
    responses = {}  # response id -> [model, usage, timestamp, sessions]
    first, state = {}, {}
    for path in glob.glob(os.path.join(glob.escape(projects), "**", "*.jsonl"), recursive=True):
        with open(path, encoding="utf-8", errors="replace") as f:
            for line in f:
                if '"usage"' not in line and '"cost-state"' not in line:
                    continue
                try:
                    r = json.loads(line)
                except ValueError:
                    continue
                sid = r.get("sessionId") if isinstance(r, dict) else None
                if not isinstance(sid, str) or not session_name(sid):
                    continue
                sid = session_name(sid)
                ts = r.get("timestamp")
                if isinstance(ts, str) and ts and ts < first.get(sid, "\uffff"):
                    first[sid] = ts
                if r.get("type") == "cost-state":
                    total = num(r.get("totalCostUSD"))
                    state[sid] = max(state.get(sid, 0), total)
                    continue
                m = r.get("message")
                if r.get("type") != "assistant" or not isinstance(m, dict) or not isinstance(m.get("usage"), dict):
                    continue
                key = m.get("id") or r.get("requestId")
                if not key or m.get("model") == "<synthetic>":
                    continue
                # Each content block repeats the response's usage, and a
                # resumed session copies earlier responses: keep one.
                if key not in responses:
                    responses[key] = [m.get("model"), m["usage"], ts if isinstance(ts, str) else "", set()]
                responses[key][3].add(sid)
    return responses, first, state


def tally(responses, first, start, end):
    """Per session: spent from start to end, and spent in all."""
    month, total = defaultdict(float), defaultdict(float)
    unknown, copied = Counter(), 0
    for model, usage, ts, sids in responses.values():
        usd = price(model, usage)
        if usd is None:
            if start <= ts < end:
                unknown[model] += 1
            continue
        copied += len(sids) > 1
        sid = min(sids, key=lambda s: (first.get(s, "\uffff"), s))
        total[sid] += usd
        if start <= ts < end:
            month[sid] += usd
    return month, total, unknown, copied


def read_ledger(folder):
    entries = {}
    if not os.path.isdir(folder):
        return entries
    for name in os.listdir(folder):
        if name.startswith("."):
            continue
        try:
            with open(os.path.join(folder, name)) as f:
                m = re.fullmatch(r"([0-9]{1,15})\t([0-9]{1,15})\t([0-9]{1,15})\n?", f.read(64))
        except OSError:
            continue
        if m:
            entries[name] = tuple(int(x) for x in m.groups())
    return entries


def plan(existing, month, total, state, replace=False):
    """The ledger to write: name -> (month, last, extra) in cents."""
    out = dict(existing)
    for sid, usd in month.items():
        if sid in existing:
            if replace:
                _, last, extra = existing[sid]
                out[sid] = (cents(usd), last, extra)
        elif usd > 0:
            out[sid] = (cents(usd), cents(state.get(sid, total[sid])), 0)
    return out


def write_ledger(folder, entries, backup):
    if os.path.isdir(folder):
        shutil.copytree(folder, backup)
        os.chmod(backup, 0o700)
    os.makedirs(folder, mode=0o700, exist_ok=True)
    os.chmod(folder, 0o700)
    for name, (m, last, extra) in entries.items():
        tmp = os.path.join(folder, "." + name + ".rebuild")
        fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "w") as f:
            f.write(f"{m}\t{last}\t{extra}\n")
        os.replace(tmp, os.path.join(folder, name))


def main(argv, env, out=sys.stdout, err=sys.stderr):
    args, write, replace = list(argv), False, False
    month_name = time.strftime("%Y-%m", time.gmtime())
    while args:
        a = args.pop(0)
        if a == "--write":
            write = True
        elif a == "--replace":
            replace = True
        elif a in ("--help", "-h"):
            print(__doc__.strip(), file=out)
            return 0
        elif a == "--month" and args:
            month_name = args.pop(0)
        else:
            print(__doc__.split("\n\n")[1], file=err)
            return 2
    if not re.fullmatch(r"[0-9]{4}-(0[1-9]|1[0-2])", month_name):
        print(f"not a month: {month_name} (YYYY-MM)", file=err)
        return 2
    year, mon = int(month_name[:4]), int(month_name[5:])
    start = f"{month_name}-01T00:00:00"
    end = f"{year + mon // 12:04d}-{mon % 12 + 1:02d}-01T00:00:00"

    config = env.get("CLAUDE_CONFIG_DIR") or os.path.join(os.path.expanduser("~"), ".claude")
    spend = os.path.join(config, "cc-statusline", "spend")
    folder = os.path.join(spend, month_name)

    responses, first, state = scan(os.path.join(config, "projects"))
    month, total, unknown, copied = tally(responses, first, start, end)
    existing = read_ledger(folder)
    new = plan(existing, month, total, state, replace)

    def dollars(entries):
        return sum(e[0] for e in entries.values()) / 100

    print(f"{month_name}: {sum(1 for v in month.values() if v > 0)} sessions in the transcripts,"
          f" ${sum(month.values()):.2f} at list prices", file=out)
    if copied:
        print(f"  {copied} responses copied between sessions, counted once", file=out)
    print(f"ledger: {len(existing)} entries, month ${dollars(existing):.2f}"
          f" -> {len(new)} entries, month ${dollars(new):.2f}", file=out)
    if unknown:
        print("no prices for " + ", ".join(f"{m} ({n} responses)" for m, n in unknown.items())
              + ": add them to PRICES", file=err)
        return 1
    if not write:
        print("dry run: nothing written; --write to write it", file=out)
        return 0
    backup = os.path.join(os.path.dirname(spend), time.strftime("backup-%Y%m%dT%H%M%S-", time.gmtime()) + month_name)
    write_ledger(folder, new, backup)
    print(f"written; the old entries are in {backup}" if existing else "written", file=out)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:], os.environ))
