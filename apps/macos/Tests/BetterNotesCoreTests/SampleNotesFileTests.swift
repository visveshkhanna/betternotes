import Foundation
import Testing
@testable import BetterNotesCore

/// The website's working copy of the app opens with these notes, so they must match the app's.
@Suite struct SampleNotesFileTests {
    private struct Note: Codable, Equatable {
        var path: String
        var tags: [String]
        var status: String
        var pinned: Bool
        var body: String
    }

    @Test func matchesTheSampleNotes() throws {
        let notes = SampleNotes.all.map {
            Note(path: $0.path.relativePath, tags: $0.header.tags, status: $0.header.status.rawValue,
                 pinned: $0.header.pinned, body: $0.body)
        }
        let file = URL(fileURLWithPath: #filePath).appending(path: "../../../../docs/samples.json").standardizedFileURL
        if ProcessInfo.processInfo.environment["UPDATE_SAMPLES"] != nil {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            try (encoder.encode(notes) + Data("\n".utf8)).write(to: file)
        }
        let saved = try JSONDecoder().decode([Note].self, from: Data(contentsOf: file))
        #expect(saved == notes, "Run UPDATE_SAMPLES=1 scripts/test --filter SampleNotesFile")
    }
}
