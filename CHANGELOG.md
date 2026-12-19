# Changelog

[Back to README.md](README.md)

Notable changes, newest first. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/). Versions follow [Semantic Versioning](https://semver.org/).

Add a line under **Unreleased** in the same pull request as any change users would notice.

## Unreleased

## 0.4.0 (2026-12-19)

Fifth pilot version. The builds are still not code-signed.

### Changed

- The context segment shows both figures when they differ, as `ctx ▰▰▰▰▱▱▱▱▱▱ compact 36% · window 14% 144k/1M`. Since Claude Code 2.1.336, its percentage is of the auto-compact window, not the whole context window, so the old `36% 144k/1M` didn't add up. The bar and its colour follow `compact`. When the two figures are the same, one shows, as before.

## 0.3.1 (2026-12-19)

Fourth pilot version, with one fix. The builds are still not code-signed.

### Changed

- `cc-statusline help` lists `help` itself, along with `-h` and `--help`.

## 0.3.0 (2026-12-19)

Third pilot version. The builds are still not code-signed.

### Added

- `STATUSLINE_EXTRA_LIMIT`: your spend limit for usage credits, in dollars. With it set, the extra always shows against it, as `extra ▰▰▱▱▱ ≈$21.40/$50`, coloured like the plan limits. The statusline can't read the limit from claude.ai, so you set it yourself.

## 0.2.0 (2026-12-19)

Second pilot version. The builds are still not code-signed.

### Added

- The month's cost across every session on this machine, `month $142.30`, after the session cost, and `extra ≈$4.20` for the part spent while a 5h or 7d limit was used up: an estimate of usage credits on a Team or Enterprise seat. Both versions keep a small ledger in `~/.claude/cc-statusline/spend`. `month` is an API list-price estimate on every plan: close to the bill on API billing, mostly notional on Pro, Max and Team seats, where use within the limits is covered by the seat. `/usage` and the organisation's spend report give the real figures. `extra` needs `rate_limits` in the payload, which a Team seat sends; without it, `extra` never shows.

## 0.1.0 (2026-12-16)

First version of the program, for a small internal pilot. The builds are not code-signed, so macOS and Windows warn on first run.

### Added

- The `cc-statusline` program, a single Go program per platform that needs no bash, jq or Git. It renders the same statusline as the script, and `cc-statusline install` and `uninstall` set it up in `settings.json`.
- The MIT licence.
- Contribution guide, governance, code of conduct and security policy.

### Changed

- `install.sh` recognises the program as its own, and never overwrites a backup made in the same second.

### Deprecated

- The bash version, `statusline.sh` and `install.sh`. It keeps working, and gets fixes only, until it is retired.
