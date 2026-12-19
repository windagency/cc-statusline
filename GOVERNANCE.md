# Governance

[Back to README.md](README.md) • [MAINTAINERS.md](MAINTAINERS.md) • [CONTRIBUTING.md](CONTRIBUTING.md)

The maintainers listed in [MAINTAINERS.md](MAINTAINERS.md) decide what is merged and when. While there is one maintainer, that person has the final say.

## Day-to-day changes

Bug fixes, small features and documentation go through a normal pull request, as [CONTRIBUTING.md](CONTRIBUTING.md) describes. They need no proposal.

## When to discuss first

Open an issue and agree the direction before writing code when a change would:

- make a network call, or read or write anything beyond the session payload, the git status, its cache and the spend ledger
- add a dependency to the Go program, or a tool the bash script needs
- change how `settings.json` is written, backed up or restored
- change the commands, their output or an environment variable people rely on
- drop a supported platform, or retire the bash script
- be hard to undo once people have installed it

The maintainer decides when the discussion has settled. There is no vote.

## Becoming a maintainer

Merged pull requests in more than one area, reviews that help others, and good judgement about what needs discussing first. If you think you're there, say so on an issue. A maintainer who agrees adds you to [MAINTAINERS.md](MAINTAINERS.md) in a pull request.

## Code of conduct

Behaviour is covered separately, by [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md).
