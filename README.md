# claude-statusline

A global Claude Code statusline for keeping an eye on context, cache, cost and plan limits while you work.

```
Opus 5.5 · medium · think │ claude-statusline on main* │ “Session name” │ v2.1.347
ctx ▰▰▱▱▱▱▱▱▱▱ 18% 71k/1M │ ● cache 59m left ttl 1h · hit 93% │ +284 -0
$0.81 │ ⏱ 16m (api 2m) │ 5h ▱▱▱▱▱ 6% ↻4h35m │ 7d ▰▰▱▱▱ 35% ↻3d19h
```

## Install

Requires `bash` (3.2 or later), `jq` and `git` (2.28 or later). Works on Linux, macOS, WSL and Windows with Git Bash.

`jq` usually needs installing: `brew install jq` on macOS, `sudo apt install jq` or your package manager on Linux, `winget install jqlang.jq` on Windows. The installer needs it and stops with that hint if it's missing. If the statusline itself can't find jq, it falls back to a basic view instead of failing:

```
Opus 5.5 │ claude-statusline on main*
ctx ▰▰▱▱▱▱▱▱▱▱ 18% │ $0.81
jq not found · basic view · for the full statusline: brew install jq
```

It also falls back to the basic view, saying `jq failed`, if jq is installed but can't run (a broken install, or a wrong `STATUSLINE_JQ`). The basic view reads a few known fields in pure bash rather than parsing the JSON properly, so `\uXXXX` escapes in names appear as typed.

```sh
./install.sh              # symlinks ~/.claude/statusline.sh to this repo and sets statusLine in ~/.claude/settings.json
./install.sh --uninstall  # removes both
./install.sh --help
```

The installer backs up `settings.json` before changing it and leaves your other keys alone. It writes through a symlinked `settings.json`, so dotfiles setups keep working. If `~/.claude/statusline.sh` is a script of your own, it's moved to a `.bak-` file first. If another statusline is configured, the installer says it's replacing it; `--uninstall` only removes the statusline if it's this one. An unknown option, or a `settings.json` that isn't a single JSON object, stops the installer without changing anything. An empty `settings.json` is treated as `{}`. Because `~/.claude/statusline.sh` is a symlink, edits to `statusline.sh` here apply to every session on its next render. If you move this repo, run the installer again. It respects `CLAUDE_CONFIG_DIR`.

### Windows

Claude Code runs statusline commands through Git Bash when it's installed, so you need [Git for Windows](https://git-scm.com/download/win) and `jq` (`winget install jqlang.jq`). Without Git Bash, Claude Code falls back to PowerShell, which can't run this script. Under WSL, follow the Linux instructions.

Run `./install.sh` from Git Bash. Git Bash's `ln -s` copies files instead of linking them, so on Windows the installer doesn't create `~/.claude/statusline.sh`. Instead it sets the command to `bash 'C:/path/to/this/repo/statusline.sh'`, so edits here still apply on the next render. To choose the mode yourself, set `CC_STATUSLINE_INSTALL_MODE=link` or `direct`.

The repo's `.gitattributes` keeps the scripts' line endings as LF even with `core.autocrlf=true`. If you cloned before that file existed and see `$'\r': command not found`, commit or stash your changes, then run `git rm --cached -r . && git reset --hard`; it rewrites every file in the working tree.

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
| `STATUSLINE_JQ` | `jq` | The jq command to use, for example a full path to `jq.exe` that isn't on `PATH`. Used by the installer too |

The cost is always shown with a decimal point, whatever your locale. Its colour follows the amount shown, rounded to the cent. A threshold must be a plain decimal such as `12.5`; anything else, including `1e1` or a negative number, falls back to its default. A negative cost shows as `$0.00`.

## Development

```sh
tests/run.sh   # rendering, git, installer and performance tests (budget 100ms, 250ms on Windows; about 10ms on Linux)
```

The tests only touch a temporary directory: the git cache and the installer's config directory are redirected there. CI runs `shellcheck` (pinned to v0.11.0, on Linux) and the tests on Ubuntu, on macOS under the system bash 3.2, and on Windows under Git Bash. So avoid bash 4+ features such as associative arrays and `mapfile`. Starting a process is slow on Windows, so a render only starts `jq` and, when its cache is stale, `git`. (The basic view on bash older than 5, such as macOS's 3.2, also starts `date`, since it has no `jq` to tell the time.) The tests cover the basic view by pointing `STATUSLINE_JQ` at a command that doesn't exist. Helpers set variables rather than being called through `$(...)`, which would start a subshell.

The fixtures in `tests/fixtures/` are sanitised copies of a real payload from Claude Code 2.1.3xx. To see what your version sends, point `statusLine.command` at `tee /tmp/sl.json` for a moment.

**Known limitation:** Claude Code only re-renders the statusline on session events such as messages, tool calls and mode changes. While you're idle, the countdowns (`cache … left`, `↻`) stay frozen until the next event.
