import Foundation
@testable import BetterNotesCore

/// A throwaway notes folder, removed when the test ends.
final class TemporaryLibrary {
    let store: NoteStore
    var indexFile: URL { URL(fileURLWithPath: store.root.path + "-index/index.sqlite") }

    init() throws {
        store = NoteStore(root: FileManager.default.temporaryDirectory.appending(path: "bn-\(UUID().uuidString)"))
        try store.prepareFolder()
    }

    deinit {
        try? FileManager.default.removeItem(at: store.root)
        try? FileManager.default.removeItem(at: indexFile.deletingLastPathComponent())
    }

    func write(_ text: String, to relativePath: String) throws {
        let url = store.root.appending(path: relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    func text(_ relativePath: String) throws -> String {
        try String(contentsOf: store.root.appending(path: relativePath), encoding: .utf8)
    }

    /// Every file in the folder, hidden ones included.
    func files() throws -> Set<String> {
        let names = try FileManager.default.subpathsOfDirectory(atPath: store.root.path)
        return Set(names.filter {
            var isFolder: ObjCBool = false
            FileManager.default.fileExists(atPath: store.root.path + "/" + $0, isDirectory: &isFolder)
            return !isFolder.boolValue
        })
    }
}

func note(_ relativePath: String, in area: NotePath.Area = .library) -> NotePath {
    NotePath(area: area, relativePath)!
}
