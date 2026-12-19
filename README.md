# claude-statusline

A global Claude Code statusline for keeping an eye on context, cache, cost and plan limits while you work.

```
Opus 5.5 · medium · think │ claude-statusline on main* │ “Session name” │ v2.1.347
ctx ▰▰▰▰▱▱▱▱▱▱ compact 36% · window 14% 144k/1M │ ● cache 59m left ttl 1h · hit 93% │ +284 -0
$0.81 · month $142.30 · extra ≈$4.20 │ ⏱ 16m (api 2m) │ 5h ▱▱▱▱▱ 6% ↻4h35m │ 7d ▰▰▱▱▱ 35% ↻3d19h
```

It comes in two versions that show exactly the same thing:

| Version | Needs | Status |
|---|---|---|
| `cc-statusline`, a single program | Nothing else; `git` is optional | Recommended |
| `statusline.sh`, a bash script | `bash`, `jq` and `git` | Deprecated: it keeps working until it is retired |

## Install the program

Version 0.4.0 is in a small internal pilot. Its builds aren't published for download yet: pilot users get the file for their platform from a maintainer (see [MAINTAINERS.md](MAINTAINERS.md)). The builds aren't code-signed, so macOS and Windows may warn the first time.

<details>
<summary>Installing a pilot build</summary>

The files are named `cc-statusline_<version>_<os>_<arch>`: `darwin_arm64` for a Mac with Apple silicon, `darwin_amd64` for an Intel Mac, `windows_amd64.exe` for most Windows PCs, `linux_amd64` or `linux_arm64` for Linux and WSL. Compare its checksum with the line in `SHA256SUMS`.

On macOS and Linux:

```sh
mkdir -p ~/.local/bin
mv cc-statusline_0.4.0_darwin_arm64 ~/.local/bin/cc-statusline   # use your file's name
chmod +x ~/.local/bin/cc-statusline
xattr -d com.apple.quarantine ~/.local/bin/cc-statusline 2>/dev/null   # macOS: allow the unsigned program
cc-statusline install
```

If `cc-statusline` isn't found, add `~/.local/bin` to your `PATH`. On Windows, in PowerShell:

```powershell
$dir = "$env:LOCALAPPDATA\Programs\cc-statusline"
New-Item -ItemType Directory -Force $dir | Out-Null
Move-Item cc-statusline_0.4.0_windows_amd64.exe "$dir\cc-statusline.exe"   # use your file's name
Unblock-File "$dir\cc-statusline.exe"   # allow the unsigned program
[Environment]::SetEnvironmentVariable("Path", [Environment]::GetEnvironmentVariable("Path", "User") + ";$dir", "User")
& "$dir\cc-statusline.exe" install
```

</details>

Or build it from this repo. With Go 1.27 or later:

```sh
git checkout v0.4.0                                          # or stay on main for the latest
go build -o ~/.local/bin/cc-statusline ./cmd/cc-statusline   # any folder on your PATH
cc-statusline install
```

Without Go, build it in the [development container](#development), which needs only Docker. Set `GOOS` to `linux`, `darwin` or `windows` and `GOARCH` to `amd64` or `arm64` for your machine:

```sh
dev/run.sh env GOOS=darwin GOARCH=arm64 go build -o bin/cc-statusline ./cmd/cc-statusline
```

Then move `bin/cc-statusline` to a folder on your `PATH` and run `cc-statusline install`.

```sh
cc-statusline install     # sets statusLine in ~/.claude/settings.json
cc-statusline uninstall   # removes it, leaving any other statusline alone
cc-statusline version
cc-statusline help
```

The statusline is active in every session on its next render; there's nothing to restart.

<details>
<summary>What <code>install</code> changes, and switching from the bash script</summary>

`install` writes the program's path as found on your `PATH`, such as Homebrew's `bin/cc-statusline`, rather than the versioned folder it really lives in, so upgrades don't break the setting. The path uses forward slashes and is quoted if it holds spaces; on Windows, a folder without spaces is safest.

It edits `settings.json` the way the bash installer does:

- Your other keys stay in their order, with numbers spelled as you wrote them.
- The file is backed up before it changes, and only when it changes. Two backups in the same second get `-2`, `-3` rather than overwriting each other.
- A symlinked `settings.json` (dotfiles) stays a symlink and keeps its permissions.
- A missing or empty `settings.json` starts as `{}`. One that isn't a single JSON object stops the installer without changing anything.
- If another statusline is configured, it says it's replacing it. `uninstall` never creates a file and only removes this statusline.
- It respects `CLAUDE_CONFIG_DIR`.

Coming from the bash script, just run `cc-statusline install`. It recognises the script's setup as its own, replaces it without a warning and removes the old `~/.claude/statusline.sh` link. To go back, run `./install.sh`, which recognises the program the same way.

</details>

## Install the bash script (deprecated)

The script keeps working, unchanged, until it is retired; new users should prefer the program. It requires `bash` (3.2 or later), `jq` and `git` (2.28 or later), and works on Linux, macOS, WSL and Windows with Git Bash.

```sh
./install.sh              # symlinks ~/.claude/statusline.sh to this repo and sets statusLine in ~/.claude/settings.json
./install.sh --uninstall  # removes both
./install.sh --help
```

`jq` usually needs installing: `brew install jq` on macOS, `sudo apt install jq` or your package manager on Linux, `winget install jqlang.jq` on Windows. The installer stops with that hint if it's missing.

<details>
<summary>The basic view without jq, the installer's safeguards, and Windows</summary>

If the statusline can't find jq, it falls back to a basic view instead of failing:

```
Opus 5.5 │ claude-statusline on main*
ctx ▰▰▱▱▱▱▱▱▱▱ 18% │ $0.81
jq not found · basic view · for the full statusline: brew install jq
```

It also falls back to the basic view, saying `jq failed`, if jq is installed but can't run (a broken install, or a wrong `STATUSLINE_JQ`). The basic view reads a few known fields in pure bash rather than parsing the JSON properly, so `\uXXXX` escapes in names appear as typed.

The installer backs up `settings.json` before changing it and leaves your other keys alone. It writes through a symlinked `settings.json`, so dotfiles setups keep working. If `~/.claude/statusline.sh` is a script of your own, it's moved to a `.bak-` file first. If another statusline is configured, the installer says it's replacing it; `--uninstall` only removes the statusline if it's this one (the script or the program). An unknown option, or a `settings.json` that isn't a single JSON object, stops the installer without changing anything. An empty `settings.json` is treated as `{}`. Because `~/.claude/statusline.sh` is a symlink, edits to `statusline.sh` here apply to every session on its next render. If you move this repo, run the installer again. It respects `CLAUDE_CONFIG_DIR`.

**Windows.** Claude Code runs statusline commands through Git Bash when it's installed, so you need [Git for Windows](https://git-scm.com/download/win) and `jq` (`winget install jqlang.jq`). Without Git Bash, Claude Code falls back to PowerShell, which can't run this script. Under WSL, follow the Linux instructions.

Run `./install.sh` from Git Bash. Git Bash's `ln -s` copies files instead of linking them, so on Windows the installer doesn't create `~/.claude/statusline.sh`. Instead it sets the command to `bash 'C:/path/to/this/repo/statusline.sh'`, so edits here still apply on the next render. To choose the mode yourself, set `CC_STATUSLINE_INSTALL_MODE=link` or `direct`.

The repo's `.gitattributes` keeps the scripts' line endings as LF even with `core.autocrlf=true`. If you cloned before that file existed and see `$'\r': command not found`, commit or stash your changes, then run `git rm --cached -r . && git reset --hard`; it rewrites every file in the working tree.

</details>

## What each segment means

| Segment | Source field | Why watch it |
|---|---|---|
| `Opus 5.5 · medium · think ⚡fast` | `model`, `effort`, `thinking`, `fast_mode` | Model, effort and fast mode are the biggest cost multipliers |
| `project/subdir on branch*` | `workspace`, git | `*` = uncommitted changes. Git results are cached for 5s. Without git, the program still shows the branch, but no `*` |
| `“Session name”` | `session_name` | Helps you tell parallel sessions apart |
| `ctx ▰▰▰ compact 36% · window 14% 144k/1M` | `context_window` | How full the context is. Since Claude Code 2.1.336, its percentage is of the auto-compact window, so `compact` is how close Claude Code is to compacting, and the bar shows it: green under 50%, yellow under 80%, red at 80% or more. `window` is the share of the whole context window those tokens fill. When the two are the same, as with auto-compact off or an older Claude Code, one figure shows: `ctx ▰▰ 18% 71k/1M`. Compact or clear before it turns red |
| `>200k` | `exceeds_200k_tokens` | Long-context pricing applies past 200k on some models |
| `● cache 59m left` / `○ cache cold (re-cache 161k)` | `prompt_cache` | If you resume after the cache expires, the whole context is billed again as cache writes |
| `hit 93%` | `prompt_cache.hit_ratio` | A low hit ratio means you're paying full input price |
| `+284 -0` | `cost.total_lines_*` | Lines changed this session |
| `$0.81` | `cost.total_cost_usd` | API-equivalent cost. On a subscription it's an estimate, not a bill |
| `month $142.30` | `cost.total_cost_usd`, `session_id` | This calendar month's cost (UTC) across every session on this machine, at API list prices on every plan. Close to the bill on API billing; mostly notional on Pro, Max and Team seats. See [Monthly spend](#monthly-spend) |
| `extra ≈$4.20` | `cost.total_cost_usd`, `rate_limits` | The part of that spent while a 5h or 7d limit was at 100%. On a Team or Enterprise seat, that's when usage credits are spent. Shown once there is some, and never without `rate_limits` in the payload. With `STATUSLINE_EXTRA_LIMIT`, always shown against your limit: `extra ▰▰▱▱▱ ≈$21.40/$50`. Without `rate_limits`, that stays at `≈$0.00` |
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
| `STATUSLINE_EXTRA_LIMIT` | unset | Your spend limit for usage credits (USD), such as `50`. The extra is then shown against it, with a bar coloured like the plan limits. See [Monthly spend](#monthly-spend) |
| `NO_COLOR` | unset | Turns off ANSI colours |
| `CLAUDE_CONFIG_DIR` | `~/.claude` | Where the installers find `settings.json`, and where the month's spend is kept |
| `STATUSLINE_JQ` | `jq` | Bash script only: the jq command to use, for example a full path to `jq.exe` that isn't on `PATH`. Used by `install.sh` too |

The cost is always shown with a decimal point, whatever your locale. Its colour follows the amount shown, rounded to the cent. A threshold must be a plain decimal such as `12.5`; anything else, including `1e1` or a negative number, falls back to its default. A negative cost shows as `$0.00`.

### Monthly spend

The statusline keeps a small ledger so it can add up every session's cost for the month. Each session has its own file, `~/.claude/cc-statusline/spend/<YYYY-MM>/<session id>`, holding three amounts in cents: what the session spent this month, its cost when last seen, and the extra. Both versions read and write the same files, so you can switch between them.

`month` is Claude Code's estimate of what your use would cost at API list prices. It's worked out the same way on every plan, but it means something different on each:

- **API billing (Console or a cloud provider):** close to what you're billed, give or take any pricing your organisation has agreed.
- **Pro, Max and Team seats:** mostly notional. Use within the 5h and 7d limits is covered by the seat; only usage credits, spent once a limit runs out, cost extra. `extra ≈` estimates that part.
- **Enterprise:** depends on your contract.

For real figures, run `/usage` in Claude Code: on a Team or Enterprise seat it shows your own spend this month against any limit your organisation set. Admins can also see estimated spend per user and per model in the spend report in the organisation's analytics.

The numbers are rough:

- They're estimates, not your bill, and may differ from it even on API billing.
- They only count sessions on this machine that ran with this statusline, from the day you installed this version. Use on other machines and in claude.ai isn't included.
- The extra is a guess. Any rise in a session's cost seen while a plan limit shows 100% counts as extra, even if the limit was reached partway through that turn. Usage credits may not be charged at exactly those prices.
- The extra needs `rate_limits` in the payload. Claude Code's statusline docs say it appears only for Pro, Max and Ultra subscribers, or behind a gateway that sets a spend limit, but a Team seat on Claude Code 2.1.351 does send `five_hour` and `seven_day` (checked in December 2026). We haven't checked Enterprise. Where the payload has no `rate_limits`, as with API billing, nothing ever counts as extra: `extra` doesn't show, or, with `STATUSLINE_EXTRA_LIMIT` set, stays at `≈$0.00`. We also haven't yet seen a payload taken while usage credits were being spent, so it's unconfirmed that `used_percentage` reaches 100 then.
- Months are UTC calendar months, which may not match your billing cycle. A session that runs into a new month counts only what it spends after the month starts.

If your organisation sets you a spend limit for usage credits, put it in `STATUSLINE_EXTRA_LIMIT`, in dollars, for example `export STATUSLINE_EXTRA_LIMIT=50` in your shell profile. The statusline can't read the limit itself: it's only available from claude.ai, and the statusline makes no network calls. The extra then always shows, as `extra ▰▰▱▱▱ ≈$21.40/$50`, green under 50%, yellow from 50% and red from 80%, even before there is any: `extra ▱▱▱▱▱ ≈$0.00/$50`. Without `rate_limits` in the payload, as with API billing, it stays at `≈$0.00`, so the setting is no use there. It's the same estimate, so check `/usage` as you near the limit. Your organisation's limit may also reset on a different day from the ledger's UTC month. Only a plain decimal from one cent up counts; anything else, such as `1e2` or `50,5`, is treated as no limit.

The basic view without jq doesn't show `month` or `extra`. To start again, delete the month's folder.

To count the part of the month from before you installed this version, run `dev/rebuild_ledger.py` from a clone of this repo. It needs Python 3 and nothing else, reads only Claude Code's transcripts in `~/.claude/projects`, and prices each response at API list prices. It prints what it would change; add `--write` to write it, after a backup. It can't rebuild the extra, and Claude Code deletes transcripts after 30 days by default. `dev/rebuild_ledger.py --help` explains the rest.

## Development

Everything runs in a Docker container, so the host needs only Docker: no Go, modules or caches are installed on it. `dev/run.sh` builds the image (`dev/Dockerfile`, Go pinned by version and digest), mounts only this repo and runs offline unless `DEV_NETWORK=1`.

```sh
dev/run.sh go test ./...                                      # Go unit tests
dev/run.sh go build -o bin/cc-statusline ./cmd/cc-statusline  # build the program
dev/run.sh tests/run.sh                                       # the bash script's tests
dev/run.sh env STATUSLINE_BIN=bin/cc-statusline tests/run.sh  # the shared tests, on the program
dev/run.sh tests/compare.sh bin/cc-statusline                 # both versions side by side
dev/run.sh go test ./internal/render -run '^$' -fuzz FuzzRender -fuzztime 60s
```

To build a version for every platform, from a clean checkout of its tag: `dev/release.sh 0.4.0`. The programs and a `SHA256SUMS` file go into `bin/release/v0.4.0/`.

| Path | Holds |
|---|---|
| `cmd/cc-statusline` | The command: rendering, `install`, `uninstall`, `version` |
| `internal/payload` | Tolerant reading of Claude Code's JSON, with the same rules as the script's jq |
| `internal/render` | Segments, colours, sizes, durations, cost and the three lines |
| `internal/gitinfo` | Git status, its cache, and the `.git/HEAD` fallback |
| `internal/ledger` | The month's spend across sessions: the files `statusline.sh` shares |
| `internal/settings` | Editing `settings.json` in order, install and uninstall |
| `statusline.sh`, `install.sh` | The deprecated bash version |
| `tests/run.sh`, `tests/compare.sh`, `tests/fixtures/` | Acceptance tests, the side-by-side check, sample payloads |
| `dev/run.sh`, `dev/release.sh` | The development container, and the release builds |
| `dev/rebuild_ledger.py` | Rebuilds a month of the spend ledger from Claude Code's transcripts |

Until the script is retired, a change to what the statusline shows goes into both versions in the same pull request: `tests/compare.sh` renders the fixtures and 300 generated payloads with both and fails on any difference. The script gets fixes only, no new features.

<details>
<summary>Maintainer notes</summary>

**CI.** Every push to a pull request runs on Ubuntu, on macOS under the system bash 3.2, and on Windows under Git Bash: `shellcheck` (pinned to v0.11.0, on Linux), the script's tests, `gofmt`, `go vet`, the Go tests, then the shared tests and the side-by-side check on the built program. On Windows the tests give the program `C:/` paths, as Claude Code does, since a native program can't read Git Bash's `/d/...` paths. **Temporary:** macOS runs on Intel (`macos-26-intel`), because GitHub's hosted macOS arm64 runners often never pick a job up ([actions/runner-images#15291](https://github.com/actions/runner-images/issues/15291)). Switch `ci.yml` back to `macos-latest` once they start jobs reliably again, retesting regularly in a pull request. Revisit it when the repo moves to Bitbucket, whose Pipelines run macOS only on self-hosted runners.

**Tests.** They only touch a temporary directory: the git cache, the spend ledger and the installers' config folder are redirected there. Render budget: 100ms, or 250ms on Windows. The script takes about 10ms on Linux and 90ms on Windows; the program takes 2ms and 15ms. The fixtures in `tests/fixtures/` are sanitised copies of a real payload from Claude Code 2.1.3xx. To see what your version sends, point `statusLine.command` at `tee /tmp/sl.json` for a moment.

**Shared between the versions.** Both read the same settings and cache git status in the same files (`${XDG_RUNTIME_DIR:-${TMPDIR:-/tmp}}/claude-statusline-<uid>`, private, never a symlink). The program writes `settings.json` byte for byte as jq does, so switching installers doesn't reformat it. Where the script's jq fails on a wrongly typed field, such as `"model": "x"`, and prints `statusline: unreadable input`, the program just drops that segment.

**The bash script.** It must stay bash 3.2 compatible, so avoid bash 4+ features such as associative arrays and `mapfile`. Starting a process is slow on Windows, so a render only starts `jq` and, when its cache is stale, `git`. (The basic view on bash older than 5, such as macOS's 3.2, also starts `date`, since it has no `jq` to tell the time.) The tests cover the basic view by pointing `STATUSLINE_JQ` at a command that doesn't exist. Helpers set variables rather than being called through `$(...)`, which would start a subshell.

</details>

**Known limitation:** Claude Code only re-renders the statusline on session events such as messages, tool calls and mode changes. While you're idle, the countdowns (`cache … left`, `↻`) stay frozen until the next event.

## Contributing

Contributions are welcome: see [CONTRIBUTING.md](CONTRIBUTING.md). The project follows a [code of conduct](CODE_OF_CONDUCT.md), and [SECURITY.md](SECURITY.md) explains how to report a vulnerability privately. [GOVERNANCE.md](GOVERNANCE.md) and [MAINTAINERS.md](MAINTAINERS.md) cover who decides what. Notable changes are listed in [CHANGELOG.md](CHANGELOG.md).

## Licence

[MIT](LICENSE)
