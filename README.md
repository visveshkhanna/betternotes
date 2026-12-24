<div align="center">

<img src="apps/docs/public/brand/logo.svg" width="80" height="80" alt="">

# BetterNotes

**Notes that stay out of your way.**

A small, fast notes app for the Mac. Every note is a plain Markdown file in a folder you own.

[![Release](https://img.shields.io/github/v/release/visveshkhanna/betternotes?color=b4541e&label=release)](https://github.com/visveshkhanna/betternotes/releases/latest)
[![CI](https://github.com/visveshkhanna/betternotes/actions/workflows/ci.yml/badge.svg)](https://github.com/visveshkhanna/betternotes/actions/workflows/ci.yml)
[![License](https://img.shields.io/badge/license-Apache--2.0-blue)](LICENSE)

**[Download](https://github.com/visveshkhanna/betternotes/releases/latest)** · [Website](https://betternotes.visvesh.dev) · [Docs](https://betternotes.visvesh.dev/docs) · [Changelog](CHANGELOG.md)

</div>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="apps/docs/public/screens/hero-dark.webp">
  <img alt="BetterNotes with its sidebar of notebooks, statuses and tags, a list of notes, and a note open in the editor" src="apps/docs/public/screens/hero-light.webp">
</picture>

## Why BetterNotes

- **Your notes are files.** A note is a `.md` file and a notebook is a folder. Edit them with any other app too: BetterNotes notices, and asks before anything you wrote would be replaced.
- **Everything is a keystroke away.** `⌘P` finds any note, notebook, tag, heading or command. `⇧⌘F` searches every word as you type.
- **You can see where things stand.** Give notes a status (Active, On Hold, Completed or Dropped), tags and pins, one at a time or many at once.
- **It is small.** A 1.6 MB download with no dependencies and no web view. With 10,000 notes, the list is on screen in about a quarter of a second.
- **It is private.** No account, no telemetry and no network requests.

## Install

Download the `.dmg` from the [latest release](https://github.com/visveshkhanna/betternotes/releases/latest) and drag BetterNotes to Applications. It needs macOS 15 or later, on Apple silicon or Intel.

It isn't signed with an Apple certificate, so macOS blocks it the first time. [Installation](https://betternotes.visvesh.dev/docs/installation) shows how to allow it.

## Build it

All you need is Swift 6.2, from Xcode 26 or its Command Line Tools.

```sh
scripts/build-app      # build/BetterNotes.app
scripts/test
scripts/install        # build it and put it in /Applications
```

[CONTRIBUTING.md](CONTRIBUTING.md) covers making a change, [AGENTS.md](AGENTS.md) the layout and the rules, and [docs/plan.md](docs/plan.md) the design and the reasons behind it.

## License

[Apache 2.0](LICENSE)
