# Changelog

[Back to README.md](README.md)

Notable changes, newest first. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/). Versions follow [Semantic Versioning](https://semver.org/).

Add a line under **Unreleased** in the same pull request as any change users would notice.

## Unreleased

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
