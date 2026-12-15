# claude-statusline

A global Claude Code statusline for keeping an eye on context, cache, cost and plan limits while you work.

```
Opus 5.5 · medium · think │ claude-statusline on main* │ “Session name” │ v2.1.347
ctx ▰▰▱▱▱▱▱▱▱▱ 18% 71k/1M │ ● cache 59m left ttl 1h · hit 93% │ +284 -0
$0.81 │ ⏱ 16m (api 2m) │ 5h ▱▱▱▱▱ 6% ↻4h35m │ 7d ▰▰▱▱▱ 35% ↻3d19h
```

## Install

Requires `bash`, `jq` and `git`. Works on Linux and macOS.

```sh
./install.sh              # symlinks ~/.claude/statusline.sh to this repo and sets statusLine in ~/.claude/settings.json
./install.sh --uninstall  # removes both
```

The installer backs up `settings.json` first and leaves your other keys alone. Because `~/.claude/statusline.sh` is a symlink, edits to `statusline.sh` here apply to every session on its next render. If you move this repo, run the installer again. It respects `CLAUDE_CONFIG_DIR`.

## What each segment means

| Segment | Source field | Why watch it |
|---|---|---|
| `Opus 5.5 · medium · think ⚡fast` | `model`, `effort`, `thinking`, `fast_mode` | Model, effort and fast mode are the biggest cost multipliers |
| `project/subdir on branch*` | `workspace`, git | `*` = uncommitted changes. Git results are cached for 5s |
| `“Session name”` | `session_name` | Helps you tell parallel sessions apart |
| `ctx ▰▰▱ 18% 71k/1M` | `context_window` | Green under 50%, yellow under 80%, red at 80% or more. Compact or clear before it turns red |
| `>200k` | `exceeds_200k_tokens` | Long-context pricing applies past 200k on some models |
| `● cache 59m left` / `○ cache cold (re-cache 161k)` | `prompt_cache` | If you resume after the cache expires, the whole context is billed again as cache writes |
| `hit 93%` | `prompt_cache.hit_ratio` | A low hit ratio means you're paying full input price |
| `+284 -0` | `cost.total_lines_*` | Lines changed this session |
| `$0.81` | `cost.total_cost_usd` | API-equivalent cost. On a subscription it's an estimate, not a bill |
| `⏱ 16m (api 2m)` | `cost.total_*duration_ms` | Wall-clock time compared with time spent waiting on the model |
| `5h ▱ 6% ↻4h35m` / `7d ▰▰ 35% ↻3d19h` | `rate_limits` | Plan usage and time until reset. Hidden for API-key users |

Any segment whose field is missing gets dropped, so older Claude Code versions and API-key accounts still render cleanly.

## Configuration

Set these environment variables in your shell profile:

| Variable | Default | Effect |
|---|---|---|
| `STATUSLINE_COST_WARN` | `10` | Session cost (USD) at which the cost turns yellow |
| `STATUSLINE_COST_CRIT` | `50` | Session cost (USD) at which the cost turns red |
| `STATUSLINE_GIT_TTL` | `5` | How many seconds git status stays cached |
| `NO_COLOR` | unset | Turns off ANSI colours |

## Development

```sh
tests/run.sh   # fixture-based assertions and a performance check (must stay under 100ms; about 14ms today)
```

The fixtures in `tests/fixtures/` are sanitised copies of a real payload from Claude Code 2.1.3xx. To see what your version sends, point `statusLine.command` at `tee /tmp/sl.json` for a moment.

**Known limitation:** Claude Code only re-renders the statusline on session events such as messages, tool calls and mode changes. While you're idle, the countdowns (`cache … left`, `↻`) stay frozen until the next event.
