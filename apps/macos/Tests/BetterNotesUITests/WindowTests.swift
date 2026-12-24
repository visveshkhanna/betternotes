import AppKit
import Testing
@testable import BetterNotesCore
@testable import BetterNotesUI

/// Drives the real window against a temporary notes folder.
@MainActor
@Suite(.serialized) final class WindowTests {
    let root: URL
    let window: MainWindowController
    var editor: EditorViewController { window.editor }
    var store: NoteStore { window.library.store }

    init() throws {
        _ = NSApplication.shared
        root = FileManager.default.temporaryDirectory.appending(path: "bn-ui-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        window = MainWindowController(
            library: LibraryModel(folder: NotesFolder(url: root, createIfMissing: false),
                indexFile: root.appendingPathExtension("sqlite")), remembersLayout: false)
        window.window?.layoutIfNeeded()
    }

    deinit {
        chmod(root.path, 0o755)
        try? FileManager.default.removeItem(at: root)
        for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: root.path + ".sqlite" + suffix) }
    }

    func write(_ text: String, to name: String) throws {
        let url = root.appending(path: name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    func text(_ name: String) throws -> String {
        NoteDocument(text: try String(contentsOf: root.appending(path: name), encoding: .utf8)).body
    }

    var fileNames: Set<String> {
        Set((FileManager.default.enumerator(atPath: root.path)?.allObjects as? [String] ?? []).filter { $0.hasSuffix(".md") })
    }

    func type(_ text: String) {
        editor.textView.insertText(text, replacementRange: editor.textView.selectedRange())
    }

    /// Clicks an item in the sidebar.
    func choose(_ item: SidebarItem) {
        let outline = window.sidebar.outline
        let before = window.sidebar.selection
        guard window.sidebar.select(item) else { Issue.record("No \(item) in the sidebar"); return }
        let row = outline.selectedRow
        window.sidebar.select(before)
        outline.selectRowIndexes([row], byExtendingSelection: false)
    }

    func notebook(_ path: String) -> NotebookPath { NotebookPath(components: path.split(separator: "/").map(String.init))! }

    func setTitle(_ title: String) {
        editor.focusTitle()
        editor.titleField.currentEditor()?.insertText(title)
        #expect(editor.control(editor.titleField, textView: editor.textView, doCommandBy: #selector(NSResponder.insertNewline(_:))))
    }

    /// Waits for something the app does by itself, such as noticing a changed file.
    func eventually(_ condition: () throws -> Bool) async -> Bool {
        for _ in 0..<250 {
            if (try? condition()) == true { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return false
    }

    @Test func listsNotesAndOpensTheFirst() async throws {
        try write("plain", to: "Work/a.md")
        try write("---\npinned: true\n---\n\nimportant", to: "b.md")
        try write("old", to: ".trash/c.md")
        await window.library.refresh()
        #expect(window.list.notes.map(\.title) == ["b", "a"])
        #expect(editor.textView.string == "important")

        choose(.notebook(NotebookPath(components: ["Work"])!))
        #expect(window.sidebar.selection == .notebook(NotebookPath(components: ["Work"])!))
        #expect(editor.textView.string == "plain")

        choose(.trash)
        #expect(editor.textView.string == "old")
        #expect(!editor.textView.isEditable)
    }

    @Test func writesANewNote() async throws {
        try write("x", to: "Work/a.md")
        await window.library.refresh()
        choose(.notebook(NotebookPath(components: ["Work"])!))

        window.newNote(nil)
        setTitle("Trip: Kyoto")
        #expect(window.window?.firstResponder === editor.textView)
        type("Pack light")
        window.start()

        // Saved by the timer, without being asked.
        #expect(await eventually { try text("Work/Trip- Kyoto.md") == "Pack light" })
        #expect(await eventually { window.list.notes.first?.preview == "Pack light" })
        #expect(window.list.notes.first?.title == "Trip: Kyoto")
        #expect(window.list.table.selectedRow == 0)
        #expect(fileNames == ["Work/a.md", "Work/Trip- Kyoto.md"])
    }

    @Test func switchingNotesSavesFirst() async throws {
        try write("one", to: "a.md")
        try write("two", to: "b.md")
        await window.library.refresh()
        let first = try #require(window.selected)
        type("edited ")
        window.list.table.selectRowIndexes([1], byExtendingSelection: false)
        #expect(window.selected != first)
        #expect(try text(first.fileName).hasPrefix("edited "))
    }

    @Test func showsAnOutsideChangeAndKeepsTheCursor() async throws {
        try write("line one\nline two", to: "a.md")
        window.start()
        #expect(await eventually { window.selected != nil })
        editor.textView.setSelectedRange(NSRange(location: 12, length: 0))
        try write("line one\nline two\nadded by an agent", to: "a.md")
        #expect(await eventually { editor.textView.string.hasSuffix("added by an agent") })
        #expect(editor.textView.selectedRange().location == 12)
        #expect(editor.session?.state == .clean)
        #expect(editor.banner.text == nil)
    }

    func startConflict() async throws {
        try write("start", to: "a.md")
        await window.library.refresh()
        type("mine ")
        try write("theirs", to: "a.md")
        await window.library.refresh()
        #expect(editor.banner.text?.contains("Another program changed this note") == true)
        #expect(editor.textView.string == "mine start")
        #expect(try text("a.md") == "theirs")
    }

    @Test func conflictKeepMine() async throws {
        try await startConflict()
        editor.banner.press("Keep Mine")
        #expect(try text("a.md") == "mine start")
        #expect(editor.banner.text == nil)
    }

    @Test func conflictUseTheOtherVersion() async throws {
        try await startConflict()
        editor.banner.press("Use the Other Version")
        #expect(editor.textView.string == "theirs")
        #expect(fileNames == ["a.md"])
        #expect(editor.banner.text == nil)
    }

    @Test func conflictKeepBoth() async throws {
        try await startConflict()
        editor.banner.press("Keep Both")
        #expect(try text("a.md") == "theirs")
        #expect(try text("a (my copy).md") == "mine start")
        #expect(editor.textView.string == "theirs")
    }

    @Test func leavingDuringAConflictKeepsBoth() async throws {
        try await startConflict()
        #expect(editor.prepareToLeave())
        #expect(try text("a.md") == "theirs")
        #expect(try text("a (my copy).md") == "mine start")
    }

    @Test func aNoteDeletedElsewhereCanBeSavedAgain() async throws {
        try write("start", to: "a.md")
        await window.library.refresh()
        type("mine ")
        try FileManager.default.removeItem(at: root.appending(path: "a.md"))
        await window.library.refresh()
        #expect(editor.banner.text?.contains("deleted") == true)
        editor.banner.press("Save It Again")
        #expect(try text("a.md") == "mine start")
        #expect(editor.banner.text == nil)
    }

    @Test func followsANoteRenamedElsewhere() async throws {
        try write("start", to: "a.md")
        await window.library.refresh()
        type("mine ")
        try FileManager.default.createDirectory(at: root.appending(path: "Work"), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: root.appending(path: "a.md"), to: root.appending(path: "Work/b.md"))
        await window.library.refresh()
        #expect(window.selected == NotePath("Work/b.md"))
        #expect(editor.titleField.stringValue == "b")
        editor.save()
        #expect(try text("Work/b.md") == "mine start")
        #expect(fileNames == ["Work/b.md"])
    }

    @Test func trashesAndRestores() async throws {
        try write("one", to: "Work/a.md")
        try write("two", to: "b.md")
        await window.library.refresh()
        window.list.table.selectRowIndexes(
            [try #require(window.list.notes.firstIndex { $0.title == "a" })], byExtendingSelection: false)
        window.trashNote(nil)
        #expect(fileNames == [".trash/Work/a.md", "b.md"])
        #expect(window.selected == NotePath("b.md"))

        await window.library.refresh()
        choose(.trash)
        #expect(editor.banner.text == "This note is in the trash.")
        window.restoreNote(nil)
        #expect(fileNames == ["Work/a.md", "b.md"])
    }

    @Test func aFailedSaveKeepsTheTextAndStaysOnTheNote() async throws {
        try write("one", to: "a.md")
        try write("two", to: "b.md")
        await window.library.refresh()
        let first = try #require(window.selected)
        type("precious ")
        chmod(root.path, 0o555)
        window.list.table.selectRowIndexes([1], byExtendingSelection: false)
        #expect(window.selected == first)
        #expect(window.list.table.selectedRow == 0)
        #expect(editor.textView.string.hasPrefix("precious "))
        #expect(editor.banner.text?.contains("Couldn't save") == true)

        chmod(root.path, 0o755)
        editor.banner.press("Try Again")
        #expect(try text(first.fileName).hasPrefix("precious "))
        #expect(editor.banner.text == nil)
    }

    @Test func anUnreachableFolderKeepsTheListAndSaysSo() async throws {
        try write("one", to: "a.md")
        await window.library.refresh()
        let away = root.path + "-away"
        try FileManager.default.moveItem(atPath: root.path, toPath: away)
        defer { try? FileManager.default.moveItem(atPath: away, toPath: root.path) }
        await window.library.refresh()
        #expect(window.library.problem?.contains("Can't read the notes folder") == true)
        #expect(window.list.notes.count == 1)
    }

    func search(_ text: String) {
        window.list.searchField.stringValue = text
        window.list.searchField.sendAction(window.list.searchField.action, to: window.list.searchField.target)
    }

    @Test func searchesAsYouType() async throws {
        try write("Trains to Kyoto leave hourly", to: "Travel/Trip.md")
        try write("Nothing here", to: "Other.md")
        try write("---\ntags: [kyoto]\n---\n\nTagged", to: "Work/Tagged.md")
        await window.library.refresh()
        choose(.notebook(NotebookPath(components: ["Travel"])!))

        search("kyo")
        #expect(await eventually { Set(window.list.notes.map(\.title)) == ["Trip", "Tagged"] })
        #expect(window.sidebar.outline.selectedRow == -1)

        let row = try #require(window.list.notes.firstIndex { $0.title == "Trip" })
        let cell = window.list.tableView(window.list.table, viewFor: nil, row: row)
        let texts = cell?.subviews.compactMap { ($0 as? NSTextField)?.stringValue } ?? []
        #expect(texts.contains("Trains to Kyoto leave hourly"))

        // This note is already open, so choosing it doesn't change the selection.
        #expect(window.list.table.selectedRow == row)
        window.list.table.sendAction(window.list.table.action, to: window.list.table.target)
        #expect((editor.textView.string as NSString).substring(with: editor.textView.selectedRange()) == "Kyo")

        search("nothing-matches-this")
        #expect(await eventually { window.list.notes.isEmpty && !window.list.empty.isHidden })

        search("")
        #expect(window.sidebar.outline.selectedRow > 0)
        #expect(window.list.notes.count == 1)
    }

    @Test func aNewNoteCanBeFoundWithoutRestarting() async throws {
        window.start()
        window.newNote(nil)
        setTitle("Plan")
        type("zebra crossing")
        search("zebr")
        #expect(await eventually { window.list.notes.map(\.title) == ["Plan"] })
    }

    // MARK: Organising

    func raw(_ name: String) throws -> String { try String(contentsOf: root.appending(path: name), encoding: .utf8) }

    @Test func changesTagsStatusAndPin() async throws {
        try write("---\nauthor: me  # keep\n---\n\nbody", to: "a.md")
        try write("other", to: "b.md")
        await window.library.refresh()
        window.list.table.selectRowIndexes(
            [try #require(window.list.notes.firstIndex { $0.title == "a" })], byExtendingSelection: false)

        window.setStatus(try #require(editor.metadata.status.choices.items.first { $0.title == "On Hold" }))
        #expect(editor.metadata.status.text == "On Hold")
        editor.metadata.pin.performClick(nil)
        editor.metadata.tags.objectValue = ["#swift", "ideas", "swift", " "]
        editor.metadata.controlTextDidEndEditing(Notification(name: NSControl.textDidEndEditingNotification))
        #expect(try raw("a.md") == "---\nauthor: me  # keep\nstatus: onHold\npinned: true\ntags: [swift, ideas]\n---\n\nbody")

        await window.library.refresh()
        #expect(window.list.notes.first?.title == "a")
        choose(.tag("ideas"))
        #expect(window.list.notes.map(\.title) == ["a"])
        choose(.status(.onHold))
        #expect(window.list.notes.map(\.title) == ["a"])

        editor.metadata.tags.objectValue = [String]()
        editor.metadata.controlTextDidEndEditing(Notification(name: NSControl.textDidEndEditingNotification))
        await window.library.refresh()
        #expect(window.library.snapshot.tags.isEmpty)
        #expect(try raw("a.md") == "---\nauthor: me  # keep\nstatus: onHold\npinned: true\n---\n\nbody")
    }

    @Test func aNewNoteTakesTheTagBeingLookedAt() async throws {
        try write("---\ntags: [travel]\n---\n\nx", to: "a.md")
        await window.library.refresh()
        choose(.tag("travel"))
        window.newNote(nil)
        #expect(editor.session?.header.tags == ["travel"])
        await window.library.refresh()
        #expect(window.list.notes.count == 2)
    }

    @Test func movesTheOpenNoteWithUnsavedText() async throws {
        try write("body", to: "Plan.md")
        try write("already here", to: "Work/Plan.md")
        await window.library.refresh()
        choose(.allNotes)
        window.list.table.selectRowIndexes(
            [try #require(window.list.notes.firstIndex { $0.path == NotePath("Plan.md") })], byExtendingSelection: false)
        type("unsaved ")
        window.drop([.note(NotePath("Plan.md")!)], on: .notebook(notebook("Work")))
        #expect(window.selected == NotePath("Work/Plan 2.md"))
        #expect(editor.titleField.stringValue == "Plan")
        #expect(try text("Work/Plan 2.md") == "unsaved body")
        #expect(try text("Work/Plan.md") == "already here")
        type("more ")
        editor.save()
        #expect(editor.banner.text == nil)
        #expect(fileNames == ["Work/Plan.md", "Work/Plan 2.md"])
    }

    @Test func renamesANotebookAroundTheOpenNote() async throws {
        try write("body", to: "Work/Apps/a.md")
        try write("x", to: "Home/b.md")
        await window.library.refresh()
        choose(.notebook(notebook("Work/Apps")))
        type("unsaved ")
        window.sidebar.onRename(notebook("Work"), "Office")
        #expect(window.selected == NotePath("Office/Apps/a.md"))
        #expect(try text("Office/Apps/a.md") == "unsaved body")
        await window.library.refresh()
        #expect(window.sidebar.selection == .notebook(notebook("Office/Apps")))
        #expect(window.list.notes.map(\.title) == ["a"])
        #expect(editor.banner.text == nil)

        // Taken names are refused and nothing moves.
        #expect(throws: NoteStoreError.nameTaken("Home")) { try store.renameNotebook(notebook("Office"), to: "Home") }
        #expect(fileNames == ["Office/Apps/a.md", "Home/b.md"])
    }

    @Test func movesAndTrashesNotebooks() async throws {
        try write("body", to: "Work/a.md")
        try write("image", to: "Work/picture.png")
        try write("x", to: "Home/b.md")
        await window.library.refresh()
        choose(.notebook(notebook("Work")))
        window.drop([.notebook(notebook("Work"))], on: .notebook(notebook("Home")))
        #expect(fileNames == ["Home/Work/a.md", "Home/b.md"])
        #expect(throws: NoteStoreError.self) { try store.moveNotebook(notebook("Home"), to: notebook("Home/Work")) }
        await window.library.refresh()
        window.trash(notebook("Home/Work"))
        #expect(window.selected == nil)
        #expect(fileNames == [".trash/Home/Work/a.md", "Home/b.md"])
        #expect(FileManager.default.fileExists(atPath: root.path + "/.trash/Home/Work/picture.png"))
        await window.library.refresh()
        #expect(window.sidebar.selection == .allNotes)
        #expect(try store.restore(NotePath(area: .trash, "Home/Work/a.md")!) == NotePath("Home/Work/a.md"))
    }

    @Test func createsANotebookAndStartsNamingIt() async throws {
        window.window?.orderFront(nil)
        await window.library.refresh()
        window.newNotebook(nil)
        #expect(await eventually { (window.window?.firstResponder as? NSTextView)?.string == "New Notebook" })
        (window.window?.firstResponder as? NSTextView)?.insertText("Recipes", replacementRange: NSRange(location: 0, length: 12))
        window.window?.makeFirstResponder(nil)
        #expect(FileManager.default.fileExists(atPath: root.path + "/Recipes"))
        #expect(await eventually { window.library.snapshot.notebooks == [notebook("Recipes")] })
        #expect(await eventually { window.sidebar.select(.notebook(notebook("Recipes"))) })
        window.window?.orderOut(nil)
    }

    @Test func theMoveMenuListsNotebooks() async throws {
        try write("x", to: "Work/Apps/a.md")
        await window.library.refresh()
        let menu = NSMenu()
        window.menuNeedsUpdate(menu)
        #expect(menu.items.map(\.title) == ["No Notebook", "", "Work", "Apps"])
        #expect(menu.items.map(\.state) == [.off, .off, .off, .on])
    }

    // MARK: Preview

    @Test func previewFollowsTheNoteAndTicksTasks() async throws {
        try write("# Hello\n\n- [ ] one\n\n```\n- [ ] code\n```\n\n> - [ ] two", to: "a.md")
        await window.library.refresh()
        #expect(editor.preview == nil)
        window.toggleSideBySide(nil)
        let preview = try #require(editor.preview)
        #expect(await eventually { preview.textView.string.contains("Hello") })

        // The second task, past the one that is only code.
        preview.onTask(1)
        #expect(editor.textView.string.hasSuffix("> - [x] two"))
        #expect(await eventually { preview.textView.string.contains("☑") })

        type("typed ")
        #expect(await eventually { preview.textView.string.contains("typed ") })

        window.togglePreview(nil)
        #expect(editor.mode == .preview)
        try write("two", to: "a.md")
        await window.library.refresh()
        window.togglePreview(nil)
        #expect(editor.mode == .edit)
        #expect(editor.preview == nil)
    }

    @Test func switchingNotesNeverShowsTheOldPreview() async throws {
        try write("first note", to: "a.md")
        try write("second note", to: "b.md")
        await window.library.refresh()
        window.togglePreview(nil)
        for path in ["a.md", "b.md", "a.md", "b.md"] { editor.open(NotePath(path)!) }
        #expect(await eventually { editor.preview?.textView.string == "second note\n" })
        try await Task.sleep(for: .milliseconds(100))
        #expect(editor.preview?.textView.string == "second note\n")
    }

    // MARK: Getting around

    func select(_ titles: String...) {
        let rows = titles.compactMap { title in window.list.notes.firstIndex { $0.title == title } }
        #expect(rows.count == titles.count)
        window.list.table.selectRowIndexes(IndexSet(rows), byExtendingSelection: false)
    }

    /// Opens Quick Open, types, and presses Return on the first result.
    func quickly(_ typed: String, expecting title: String) throws {
        window.quickOpen(nil)
        let panel = try #require(window.quickOpenPanel)
        panel.field.stringValue = typed
        panel.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        #expect(panel.results.first?.title.text == title)
        #expect(panel.control(panel.field, textView: editor.textView, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        #expect(window.quickOpenPanel == nil)
    }

    @Test func goesBackAndForward() async throws {
        for name in ["a", "b", "c"] { try write(name, to: "Work/\(name).md") }
        await window.library.refresh()
        for name in ["a", "b", "c"] { select(name) }
        window.goBack(nil)
        #expect(window.selected == NotePath("Work/b.md"))
        #expect(window.list.table.selectedRow == window.list.notes.firstIndex { $0.title == "b" })

        // Renamed and deleted notes don't break the trail.
        setTitle("b2")
        _ = try store.moveToTrash(NotePath("Work/a.md")!)
        await window.library.refresh()
        window.goForward(nil)
        #expect(window.selected == NotePath("Work/c.md"))
        window.goBack(nil)
        #expect(window.selected == NotePath("Work/b2.md"))
        window.sidebar.onRename(notebook("Work"), "Office")
        await window.library.refresh()
        window.goForward(nil)
        #expect(window.selected == NotePath("Office/c.md"))
        #expect(editor.textView.string == "c")
    }

    @Test func quickOpenGoesToNotesPlacesAndHeadings() async throws {
        try write("---\ntags: [travel]\n---\n\n# Trains\n\ntext\n\n# Hotels\n\nmore", to: "Trips/Kyoto in April.md")
        try write("x", to: "Work/Plan.md")
        await window.library.refresh()
        choose(.notebook(notebook("Work")))
        try quickly("kyo", expecting: "Kyoto in April")
        #expect(window.selected == NotePath("Trips/Kyoto in April.md"))
        #expect(window.sidebar.selection == .allNotes)

        try quickly("#hot", expecting: "Hotels")
        #expect((editor.textView.string as NSString).substring(from: editor.textView.selectedRange().location).hasPrefix("# Hotels"))

        try quickly("travel", expecting: "travel")
        #expect(window.sidebar.selection == .tag("travel"))
        try quickly("work", expecting: "Work")
        #expect(window.sidebar.selection == .notebook(notebook("Work")))
        #expect(window.selected == NotePath("Work/Plan.md"))

        // With nothing typed, Return goes to the note before this one.
        try quickly("", expecting: "Kyoto in April")
        #expect(window.selected == NotePath("Trips/Kyoto in April.md"))
    }

    @Test func quickOpenTakesNoMemoryOnceClosed() async throws {
        weak var panel: QuickOpenPanel?
        autoreleasepool {
            window.quickOpen(nil)
            panel = window.quickOpenPanel
            #expect(panel != nil)
            panel?.close()
        }
        #expect(await eventually { panel == nil })
    }

    @Test func quickOpenRunsCommandsAndSearches() async throws {
        let oldMenu = NSApp.mainMenu
        defer { NSApp.mainMenu = oldMenu }
        NSApp.mainMenu = makeMainMenu(moveMenu: window)
        try write("a zebra", to: "Plan.md")
        try write("x", to: "Work/a.md")
        await window.library.refresh()
        select("Plan")
        try quickly(">side by side", expecting: "Editor and Preview Side by Side")
        #expect(editor.mode == .both)
        try quickly(">move work", expecting: "Move to: Work")
        #expect(fileNames == ["Work/Plan.md", "Work/a.md"])
        try quickly(">status hold", expecting: "Status: On Hold")
        #expect(editor.session?.header.status == .onHold)

        try quickly("zebr", expecting: "Search all notes for “zebr”")
        #expect(await eventually { window.list.notes.map(\.title) == ["Plan"] })
        #expect(window.window?.title == "Search Results")
    }

    @Test func focusHidesTheSidePanesAndSearchBringsTheListBack() async throws {
        try write("x", to: "a.md")
        await window.library.refresh()
        let panes = try #require(window.contentViewController as? NSSplitViewController).splitViewItems
        window.toggleFocus(nil)
        #expect(panes.map(\.isCollapsed) == [true, true, false])
        window.searchNotes(nil)
        #expect(panes.map(\.isCollapsed) == [true, false, false])
        window.toggleFocus(nil)
        window.toggleFocus(nil)
        #expect(panes.map(\.isCollapsed) == [false, false, false])
    }

    // MARK: Order, counts and several notes

    @Test func sortsNotes() async throws {
        try write("---\ncreated: 2020-01-01T00:00:00Z\n---\n\nx", to: "Note 10.md")
        try write("---\ncreated: 2022-01-01T00:00:00Z\n---\n\nx", to: "Note 2.md")
        try write("---\ncreated: 2021-01-01T00:00:00Z\npinned: true\n---\n\nx", to: "Zoo.md")
        await window.library.refresh()
        func sort(_ order: ListOrder) -> [String] {
            let item = NSMenuItem()
            item.tag = order.rawValue
            window.sortNotes(item)
            return window.list.notes.map(\.title)
        }
        #expect(sort(.title) == ["Zoo", "Note 2", "Note 10"])
        // One new and one changed note find their places.
        try write("x", to: "Note 3.md")
        try write("---\npinned: true\n---\n\nx", to: "Note 10.md")
        await window.library.refresh()
        #expect(window.list.notes.map(\.title) == ["Note 10", "Zoo", "Note 2", "Note 3"])
        try FileManager.default.removeItem(at: root.appending(path: "Zoo.md"))
        await window.library.refresh()
        #expect(window.list.notes.map(\.title) == ["Note 10", "Note 2", "Note 3"])
        #expect(sort(.created) == ["Note 10", "Note 3", "Note 2"])
        #expect(sort(.edited).first == "Note 10")
    }

    @Test func saysWhatIsShown() async throws {
        try write("x", to: "Work/a.md")
        try write("x", to: "b.md")
        await window.library.refresh()
        #expect(window.window?.title == "All Notes")
        #expect(window.window?.subtitle == "2 notes")
        choose(.notebook(notebook("Work")))
        #expect(window.window?.title == "Work")
        #expect(window.window?.subtitle == "1 note")
        #expect(editor.metadata.notebook.text == "Work")
    }

    @Test func changesSeveralNotesAtOnce() async throws {
        try write("---\nauthor: me  # keep\ntags: [old]\n---\n\none", to: "a.md")
        try write("two", to: "b.md")
        try write("three", to: "Work/c.md")
        await window.library.refresh()
        select("a")
        type("unsaved ")
        select("a", "b")
        #expect(try text("a.md") == "unsaved one")
        #expect(window.selected == nil)
        #expect(editor.session == nil)
        #expect(!editor.several.isHidden)

        window.togglePin(nil)
        editor.several.tags.stringValue = "#old, new"
        editor.several.tags.sendAction(editor.several.tags.action, to: editor.several.tags.target)
        await window.library.refresh()
        #expect(try raw("a.md") == "---\nauthor: me  # keep\ntags: [old, new]\npinned: true\n---\n\nunsaved one")
        #expect(try raw("b.md").contains("tags: [old, new]"))
        #expect(window.list.table.selectedRowIndexes == [0, 1])

        window.drop([.note(NotePath("a.md")!), .note(NotePath("b.md")!)], on: .notebook(notebook("Work")))
        #expect(fileNames == ["Work/a.md", "Work/b.md", "Work/c.md"])
        await window.library.refresh()
        #expect(Set(window.several) == [NotePath("Work/a.md")!, NotePath("Work/b.md")!])

        window.trashNote(nil)
        #expect(fileNames == [".trash/Work/a.md", ".trash/Work/b.md", "Work/c.md"])
        #expect(window.selected == NotePath("Work/c.md"))
        #expect(window.several.isEmpty)
        #expect(editor.several.isHidden)

        await window.library.refresh()
        choose(.trash)
        window.list.table.selectAll(nil)
        window.restoreNote(nil)
        #expect(fileNames == ["Work/a.md", "Work/b.md", "Work/c.md"])
    }

    @Test func selectionSurvivesOthersDeletingNotes() async throws {
        for name in ["a", "b", "c"] { try write(name, to: "\(name).md") }
        await window.library.refresh()
        window.list.table.selectAll(nil)
        #expect(window.several.count == 3)
        try FileManager.default.removeItem(at: root.appending(path: "a.md"))
        await window.library.refresh()
        #expect(window.several.count == 2)
        try FileManager.default.removeItem(at: root.appending(path: "b.md"))
        await window.library.refresh()
        #expect(window.several.isEmpty)
        #expect(window.selected == NotePath("c.md"))
    }

    @Test func aFailedSaveKeepsTheNoteOpenWhenSelectingSeveral() async throws {
        try write("one", to: "a.md")
        try write("two", to: "b.md")
        await window.library.refresh()
        select("a")
        type("precious ")
        chmod(root.path, 0o555)
        select("a", "b")
        #expect(window.selected == NotePath("a.md"))
        #expect(window.several.isEmpty)
        #expect(window.list.table.selectedRowIndexes.count == 1)
        #expect(editor.textView.string == "precious one")
        chmod(root.path, 0o755)
    }

    @Test func duplicatesANote() async throws {
        try write("---\ntags: [x]\npinned: true\n---\n\nbody", to: "Work/Plan.md")
        await window.library.refresh()
        type("new ")
        window.duplicateNote(nil)
        #expect(window.selected == NotePath("Work/Plan copy.md"))
        #expect(editor.textView.string == "new body")
        #expect(editor.session?.header.tags == ["x"])
        #expect(editor.session?.header.pinned == false)
        #expect(try text("Work/Plan.md") == "new body")
    }

    @Test func statusesAreListedBeforeAnyNoteHasOne() async throws {
        try write("one", to: "a.md")
        try write("two", to: "b.md")
        await window.library.refresh()
        choose(.status(.active))
        #expect(window.list.empty.text == "No notes are active")
        #expect(!window.list.empty.isHidden)
        #expect(editor.session == nil)

        // Dragging notes onto a status or tag sets it and leaves them where they are.
        choose(.allNotes)
        select("a")
        type("unsaved ")
        window.drop([.note(NotePath("a.md")!), .note(NotePath("b.md")!)], on: .status(.active))
        #expect(try raw("a.md") == "---\nstatus: active\n---\n\nunsaved one")
        #expect(try raw("b.md") == "---\nstatus: active\n---\n\ntwo")
        await window.library.refresh()
        choose(.status(.active))
        #expect(window.list.notes.count == 2)
        #expect(window.list.empty.isHidden)
        #expect(editor.metadata.status.text == "Active")
    }

    @Test func searchingLeavesOutSelectedNotesThatArentShown() async throws {
        window.start()
        for name in ["zebra one", "zebra two", "apple"] { try write("text", to: "\(name).md") }
        await window.library.refresh()
        #expect(await eventually { window.list.notes.count == 3 })
        window.list.table.selectAll(nil)
        #expect(window.several.count == 3)
        search("zebra")
        #expect(await eventually { window.list.notes.count == 2 })
        #expect(window.several.count == 2)
        window.trashNote(nil)
        #expect(fileNames == [".trash/zebra one.md", ".trash/zebra two.md", "apple.md"])
    }

    @Test func aNoteThatWasJustCompletedStaysUntilAnotherIsOpened() async throws {
        try write("---\nstatus: active\n---\n\none", to: "a.md")
        try write("---\nstatus: active\n---\n\ntwo", to: "b.md")
        await window.library.refresh()
        choose(.status(.active))
        select("a")
        let row = window.list.table.selectedRow
        window.setStatus(try #require(editor.metadata.status.choices.items.first { $0.title == "Completed" }))
        await window.library.refresh()
        #expect(window.selected == NotePath("a.md"))
        #expect(window.list.notes.count == 2)
        #expect(window.list.table.selectedRow == row)
        #expect(window.window?.subtitle == "1 note")
        // Still there after typing and saving.
        type("more ")
        editor.save()
        await window.library.refresh()
        #expect(window.list.table.selectedRow == row)

        select("b")
        await window.library.refresh()
        #expect(window.list.notes.map(\.title) == ["b"])
        choose(.status(.completed))
        #expect(window.list.notes.map(\.title) == ["a"])
        choose(.status(.active))
        #expect(window.list.notes.map(\.title) == ["b"])
    }

    @Test func droppingSaysWhetherItWorked() async throws {
        try write("---\ntags: [x]\n---\n\none", to: "a.md")
        try write("two", to: "b.md")
        await window.library.refresh()
        let both = [DragItem.note(NotePath("a.md")!), .note(NotePath("b.md")!)]
        #expect(window.drop(both, on: .tag("x")))
        #expect(try raw("a.md") == "---\ntags: [x]\n---\n\none")
        #expect(try raw("b.md") == "---\ntags: [x]\n---\n\ntwo")

        select("a")
        type("precious ")
        chmod(root.path, 0o555)
        #expect(!window.drop(both, on: .status(.active)))
        #expect(!window.drop([both[0]], on: .status(.active)))
        #expect(editor.textView.string == "precious one")
        chmod(root.path, 0o755)
    }

    @Test func anEmptyStatusOffersToMakeANote() async throws {
        await window.library.refresh()
        choose(.status(.onHold))
        #expect(window.list.empty.button.title == "New On Hold Note")
        window.newNote(nil)
        #expect(editor.session?.header.status == .onHold)
        choose(.trash)
        #expect(window.list.empty.button.isHidden)
    }

    @Test func quickOpenGoesToAnUnusedStatus() async throws {
        try write("x", to: "a.md")
        await window.library.refresh()
        try quickly("dropped", expecting: "Dropped")
        #expect(window.sidebar.selection == .status(.dropped))
    }

    @Test func everythingFitsInTheSmallestWindow() async throws {
        try write("---\ntags: [one, two]\nstatus: completed\n---\n\nx", to: "A notebook with a long name/a.md")
        try write("x", to: "b.md")
        await window.library.refresh()
        let frame = try #require(window.window)
        frame.setContentSize(frame.minSize)
        frame.layoutIfNeeded()
        select("a")
        func check(_ views: [NSView]) {
            frame.layoutIfNeeded()
            let page = editor.view
            for view in views {
                let area = page.convert(view.bounds, from: view)
                #expect(area.minX >= 0 && area.maxX <= page.bounds.width && area.width > 20, "\(view.className) \(area)")
            }
        }
        #expect(editor.metadata.isNarrow)
        check([editor.metadata.notebook, editor.metadata.status, editor.metadata.pin, editor.metadata.tags])
        window.list.table.selectAll(nil)
        #expect(editor.several.isNarrow)
        check([editor.several.move, editor.several.tags, editor.several])
    }

    @Test func menuButtonsTellAccessibilityWhatIsChosen() async throws {
        try write("---\nstatus: active\n---\n\nx", to: "a.md")
        await window.library.refresh()
        let status = editor.metadata.status
        #expect(status.accessibilityRole() == .popUpButton)
        #expect(status.accessibilityLabel() == "Status")
        #expect(status.accessibilityValue() as? String == "Active")
    }

    @Test func aLongNotebookPathKeepsItsLastPartAndTheArrow() {
        let button = MenuButton(symbol: "folder", label: "Notebook")
        button.text = "Projects › BetterNotes"
        let full = button.intrinsicContentSize.width
        #expect(button.title.hasPrefix("Projects › BetterNotes"))

        button.maxTextWidth = 100
        #expect(button.title.hasPrefix("… › BetterNotes"))
        #expect(button.attributedTitle.containsAttachments)
        #expect(button.intrinsicContentSize.width < full)
        #expect(button.accessibilityValue() as? String == "Projects › BetterNotes")

        button.text = "A single notebook with a very long name"
        #expect(button.title.hasPrefix("A single"))
        #expect(button.title.contains("…"))
        #expect(button.attributedTitle.containsAttachments)
    }

    @Test func addingSampleNotesOpensTheWelcomeNote() async throws {
        try write("mine", to: "a.md")
        await window.library.refresh()
        window.addSampleNotes(nil)
        #expect(await eventually { editor.session?.path == SampleNotes.welcome })
        #expect(window.sidebar.selection == .notebook(SampleNotes.notebook))
        #expect(window.list.notes.first?.path == SampleNotes.welcome)
        #expect(try text("a.md") == "mine")
    }

    @Test func onlyANewFolderStartsWithSampleNotes() async throws {
        func open(_ folder: URL) async -> LibraryModel {
            let library = LibraryModel(
                folder: NotesFolder(url: folder, createIfMissing: true), indexFile: root.appendingPathExtension("sqlite"))
            library.start()
            _ = await eventually { library.hasScanned }
            return library
        }
        let folder = root.appending(path: "New")
        #expect(await open(folder).snapshot.library.contains { $0.path == SampleNotes.welcome })
        // Once they are removed, they stay removed.
        try FileManager.default.removeItem(at: folder.appending(path: "Samples"))
        #expect(await open(folder).snapshot.library.isEmpty)
    }
}
