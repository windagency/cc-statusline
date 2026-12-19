# Contributing

[Back to README.md](README.md) • [GOVERNANCE.md](GOVERNANCE.md) • [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md) • [SECURITY.md](SECURITY.md)

Thanks for helping. This file covers how a change gets from an idea to `main`. For how the code is laid out and the commands to run it, see [Development](README.md#development) in the README.

## Before you start

- **Bugs:** open an issue with the details listed under [Reporting a bug](#reporting-a-bug).
- **Small fixes:** open a pull request straight away.
- **Bigger changes:** open an issue first if the change is in the list under [When to discuss first](GOVERNANCE.md#when-to-discuss-first). It saves you writing code that won't be merged.
- **Security issues:** don't open a public issue. Follow [SECURITY.md](SECURITY.md).

## Set up

You only need Docker and git. Go, its modules and caches stay in a container: `dev/run.sh` builds it, mounts only this repo and runs offline.

```sh
dev/run.sh go test ./...                                      # Go unit tests
dev/run.sh go build -o bin/cc-statusline ./cmd/cc-statusline  # build the program
```

Please don't add steps that install Go or other tools on the host.

## Make the change

1. **Branch from `main`.** Name it after the kind of change: `feat/…`, `fix/…`, `docs/…`, `ci/…` or `chore/…`.
2. **Test first.** Write the test, run it and watch it fail, then make it pass. A bug fix comes with a test that reproduced the bug.
3. **Keep it small.** One concern per pull request, in small commits that each leave the tests passing. Don't tidy unrelated code in the same change.
4. **Change both versions together.** Until the bash script is retired, a change to what the statusline shows goes into `statusline.sh` and the Go program in the same pull request. `tests/compare.sh` fails on any difference. The script takes fixes only, no new features.
5. **Update the docs** that the change affects, in the same pull request.

<details>
<summary>Rules the code follows</summary>

- **Go:** standard library only, formatted with `gofmt`. A new dependency needs discussing first.
- **Bash:** stays compatible with bash 3.2, the macOS default, so no associative arrays or `mapfile`. Starting a process is slow on Windows, so a render starts only `jq`; `git` when its cache is stale; `mv` when the session's cost has moved; and `mkdir` once a month.
- **No network calls.** The statusline reads the session data Claude Code passes in, its own spend ledger under `~/.claude/cc-statusline` and, when git is installed, the repository's status. Nothing else.
- **Untrusted input:** nothing in the payload may break the render or the terminal. Control characters are removed from everything shown, and a test covers each new field's odd values and types.
- **`settings.json`:** edited in place, keeping key order and other keys, with a backup that is never overwritten.
- **Fixtures:** sanitise any real payload before committing it, removing names, paths and session ids.
- **Language:** British English in documentation and comments, American English in identifiers and code.

</details>

## Check before you push

```sh
dev/run.sh gofmt -l .                                         # prints nothing when formatted
dev/run.sh go vet ./...
dev/run.sh go test ./...
dev/run.sh go build -o bin/cc-statusline ./cmd/cc-statusline
dev/run.sh tests/run.sh                                       # the bash script
dev/run.sh env STATUSLINE_BIN=bin/cc-statusline tests/run.sh  # the same tests on the program
dev/run.sh tests/compare.sh bin/cc-statusline                 # both versions side by side
dev/run.sh python3 -m unittest discover -s dev -p '*_test.py' # the ledger rebuild script
shellcheck statusline.sh install.sh tests/run.sh tests/compare.sh dev/run.sh dev/release.sh
```

CI runs all of these on Ubuntu, macOS (with its bash 3.2) and Windows (Git Bash), plus `shellcheck` v0.11.0 on Linux. If you don't have `shellcheck`, CI will run it for you.

## Commit messages

We suggest [Conventional Commits](https://www.conventionalcommits.org/en/v1.0.0/), though nothing enforces it: a type, then a short summary in the imperative, for example `fix: never overwrite a settings backup`. The common types are `feat`, `fix`, `docs`, `test`, `ci`, `refactor` and `chore`. Mark a change that breaks something people rely on with `!` after the type, such as `feat!:`. Keep the first line under 72 characters, with no full stop. If the reason isn't obvious, add a body after a blank line that explains why.

Older commits use a plain summary without a type. Leave them as they are.

## Open the pull request

Say what changed and why, how you tested it, and link the issue if there is one. A maintainer reviews it (see [MAINTAINERS.md](MAINTAINERS.md)). It's merged once CI passes and the review is done.

## Reporting a bug

Please include:

- `cc-statusline version`, or the commit if you run the script
- your operating system, and your shell on Windows
- your Claude Code version (`claude --version`)
- what you expected and what you saw, ideally as a screenshot or copied text
- the payload, if you can share it. To capture it, set `statusLine.command` to `tee /tmp/sl.json` for one render, then remove names, paths and session ids from the file.

## Licence

By contributing, you agree that your contribution is licensed under the [MIT licence](LICENSE), like the rest of the project.
