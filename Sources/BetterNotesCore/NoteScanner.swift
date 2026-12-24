import Darwin
import Foundation

/// Everything in the notes folder at one moment.
public struct LibrarySnapshot: Equatable, Sendable {
    public var notes: [NotePath: NoteSummary] = [:]
    public var notebooks: Set<NotebookPath> = []

    public init() {}

    public func note(withFileNumber number: UInt64) -> NoteSummary? {
        notes.values.first { $0.signature.fileNumber == number }
    }
}

/// Reads the notes folder. It remembers the last scan and opens only files that changed.
public actor NoteScanner {
    private let store: NoteStore
    private var last = LibrarySnapshot()

    public init(store: NoteStore) {
        self.store = store
    }

    public func scan() throws -> LibrarySnapshot {
        var snapshot = LibrarySnapshot()
        try scan(store.root.path, area: .library, into: &snapshot)
        if access(store.trashFolder, F_OK) == 0 {
            try scan(store.trashFolder, area: .trash, into: &snapshot)
        }
        last = snapshot
        return snapshot
    }

    private func scan(_ folder: String, area: NotePath.Area, into snapshot: inout LibrarySnapshot) throws {
        guard let start = strdup(folder) else { throw NoteStoreError.system(ENOMEM) }
        defer { free(start) }
        var paths: [UnsafeMutablePointer<CChar>?] = [start, nil]
        guard let walk = fts_open(&paths, FTS_PHYSICAL | FTS_NOCHDIR, nil) else {
            throw NoteStoreError.system(errno)
        }
        defer { fts_close(walk) }

        while let item = fts_read(walk) {
            let isRoot = item.pointee.fts_level == 0
            let kind = Int32(item.pointee.fts_info)
            // An unreadable root must not look like an empty library.
            if isRoot, kind == FTS_DNR || kind == FTS_ERR || kind == FTS_NS {
                throw NoteStoreError.system(item.pointee.fts_errno)
            }
            if isRoot { continue }

            let file = String(cString: item.pointee.fts_path)
            let relative = String(file.dropFirst(folder.count + 1))
            let isHidden = relative.split(separator: "/").last?.hasPrefix(".") ?? true
            switch kind {
            case FTS_D where isHidden:
                fts_set(walk, item, FTS_SKIP)
            case FTS_D:
                if area == .library,
                   let notebook = NotebookPath(components: relative.split(separator: "/").map(String.init)) {
                    snapshot.notebooks.insert(notebook)
                }
            case FTS_F, FTS_SL:
                guard !isHidden, let path = NotePath(area: area, relative) else { continue }
                var info = stat()
                guard stat(file, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { continue }
                if let known = last.notes[path], known.signature == FileSignature(info) {
                    snapshot.notes[path] = known
                } else {
                    // A file deleted since it was listed is simply gone.
                    do {
                        let text = try NoteStore.load(file).text
                        snapshot.notes[path] = NoteSummary(path: path, text: text, info: info)
                    } catch NoteStoreError.missing {
                        continue
                    } catch {
                        snapshot.notes[path] = NoteSummary(path: path, text: nil, info: info)
                    }
                }
            default:
                continue
            }
        }
    }
}
