# BetterNotes

A fast, light notes app for macOS. Notes are plain Markdown files in
`~/Documents/BetterNotes`, and folders are notebooks.

## Run it

```sh
scripts/build-app
open build/BetterNotes.app
```

It needs only the Xcode Command Line Tools. `scripts/install` puts the app in
/Applications.

To use another folder, open Settings (⌘,).

## Use it

- Press ⌘N for a new note and ⇧⌘F to search. Help (⌘?) lists the other shortcuts.
- Press ⌘P to go to any note, notebook or tag. Type `>` first to run a command, or `#`
  to go to a heading. ⌘[ and ⌘] go back and forward.
- ⌘-click or ⇧-click notes in the list to move, tag, pin or trash several at once.
- Narrow a search with `tag:travel`, `status:active`, `book:Work`, `title:plan` or
  `body:kyoto`. Use quotes for exact words and `-` to leave something out.
- Drag notes and notebooks onto the sidebar to move them.
- Click `[ ]` to tick a task, and ⌘-click a link to open it.

## Work on it

- `scripts/test` runs the tests. Don't use `swift test`: with only the Command Line
  Tools installed, it passes without running anything.
- `swift run -c release BetterNotesBench` measures scanning and search with 10,000 notes.
- [docs/plan.md](docs/plan.md) has the design, the reasons behind it and the milestones.
