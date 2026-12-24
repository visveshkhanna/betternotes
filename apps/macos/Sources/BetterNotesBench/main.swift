// Measures the parts that must stay fast with a large library.
// Run with: swift run --package-path apps/macos -c release BetterNotesBench [number of notes]
import BetterNotesCore
import Foundation

struct Generator: RandomNumberGenerator {
    var state: UInt64 = 42
    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state ^ (state >> 29)
    }
}

let count = CommandLine.arguments.dropFirst().first.flatMap { Int($0) } ?? 10_000
let root = FileManager.default.temporaryDirectory.appending(path: "betternotes-bench-\(getpid())")
let indexFile = root.appendingPathExtension("sqlite")
defer {
    try? FileManager.default.removeItem(at: root)
    for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: indexFile.path + suffix) }
}

/// Writes the notes and returns the words they use, most common first.
func makeLibrary() throws -> [String] {
    var random = Generator()
    let syllables = ["ka", "to", "mi", "ren", "sol", "va", "pe", "dun", "li", "gro", "sha", "win", "or", "bel", "tuk"]
    let words = (0..<3000).map { _ in
        (0..<Int.random(in: 1...4, using: &random)).map { _ in syllables.randomElement(using: &random)! }.joined()
    }
    // Early words come up far more often, as in real writing.
    func text(_ length: Int) -> String {
        (0..<length).map { _ in words[Int(pow(Double.random(in: 0..<1, using: &random), 3) * 3000)] }
            .joined(separator: " ")
    }
    for number in 0..<count {
        let folder = root.appending(path: "Area \(number % 12)/Topic \(number % 60)")
        if number < 60 { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        let paragraphs = (0..<Int.random(in: 2...10, using: &random)).map { _ in text(60) }
        try Data("---\ntags: [\(text(1))]\n---\n\n\(paragraphs.joined(separator: "\n\n"))\n- [ ] task\n".utf8)
            .write(to: folder.appending(path: "Note \(number).md"))
    }
    return words
}

let words = try makeLibrary()
let clock = ContinuousClock()
func milliseconds(_ duration: Duration) -> Double { duration / .milliseconds(1) }
func report(_ name: String, _ values: [Double]) {
    let sorted = values.sorted()
    let middle = String(format: "%8.1f ms", sorted[sorted.count / 2])
    let worst = sorted.count > 1 ? String(format: "   worst of %d: %.1f ms", sorted.count, sorted.last!) : ""
    print(name.padding(toLength: 34, withPad: " ", startingAt: 0) + middle + worst)
}
func measure(_ name: String, times: Int = 1, _ work: () async throws -> Void) async rethrows {
    var values: [Double] = []
    for _ in 0..<times { values.append(milliseconds(try await clock.measure { try await work() })) }
    report(name, values)
}

let store = NoteStore(root: root)
let scanner = NoteScanner(store: store, indexFile: indexFile)
print("\(count) notes")
try await measure("first scan") { _ = try await scanner.scan() }
await measure("first index") { while await scanner.updateIndex() {} }
let size = try FileManager.default.attributesOfItem(atPath: indexFile.path)[.size] as! Int
print("index size \(size / 1_048_576) MB")
await measure("load the list from the index", times: 5) {
    _ = await NoteScanner(store: store, indexFile: indexFile).cached()
}
var snapshot = LibrarySnapshot()
try await measure("full scan, nothing changed", times: 5) { snapshot = try await scanner.scan() }

let edited = snapshot.library[count / 2].path
try await measure("one edited note, listed + indexed", times: 20) {
    let note = try store.read(edited)
    _ = try store.save(note.text + "more\n", to: edited, expecting: note.version.hash)
    _ = try await scanner.scan(.files([store.url(for: edited).path]))
    while await scanner.updateIndex() {}
}

let searcher = NoteSearcher(store: store, indexFile: indexFile)
_ = await searcher.search(SearchQuery("warm up"), in: snapshot, area: .library)
for text in ["k", "ka", words[0], words[2000], "\(words[1]) \(words[50])", "\"\(words[1]) \(words[2])\"", "tag:\(words[3])", "book:\"Topic 7\" \(words[9])", "zzzz"] {
    var found = 0
    await measure("search \(text)", times: 15) {
        found = await searcher.search(SearchQuery(text), in: snapshot, area: .library).count
    }
    print("    found \(found)")
}
