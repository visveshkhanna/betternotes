# BetterNotes: design and build plan

A native macOS notes app for one person. Notes are plain Markdown files.
Being fast and light on memory comes before everything else.

## Decisions

| Decision | Choice | Why |
| --- | --- | --- |
| Interface | AppKit, no SwiftUI | Three-pane test with 5,000 notes: AppKit 28 MB, 134 ms launch. SwiftUI 42 MB, 200 ms launch. |
| Editor | `NSTextView` on TextKit 2 | On a 2 MB note, 99% of keystrokes took under 6 ms. TextKit 1 took 16–25 ms. |
| Source of truth | `.md` files in a normal folder | Readable by any editor or agent, and easy to back up. |
| Search | SQLite FTS5, using the macOS copy | Nothing to install. The index can always be rebuilt from the files. |
| Preview | Foundation's Markdown parser, native text | A webview cost about 60 MB more in the earlier test. Load one only for Mermaid or KaTeX. |
| Dependencies | None | Everything so far ships with macOS. |
| Build | Swift package and a small bundling script | Works with the Command Line Tools; full Xcode isn't needed. |

The measurements come from small throwaway tests on an M4 Pro. They were good
enough to choose between options. They are not promises about the finished app.

While scrolling, macOS briefly adds about 110 MB of graphics buffers and frees
them within seconds. So measure memory both during use and after a pause.

## How notes are stored

- Default folder: `~/Documents/BetterNotes`. It can be changed.
- A folder is a notebook. Folders can nest.
- A note is identified by its path inside the notes folder.
- The file name is the title. If a title can't be a file name (it contains `/`,
  or the name is taken), the exact title goes in the front matter.
- Files without front matter are valid notes.

```markdown
---
created: 2026-12-24T10:00:00Z
tags: [swift, ideas]
status: active
pinned: true
---

The note itself.
```

- Statuses: `none`, `active`, `onHold`, `completed`, `dropped`. `none` isn't written.
- The updated time is the file's modification time.
- Changing one field leaves every other header line as it was, including fields
  the app doesn't know.
- Deleted notes move to `.trash/` in the notes folder and keep their relative path.
  Emptying the trash moves them to the macOS Trash; the app never erases a file.
- Hidden files and folders are ignored.

## Never lose an edit

Three things can write to a note: this app, an agent, and any other program.

1. Opening a note records a hash of its contents.
2. A save compares that hash with the file. If they differ, it stops.
3. The new text goes to a temporary file, which is swapped with the note in one
   atomic step. The app then hashes what it swapped out. If another program wrote
   in that instant, the swap is reversed and reported as a conflict.
4. Writers built on this app's storage code take turns using a lock on the notes
   folder. Without it, a reversed swap could briefly show other writers the wrong text.
5. The app watches the folder. If a note changes while there are no unsaved edits,
   it reloads. If there are unsaved edits, the app asks: keep mine, use the file's
   version, or keep both.
6. Leaving the note or quitting during a conflict keeps both.

The MCP server will use the same storage code, so it follows the same rules.

## Code layout

The app is in `apps/macos`, and the website in `apps/docs`.

| Part | Owns |
| --- | --- |
| `BetterNotesCore` | Files, front matter, scanning, editing state, later the index and search |
| `BetterNotesUI` | Windows and views. Talks to files only through Core |
| `BetterNotes` | The app's entry point |
| `betternotes-mcp` (later) | Agent access, built on Core, works with the app closed |

The index holds the words in each note. Tags, status, notebook and title are filtered in
memory, so they never lag behind the files. The index lives in
`~/Library/Caches/dev.visvesh.betternotes`.

The files own all note data. The index and the in-memory list are copies that can
be thrown away.

## Milestones

Each one ends with something that can be run and checked. Each is built on its own
git branch and merged once it has been tried.

### 1. Write and keep notes
Browse nested notebooks, create, edit, rename, move to trash and restore. Autosave,
folder watching and conflict handling.
**Done when:** tests cover saving, conflicts, renames and trash; a change made by
another program shows up; the bundled app opens and runs.

Result, measured on an M4 Pro with 10,000 notes (39 MB): the window opens in about
0.2 s and the list fills about 0.4 s later. Memory is 45 MB, or 24 MB with a handful of
notes. A save takes about 1 ms. Refreshing the list afterwards holds up the interface
for about 16 ms, which milestone 2 fixed.

### 2. Instant search
The SQLite index, search as you type, and `book:`, `tag:`, `status:`, `title:`,
`body:` filters. The list loads from the index at launch.
**Done when:** with 10,000 notes, search takes under 50 ms and a normal launch under
0.5 s; deleting the index and reopening gives the same results.

Result with 10,000 notes: the slowest search took 28 ms. The list loads from the index
in 17 ms, against 280 ms from the files. After a save, updating the list and index takes
6 ms in the background and holds up the interface for 0.6 ms. The first launch builds the
28 MB index in about 1 s without blocking the app. Repeat with
`swift run -c release BetterNotesBench`.

### 3. Organise
Edit tags, status and pinned. Create, rename, move and delete notebooks. Drag notes
between notebooks. Task progress in the list.
**Done when:** every change survives a restart and unknown header fields are untouched.

Result: done. Statuses and tags in use are also listed in the sidebar.

### 4. Markdown editor
Highlighting, list continuation, checkbox toggling, formatting shortcuts, find.
**Done when:** on a 2 MB note, 99% of keystrokes take under 16 ms, including
highlighting; long code blocks stay correct while editing.

Result on a 2 MB note: 99% of keystrokes took about 3 ms, and the slowest, which turned
the whole note into code, 10 ms. Paragraphs are styled only when they are drawn.

### 5. Preview
Headings, lists, tables, code, links and checkboxes, in native text.
**Done when:** a sample covering each feature renders correctly and preview memory is
released after closing it.

Result: done. Memory rose to 172 MB while flicking through 20 previews and fell to 65 MB
within 5 s of closing it. Rendering runs in the background: 19 ms for a 20 KB note, about
1 s for 2 MB. Images show as a text label until step 8.

### 6. Version 1
Settings, icon, install step, and speed and memory checks with 10,000 notes.

Result: the list is on screen about 0.25 s after launch, or about 1 s the very first time.
Memory is 43 MB at rest and 55–60 MB in use. Idle CPU is 0.1%. The app is 1.5 MB.

### Getting around (added after comparing with Inkdrop)
Inkdrop's public screenshots and docs were used for ideas about behaviour. Its look and
code weren't copied.

- Quick Open (⌘P) for notes, notebooks, tags, headings and every menu command.
- Back and forward through opened notes, and a focus mode that hides the side panes.
- Note counts in the sidebar, a heading and sort order for the list, and tags in its rows.
- The open note shows its notebook, which can be changed there.
- Move, tag, pin, set the status of, restore or trash several notes at once.

Result with 10,000 notes: Quick Open appears in about 50 ms and a typed letter takes up to
26 ms, including drawing. Sorting by title takes about 65 ms the first time. After that
only changed notes are placed again, so typing isn't held up.

### Polish (reviewed by a second model)
- All four statuses are always in the sidebar, so they can be found before any note has one.
- Notes can be dropped onto a status or tag, as well as a notebook. An empty status
  explains this and offers a new note with that status.
- The panes share one warm colour family. Small text has a contrast of at least 4.5 to 1.
- Everything fits in the smallest window: tags and buttons take a second row, and a long
  notebook path keeps its last part.
- Only visible notes stay selected. Before, a search could hide a selected note, and a
  command such as Move to Trash still changed it.
- A note stays listed after a change that takes it out of the list, such as completing it
  while looking at Active. It leaves when another note is opened.

Left for later: links between notes, which need to survive renames, and note templates.

### After version 1
7. MCP server for Claude Code and Codex: search, read, create, safe edits.
8. Images, Mermaid, math, links between notes and backlinks, templates, version history, maybe Vim keys.
9. Sync, then possibly phone access.

Not planned: accounts, billing, plugin marketplace, custom encryption.

## Known limits

- If the app crashes while a conflict is waiting for an answer, edits typed since the
  conflict appeared are lost.
- The app isn't signed with an Apple developer certificate. macOS may ask again for
  access to Documents after an update.
- If a notebook is trashed when the trash already has one of that name, it gets a number.
  Notes restored from it go back to a notebook with that numbered name.
- Folders that are links to other folders are ignored.
- Search splits text into words, so languages without spaces between words, such as
  Chinese, will need another index setting.
- A program that keeps a note open and writes to it slowly can still write after a
  save. The folder watcher then picks up that change.
