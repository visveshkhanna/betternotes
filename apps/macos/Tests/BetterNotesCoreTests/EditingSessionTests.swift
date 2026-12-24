import Foundation
import Testing
@testable import BetterNotesCore

@Suite struct EditingSessionTests {
    let library: TemporaryLibrary
    var store: NoteStore { library.store }
    var session: EditingSession

    init() throws {
        library = try TemporaryLibrary()
        try library.write("---\ntags: [a]\n---\n\nstart", to: "a.md")
        session = EditingSession(path: note("a.md"), note: try library.store.read(note("a.md")))
    }

    @Test mutating func reloadsWhenNothingIsUnsaved() throws {
        try library.write("---\ntags: [b]\n---\n\ntheirs", to: "a.md")
        #expect(session.observed(store.diskState(of: session.path), body: "start") == .show(body: "theirs"))
        #expect(session.state == .clean)
        #expect(session.header.tags == ["b"])
    }

    @Test mutating func asksWhenBothSidesChanged() throws {
        session.edited()
        try library.write("theirs", to: "a.md")
        #expect(session.observed(store.diskState(of: session.path), body: "mine") == .none)
        guard case .conflicted(.changed(let theirs)) = session.state else { Issue.record("No conflict"); return }
        #expect(theirs.text == "theirs")

        session.keepMine()
        let text = session.text(body: "mine")
        session.finishedSave(try store.save(text, to: session.path, expecting: session.version.hash))
        #expect(session.state == .clean)
        #expect(try library.text("a.md") == "---\ntags: [a]\n---\n\nmine")
    }

    /// Choosing "keep mine" only covers the version the user was told about.
    @Test mutating func keepMineStillStopsForAnEvenNewerChange() throws {
        session.edited()
        try library.write("theirs", to: "a.md")
        _ = session.observed(store.diskState(of: session.path), body: "mine")
        try library.write("newer", to: "a.md")
        session.keepMine()
        let text = session.text(body: "mine")
        session.finishedSave(try store.save(text, to: session.path, expecting: session.version.hash))
        guard case .conflicted = session.state else { Issue.record("No conflict"); return }
        #expect(try library.text("a.md") == "newer")
    }

    @Test mutating func theAppsOwnSaveIsNotAnOutsideChange() throws {
        session.edited()
        let text = session.text(body: "mine")
        session.finishedSave(try store.save(text, to: session.path, expecting: session.version.hash))
        session.edited()
        #expect(session.observed(store.diskState(of: session.path), body: "mine, more") == .none)
        #expect(session.state == .edited)
    }

    @Test mutating func aDeletedNoteClosesOnlyIfNothingIsUnsaved() throws {
        var unsaved = session
        unsaved.edited()
        try FileManager.default.removeItem(at: store.url(for: session.path))
        #expect(session.observed(store.diskState(of: session.path), body: "start") == .close)
        #expect(unsaved.observed(store.diskState(of: unsaved.path), body: "mine") == .none)
        #expect(unsaved.state == .conflicted(.missing))
    }
}
