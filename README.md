# BetterNotes

A fast, light notes app for macOS. Notes are plain Markdown files in
`~/Documents/BetterNotes`, and folders are notebooks.

## Run it

```sh
scripts/build-app
open build/BetterNotes.app
```

It needs only the Xcode Command Line Tools.

To use another folder, quit the app and run:

```sh
defaults write local.betternotes.app notesFolder ~/path/to/notes
```

## Work on it

- `scripts/test` runs the tests. Don't use `swift test`: with only the Command Line
  Tools installed, it passes without running anything.
- [docs/plan.md](docs/plan.md) has the design, the reasons behind it and the milestones.
