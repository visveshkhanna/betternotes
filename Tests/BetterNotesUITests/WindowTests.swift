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

        window.sidebar.outline.selectRowIndexes([1], byExtendingSelection: false)
        #expect(window.sidebar.selection == .notebook(NotebookPath(components: ["Work"])!))
        #expect(editor.textView.string == "plain")

        window.sidebar.outline.selectRowIndexes([2], byExtendingSelection: false)
        #expect(editor.textView.string == "old")
        #expect(!editor.textView.isEditable)
    }

    @Test func writesANewNote() async throws {
        try write("x", to: "Work/a.md")
        await window.library.refresh()
        window.sidebar.outline.selectRowIndexes([1], byExtendingSelection: false)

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
        window.sidebar.outline.selectRowIndexes([window.sidebar.outline.numberOfRows - 1], byExtendingSelection: false)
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
        window.sidebar.outline.selectRowIndexes([1], byExtendingSelection: false)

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
        #expect(window.sidebar.outline.selectedRow == 1)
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
}
