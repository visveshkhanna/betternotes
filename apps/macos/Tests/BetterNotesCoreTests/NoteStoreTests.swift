import Foundation
import Testing
@testable import BetterNotesCore

@Suite struct NoteStoreTests {
    let library: TemporaryLibrary
    var store: NoteStore { library.store }

    init() throws { library = try TemporaryLibrary() }

    // MARK: Saving

    @Test func savesAndLeavesNothingBehind() throws {
        try library.write("one", to: "Work/Plan.md")
        let read = try store.read(note("Work/Plan.md"))
        let outcome = try store.save("two", to: note("Work/Plan.md"), expecting: read.version.hash)
        #expect(outcome == .saved(try store.read(note("Work/Plan.md")).version))
        #expect(try library.text("Work/Plan.md") == "two")
        #expect(try library.files() == ["Work/Plan.md"])
    }

    @Test func neverOverwritesAChangeMadeElsewhere() throws {
        try library.write("one", to: "a.md")
        let read = try store.read(note("a.md"))
        try library.write("theirs", to: "a.md")
        let outcome = try store.save("mine", to: note("a.md"), expecting: read.version.hash)
        #expect(outcome == .conflict(.changed(try store.read(note("a.md")))))
        #expect(try library.text("a.md") == "theirs")
        #expect(try library.files() == ["a.md"])
    }

    @Test(arguments: [true, false])
    func catchesAWriteDuringTheSave(replacesFile: Bool) throws {
        try library.write("one", to: "a.md")
        let read = try store.read(note("a.md"))
        let url = store.url(for: note("a.md"))
        let outcome = try store.save("mine", to: note("a.md"), expecting: read.version.hash) {
            try Data("theirs".utf8).write(to: url, options: replacesFile ? .atomic : [])
        }
        guard case .conflict(.changed(let theirs)) = outcome else {
            Issue.record("Expected a conflict, got \(outcome)")
            return
        }
        #expect(theirs.text == "theirs")
        #expect(try library.text("a.md") == "theirs")
        #expect(try library.files() == ["a.md"])
    }

    @Test func reportsANoteDeletedBeforeOrDuringTheSave() throws {
        try library.write("one", to: "a.md")
        let read = try store.read(note("a.md"))
        let url = store.url(for: note("a.md"))
        let during = try store.save("mine", to: note("a.md"), expecting: read.version.hash) {
            try FileManager.default.removeItem(at: url)
        }
        #expect(during == .conflict(.missing))
        #expect(try store.save("mine", to: note("a.md"), expecting: read.version.hash) == .conflict(.missing))
        #expect(try library.files() == [])
    }

    @Test func sameEditFromTwoPlacesIsNotAConflict() throws {
        try library.write("one", to: "a.md")
        let read = try store.read(note("a.md"))
        try library.write("same", to: "a.md")
        let outcome = try store.save("same", to: note("a.md"), expecting: read.version.hash)
        #expect(outcome == .saved(try store.read(note("a.md")).version))
    }

    /// Many writers add a line each, retrying on conflict. Every line must survive.
    @Test func manyWritersLoseNothing() async throws {
        try library.write("", to: "a.md")
        let store = store
        try await withThrowingTaskGroup(of: Void.self) { group in
            for writer in 0..<6 {
                group.addTask {
                    for line in 0..<15 {
                        while true {
                            let read: LoadedNote
                            do { read = try store.read(note("a.md")) }
                            catch NoteStoreError.missing { continue }
                            let text = read.text + "\(writer)-\(line)\n"
                            if case .saved = try store.save(text, to: note("a.md"), expecting: read.version.hash) { break }
                        }
                    }
                }
            }
            try await group.waitForAll()
        }
        let lines = try library.text("a.md").split(separator: "\n")
        #expect(lines.count == 90)
        #expect(Set(lines).count == 90)
        #expect(try library.files() == ["a.md"])
    }

    @Test func savingKeepsPermissionsCreationDateAndLinks() throws {
        try library.write("one", to: "real.md")
        let manager = FileManager.default
        let real = store.url(for: note("real.md")).path
        let created = Date(timeIntervalSince1970: 1_000_000_000)
        try manager.setAttributes([.posixPermissions: 0o600, .creationDate: created], ofItemAtPath: real)
        try manager.createSymbolicLink(atPath: store.root.path + "/link.md", withDestinationPath: "real.md")

        let read = try store.read(note("link.md"))
        _ = try store.save("two", to: note("link.md"), expecting: read.version.hash)

        #expect(try library.text("real.md") == "two")
        #expect(try manager.destinationOfSymbolicLink(atPath: store.root.path + "/link.md") == "real.md")
        let attributes = try manager.attributesOfItem(atPath: real)
        #expect(attributes[.posixPermissions] as? Int == 0o600)
        #expect(attributes[.creationDate] as? Date == created)
    }

    @Test func refusesFilesThatAreNotText() throws {
        try Data([0xFF, 0xFE, 0x00]).write(to: store.root.appending(path: "a.md"))
        #expect(throws: NoteStoreError.notText) { try store.read(note("a.md")) }
    }

    // MARK: Creating and renaming

    @Test func newNotesNeverReplaceExistingOnes() throws {
        let first = try store.create(title: "Untitled", in: .root)
        let second = try store.create(title: "Untitled", in: .root)
        #expect(first.fileName == "Untitled.md")
        #expect(second.fileName == "Untitled 2.md")
    }

    @Test(arguments: [
        ("a/b: c", "a-b- c.md"), (".hidden", "hidden.md"), ("///", "---.md"), ("...", "Untitled.md"),
        (String(repeating: "é", count: 300), String(repeating: "é", count: 100) + ".md"),
    ])
    func titlesThatCannotBeFileNamesAreKept(title: String, fileName: String) throws {
        let path = try store.create(title: title, in: .root)
        #expect(path.fileName == fileName)
        #expect(NoteDocument(text: try store.read(path).text).header.title == title)
    }

    @Test func renameMovesTheFile() throws {
        try library.write("body", to: "Work/Old.md")
        let path = try store.rename(note("Work/Old.md"), to: "New")
        #expect(path == note("Work/New.md"))
        #expect(try library.files() == ["Work/New.md"])
        #expect(try library.text("Work/New.md") == "body")
    }

    @Test func renameToATakenNameKeepsBothNotes() throws {
        try library.write("first", to: "Plan.md")
        try library.write("second", to: "Other.md")
        let path = try store.rename(note("Other.md"), to: "Plan")
        #expect(path == note("Plan 2.md"))
        #expect(try library.text("Plan.md") == "first")
        #expect(NoteDocument(text: try store.read(path).text).header.title == "Plan")
        // Saving the same title again changes nothing.
        #expect(try store.rename(path, to: "Plan") == path)
    }

    @Test func renameCanChangeOnlyCapitals() throws {
        try library.write("body", to: "plan.md")
        #expect(try store.rename(note("plan.md"), to: "Plan") == note("Plan.md"))
        #expect(try library.files() == ["Plan.md"])
    }

    // MARK: Trash

    @Test func trashKeepsTheNotebookAndRestoresToIt() throws {
        try library.write("body", to: "Work/Deep/Plan.md")
        let trashed = try store.moveToTrash(note("Work/Deep/Plan.md"))
        #expect(trashed == note("Work/Deep/Plan.md", in: .trash))
        #expect(try library.files() == [".trash/Work/Deep/Plan.md"])
        try library.write("newer", to: "Work/Deep/Plan.md")
        #expect(try store.restore(trashed) == note("Work/Deep/Plan 2.md"))
        #expect(try library.text("Work/Deep/Plan.md") == "newer")
        #expect(try library.text("Work/Deep/Plan 2.md") == "body")
    }

    @Test func pathsCannotLeaveTheFolder() {
        #expect(NotePath("../a.md") == nil)
        #expect(NotePath("a/../../b.md") == nil)
        #expect(NotePath("/etc/a.md") == nil)
        #expect(NotePath(".trash/a.md") == nil)
        #expect(NotePath("a.txt") == nil)
    }

    @Test func changesOnlyTheHeaderOfAClosedNote() throws {
        try library.write("---\nauthor: me  # keep\n---\n\nbody\r\n", to: "a.md")
        try library.store.changeHeader(of: note("a.md")) { $0.pinned = true }
        #expect(try library.text("a.md") == "---\nauthor: me  # keep\npinned: true\n---\n\nbody\r\n")
        #expect(throws: NoteStoreError.missing) { try library.store.changeHeader(of: note("no.md")) { $0.pinned = true } }
    }

    // MARK: Sample notes

    @Test func sampleNotesNeverReplaceAFile() throws {
        try library.write("mine", to: "Samples/Reading list.md")
        try library.write("also mine", to: "Samples/Work/Own.md")
        try store.addSampleNotes()
        #expect(try library.text("Samples/Reading list.md") == "mine")
        #expect(try library.text("Samples/Work/Own.md") == "also mine")
        let files = try library.files()
        #expect(files.count == SampleNotes.all.count + 1)

        // A second time changes nothing.
        let welcome = try library.text("Samples/Welcome to BetterNotes.md")
        try store.addSampleNotes(now: .distantFuture)
        #expect(try library.files() == files)
        #expect(try library.text("Samples/Welcome to BetterNotes.md") == welcome)
    }

    @Test func sampleNotesUseEveryStatus() {
        #expect(Set(SampleNotes.all.map(\.header.status)) == Set(NoteStatus.allCases))
        #expect(SampleNotes.all.first?.path == SampleNotes.welcome)
    }
}
