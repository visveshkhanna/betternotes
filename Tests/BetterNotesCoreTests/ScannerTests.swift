import Foundation
import Testing
@testable import BetterNotesCore

@Suite struct ScannerTests {
    let library: TemporaryLibrary
    init() throws { library = try TemporaryLibrary() }

    @Test func findsNotesNotebooksAndTrash() async throws {
        try library.write("---\ntitle: Real title\ntags: [x]\npinned: true\n---\n\n# Heading\n\nText", to: "A/B/one.md")
        try library.write("two", to: "two.md")
        try library.write("gone", to: ".trash/A/old.md")
        try library.write("no", to: ".git/hidden.md")
        try library.write("no", to: "picture.png")
        try FileManager.default.createDirectory(
            at: library.store.root.appending(path: "Empty"), withIntermediateDirectories: true)

        let snapshot = try await NoteScanner(store: library.store, indexFile: library.indexFile).scan()
        #expect(Set(snapshot.notes.keys) == [note("A/B/one.md"), note("two.md"), note("A/old.md", in: .trash)])
        #expect(Set(snapshot.notebooks.map(\.relativePath)) == ["A", "A/B", "Empty"])
        let one = try #require(snapshot.notes[note("A/B/one.md")])
        #expect(one.title == "Real title")
        #expect(one.preview == "Heading Text")
        #expect(one.tags == ["x"])
        #expect(one.pinned)
    }

    @Test func noticesChangesOfTheSameSize() async throws {
        try library.write("aaa", to: "a.md")
        let scanner = NoteScanner(store: library.store, indexFile: library.indexFile)
        _ = try await scanner.scan()
        try library.write("bbb", to: "a.md")
        #expect(try await scanner.scan().notes[note("a.md")]?.preview == "bbb")
        try FileManager.default.removeItem(at: library.store.url(for: note("a.md")))
        #expect(try await scanner.scan().notes.isEmpty)
    }

    @Test func listsUnreadableFilesInsteadOfHidingThem() async throws {
        try Data([0xFF, 0xFE]).write(to: library.store.root.appending(path: "bad.md"))
        #expect(try await NoteScanner(store: library.store, indexFile: library.indexFile).scan().notes[note("bad.md")]?.title == "bad")
    }

    @Test func aMissingFolderIsAnErrorNotAnEmptyLibrary() async throws {
        let scanner = NoteScanner(
            store: NoteStore(root: library.store.root.appending(path: "nowhere")), indexFile: library.indexFile)
        await #expect(throws: NoteStoreError.self) { try await scanner.scan() }
    }

    @Test func countsTasksOutsideCodeBlocks() {
        let digest = BodyDigest("- [ ] a\n  * [x] b\n1. [X] c\r\n- [] no\n- [y] no\n```\n- [ ] code\n```\n+ [ ] d")
        #expect(digest.tasksTotal == 4)
        #expect(digest.tasksDone == 2)
        #expect(digest.preview.hasPrefix("a b"))
    }

    @Test func countsNotesInEachPlace() async throws {
        try library.write("---\ntags: [a, b]\nstatus: active\n---\n\nx", to: "Work/Apps/one.md")
        try library.write("---\ntags: [a]\n---\n\nx", to: "Work/two.md")
        try library.write("x", to: "three.md")
        try library.write("---\ntags: [a]\n---\n\nx", to: ".trash/four.md")
        let counts = try await NoteScanner(store: library.store, indexFile: library.indexFile).scan().counts
        #expect(counts.library == 3)
        #expect(counts.trash == 1)
        #expect(counts.notebooks == [NotebookPath(components: ["Work"])!: 2, NotebookPath(components: ["Work", "Apps"])!: 1])
        #expect(counts.tags == ["a": 2, "b": 1])
        #expect(counts.statuses == [.active: 1, .none: 2])
    }

    @Test func watcherReportsAChange() async throws {
        let (changes, continuation) = AsyncStream<Void>.makeStream()
        let watcher = try #require(FolderWatcher(folder: library.store.root) { _ in continuation.yield() })
        try library.write("new", to: "Sub/a.md")
        let noticed = await withTaskGroup(of: Bool.self) { group in
            group.addTask { for await _ in changes { return true }; return false }
            group.addTask { try? await Task.sleep(for: .seconds(5)); return false }
            defer { group.cancelAll() }
            return await group.next()!
        }
        #expect(noticed)
        withExtendedLifetime(watcher) {}
    }
}
