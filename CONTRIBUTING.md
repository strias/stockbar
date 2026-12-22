# Contributing to VeoStocks

Thank you for your help. Bug reports, ideas and pull requests are all welcome.

## Report a bug

Open an [issue](https://github.com/strias/veostocks/issues). Give:

- The VeoStocks version (gear menu → About) and the macOS version.
- What you did, what you expected, and what happened.
- The ticker symbols, if the problem is with one stock. Remove anything personal from your config before you paste it.

A security problem goes by email, not to a public issue: see [SECURITY.md](SECURITY.md).

## Suggest a feature

Open an issue before you write a large change, so that we can agree on the design first. Small fixes can go straight to a pull request.

## Make a change

1. Fork the repository and make a branch.
2. Build and test as the [Develop](README.md#develop) section of the README shows. You need macOS 14 or later and Xcode.
3. Run `make check`. It must print `self-check ok`.
4. If the panel or the Settings window looks different, add a screenshot to the pull request.
5. If you change a feature or the config format, update the README in the same pull request.
6. Open a pull request with a short description of what changed and why.

## Rules of the project

- **One file, no dependencies.** All the code is in `veostocks.swift`. Do not add packages or frameworks outside the macOS SDK.
- **The YAML reader stays small.** It reads only the form in the README. Extend it only for a new setting.
- **Privacy.** The app sends only ticker symbols, and only to Yahoo Finance. One request a day to the GitHub releases of this project finds a newer version. No analytics, no accounts, no other servers.
- **Keep it simple.** A small change that does one thing is easier to review and merge.

Releases, signing and the web page are done by the maintainer; see [RELEASING.md](RELEASING.md).

## License

By contributing, you agree that your work is published under the [MIT license](LICENSE).
