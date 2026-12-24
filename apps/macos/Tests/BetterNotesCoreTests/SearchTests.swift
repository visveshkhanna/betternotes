import Foundation
import Testing
@testable import BetterNotesCore

@Suite struct SearchTests {
    let library: TemporaryLibrary
    let scanner: NoteScanner
    let searcher: NoteSearcher

    init() throws {
        library = try TemporaryLibrary()
        scanner = NoteScanner(store: library.store, indexFile: library.indexFile)
        searcher = NoteSearcher(store: library.store, indexFile: library.indexFile)
        try library.write("---\ntags: [travel, japan]\nstatus: active\n---\n\nTrain to Kyoto, then café", to: "Travel/Trip.md")
        try library.write("---\ntags: [apple]\nstatus: onHold\n---\n\nBake the kyoto cake", to: "Food/Cake recipe.md")
        try library.write("---\ntags: [app]\n---\n\nShip it", to: "Work/Apps/Kyoto launch.md")
        try library.write("secret kyoto", to: ".trash/Old.md")
    }

    func find(_ text: String, _ area: NotePath.Area = .library) async throws -> Set<String> {
        let snapshot = try await scanner.scan()
        while await scanner.updateIndex() {}
        return Set(await searcher.search(SearchQuery(text), in: snapshot, area: area).map(\.title))
    }

    @Test(arguments: [
        ("kyoto", ["Trip", "Cake recipe", "Kyoto launch"]),
        ("KYO", ["Trip", "Cake recipe", "Kyoto launch"]),
        ("k", ["Trip", "Cake recipe", "Kyoto launch"]),
        ("cafe", ["Trip"]),
        ("kyoto cake", ["Cake recipe"]),
        ("cake kyoto", ["Cake recipe"]),
        ("\"kyoto cake\"", ["Cake recipe"]),
        ("\"cake kyoto\"", []),
        ("\"the kyo", ["Cake recipe"]),
        ("title:kyoto", ["Kyoto launch"]),
        ("body:kyoto", ["Trip", "Cake recipe"]),
        ("tag:app", ["Kyoto launch"]),
        ("tag:ap", ["Kyoto launch", "Cake recipe"]),
        ("tag:travel tag:japan", ["Trip"]),
        ("status:on-hold", ["Cake recipe"]),
        ("status:active kyoto", ["Trip"]),
        ("book:work", ["Kyoto launch"]),
        ("book:work/apps", ["Kyoto launch"]),
        ("book:\"Food\" kyoto", ["Cake recipe"]),
        ("kyoto -book:food", ["Trip", "Kyoto launch"]),
        ("-kyoto", []),
        ("japan", ["Trip"]),
        ("tag:", ["Trip", "Cake recipe", "Kyoto launch"]),
        ("* OR \"", []),
        ("c++ (", []),
    ])
    func finds(_ text: String, _ expected: [String]) async throws {
        #expect(try await find(text) == Set(expected))
    }

    @Test func trashIsSearchedSeparately() async throws {
        #expect(try await find("secret") == [])
        #expect(try await find("secret", .trash) == ["Old"])
    }

    @Test func titleMatchesComeFirst() async throws {
        let snapshot = try await scanner.scan()
        while await scanner.updateIndex() {}
        #expect(await searcher.search(SearchQuery("kyoto"), in: snapshot, area: .library).first?.title == "Kyoto launch")
    }

    @Test func followsEditsRenamesAndDeletes() async throws {
        #expect(try await find("train") == ["Trip"])
        try library.write("No rail here", to: "Travel/Trip.md")
        #expect(try await find("train") == [])
        #expect(try await find("rail") == ["Trip"])
        _ = try library.store.rename(note("Travel/Trip.md"), to: "Journey")
        #expect(try await find("rail") == ["Journey"])
        _ = try library.store.moveToTrash(note("Travel/Journey.md"))
        #expect(try await find("rail") == [])
        #expect(try await find("rail", .trash) == ["Journey"])
    }

    @Test func opensFromTheIndexWithTheSameNotes() async throws {
        let scanned = try await scanner.scan()
        while await scanner.updateIndex() {}
        let cached = await NoteScanner(store: library.store, indexFile: library.indexFile).cached()
        #expect(cached.library == scanned.library)
        #expect(cached.library.map(\.tags) == scanned.library.map(\.tags))
        #expect(cached.library.map(\.status) == scanned.library.map(\.status))
        #expect(cached.library.map(\.modified) == scanned.library.map(\.modified))
        #expect(cached.library.map(\.preview) == scanned.library.map(\.preview))
        #expect(cached.trash == scanned.trash)
        #expect(cached.notebooks == scanned.notebooks)
    }

    @Test func aDeletedOrDamagedIndexIsRebuilt() async throws {
        let before = try await find("kyoto")
        for damage in [nil, Data("this is not a database".utf8)] {
            NoteIndex.delete(library.indexFile)
            if let damage { try damage.write(to: library.indexFile) }
            let scanner = NoteScanner(store: library.store, indexFile: library.indexFile)
            #expect(await scanner.cached().notes.isEmpty)
            let snapshot = try await scanner.scan()
            while await scanner.updateIndex() {}
            let searcher = NoteSearcher(store: library.store, indexFile: library.indexFile)
            #expect(Set(await searcher.search(SearchQuery("kyoto"), in: snapshot, area: .library).map(\.title)) == before)
        }
    }

    @Test func searchingFindsTheNewIndexAfterARebuild() async throws {
        #expect(try await find("cafe") == ["Trip"])
        NoteIndex.delete(library.indexFile)
        try library.write("cafe again", to: "Late.md")
        let scanner = NoteScanner(store: library.store, indexFile: library.indexFile)
        let snapshot = try await scanner.scan()
        while await scanner.updateIndex() {}
        #expect(await searcher.search(SearchQuery("cafe"), in: snapshot, area: .library).count == 2)
    }

    /// Searching while the first index is being built must not disturb it.
    @Test func searchingDuringTheFirstIndexingLosesNothing() async throws {
        for number in 0..<300 { try library.write("common word \(number)", to: "Many/n\(number).md") }
        let snapshot = try await scanner.scan()
        let searches = Task { [searcher] in
            while !Task.isCancelled { _ = await searcher.search(SearchQuery("common"), in: snapshot, area: .library) }
        }
        while await scanner.updateIndex(batchSize: 10) {}
        searches.cancel()
        #expect(await searcher.search(SearchQuery("common"), in: snapshot, area: .library).count == 300)
    }

    @Test func searchingNeverCreatesAnIndex() async throws {
        let snapshot = try await scanner.scan()
        #expect(await searcher.search(SearchQuery("kyoto"), in: snapshot, area: .library).map(\.title) == ["Kyoto launch"])
        #expect(!FileManager.default.fileExists(atPath: library.indexFile.path))
    }

    // MARK: Changes to single files

    func change(_ relativePaths: String...) async throws -> LibrarySnapshot? {
        try await scanner.scan(.files(relativePaths.map { library.store.root.path + "/" + $0 }))
    }

    @Test func singleFileChangesMatchAFullScan() async throws {
        _ = try await scanner.scan()
        try library.write("edited", to: "Travel/Trip.md")
        try library.write("added", to: "Food/New.md")
        try library.write("in a new folder", to: "Brand/New/Note.md")
        try FileManager.default.removeItem(at: library.store.url(for: note("Food/Cake recipe.md")))
        let quick = try #require(try await change(
            "Travel/Trip.md", "Food/New.md", "Food/Cake recipe.md", "Brand/New/Note.md", "Food/.betternotes-x.tmp"))
        let full = try await scanner.scan()
        #expect(quick.library == full.library)
        #expect(quick.notebooks == full.notebooks)
        #expect(quick.notes[note("Food/Cake recipe.md")] == nil)
        #expect(quick.notes[note("Travel/Trip.md")]?.preview == "edited")
        #expect(try await change("Travel/Trip.md") == nil)
    }

    @Test func aRenameThatOnlyChangesCapitalsIsNotListedTwice() async throws {
        _ = try await scanner.scan()
        _ = try library.store.rename(note("Travel/Trip.md"), to: "TRIP")
        let quick = try #require(try await change("Travel/Trip.md", "Travel/TRIP.md"))
        #expect(quick.library.filter { $0.path.notebook.name == "Travel" }.map(\.title) == ["TRIP"])
    }

    @Test func excerptsShowTheMatch() {
        let text = String(repeating: "filler ", count: 50) + "the\nNEEDLE is here " + String(repeating: "more ", count: 100)
        let excerpt = SearchMatch.excerpt(of: text, around: ["needle"])
        #expect(excerpt?.contains("the NEEDLE is here") == true)
        #expect(excerpt?.hasPrefix("…") == true)
        #expect(SearchMatch.excerpt(of: text, around: ["absent"]) == nil)
    }
}
