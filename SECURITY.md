# Security policy

[Back to README.md](README.md) • [MAINTAINERS.md](MAINTAINERS.md)

## Reporting a vulnerability

Report it privately on GitHub: the repository's **Security** tab, then **Report a vulnerability**. Include what an attacker could do, and the steps or payload to reproduce it.

Please don't open a public issue, pull request or discussion about it. You'll get a reply as soon as a maintainer has looked at it.

## Supported versions

Fixes go into `main`, and into the next pilot version. Only the latest pilot version is supported: pilot users get the fix by installing it, and people who build from source by rebuilding from `main`.

The bash script is deprecated but still gets security fixes until it is retired.

<details>
<summary>What's in scope</summary>

The statusline runs on every render of every Claude Code session, with the user's permissions. Relevant issues include:

- payload content that reaches the terminal unfiltered, such as escape sequences in a session name or path
- a payload that hangs the render or uses unbounded memory
- `install` or `uninstall` losing or corrupting `settings.json`, or writing outside the Claude config folder
- the git status cache being read or written through a link or a folder another user controls
- the spend ledger under `~/.claude/cc-statusline/spend` being read or written through a link or a folder another user controls, or a damaged ledger file breaking the render
- running `git` in a repository whose own configuration makes it run commands
- any network access, which the statusline should never make

</details>
