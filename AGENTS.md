# Instructions for coding agents

Read [CONTRIBUTING.md](CONTRIBUTING.md) before changing anything. Its rules apply to agents as they do to people. The ones agents most often miss:

- **Run Go only in the container**, through `dev/run.sh`. Never install Go, modules or other tools on the host.
- **Test first.** Write the test, see it fail, then make it pass.
- **Change both versions together.** A change to what the statusline shows goes into `statusline.sh` and the Go program in the same pull request, and `tests/compare.sh` must report no difference. The bash script takes fixes only.
- **Keep bash 3.2 compatible** in every `.sh` file, and the Go program on the standard library only.
- **Never add a network call.**
- **Sanitise payloads** before adding them to `tests/fixtures/`.
- **Run the checks** listed in [CONTRIBUTING.md](CONTRIBUTING.md#check-before-you-push) before saying a change is done, and report any that fail.
- **Use British English** in documentation and comments, and American English in identifiers.
