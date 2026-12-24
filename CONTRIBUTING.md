# Contributing to BetterNotes

Bug reports, docs fixes and code are all welcome. For anything larger than a small fix, open an issue first, so we can agree on the approach before you spend time on it.

Everyone taking part is expected to follow the [code of conduct](CODE_OF_CONDUCT.md). To report a security problem, follow the [security policy](SECURITY.md) instead of opening an issue.

## Setting up

You need macOS 15 or later and Swift 6.2, from Xcode 26 or its Command Line Tools (`xcode-select --install`). Nothing else has to be installed.

```sh
git clone https://github.com/<you>/betternotes && cd betternotes
scripts/build-app
open build/BetterNotes.app
```

The website in `apps/docs` also needs Node.js 24.

[AGENTS.md](AGENTS.md) describes the layout, the commands and the **product rules** every change keeps. [docs/plan.md](docs/plan.md) has the design and the reasons behind it.

## Making a change

1. Fork the repository and create a branch from `main`.
2. Make the change, with tests. Keep each commit to one logical change that builds and passes the tests on its own.
3. If users will notice it, add a line under `Unreleased` in [CHANGELOG.md](CHANGELOG.md) and update the docs in `apps/docs/content/docs`.
4. Run `scripts/test`, push, and open a pull request against `main`.

Commit subjects follow [Conventional Commits](https://www.conventionalcommits.org), in the imperative and under about 72 characters: `fix: keep the selection when a search is cleared`. The body says why.

## Releases

Maintainers release by pushing a version tag. The steps are in [AGENTS.md](AGENTS.md#versions-and-releases).
