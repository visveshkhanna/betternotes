import Darwin
import Foundation

/// How many notes are in each place. A notebook's count includes the notebooks inside it.
public struct NoteCounts: Equatable, Sendable {
    public fileprivate(set) var library = 0
    public fileprivate(set) var trash = 0
    public fileprivate(set) var notebooks: [NotebookPath: Int] = [:]
    public fileprivate(set) var statuses: [NoteStatus: Int] = [:]
    public fileprivate(set) var tags: [String: Int] = [:]

    public init() {}

    fileprivate init(library notes: [NoteSummary], trash: Int) {
        library = notes.count
        self.trash = trash
        var direct: [NotebookPath: Int] = [:]
        for note in notes {
            direct[note.path.notebook, default: 0] += 1
            statuses[note.status, default: 0] += 1
            for tag in Set(note.tags) { tags[tag, default: 0] += 1 }
        }
        for (notebook, count) in direct {
            var place: NotebookPath? = notebook
            while let current = place, !current.components.isEmpty {
                notebooks[current, default: 0] += count
                place = current.parent
            }
        }
    }
}

/// Everything in the notes folder at one moment.
public struct LibrarySnapshot: Sendable {
    /// Counts up, so that a late older snapshot can be ignored.
    public fileprivate(set) var revision = 0
    public fileprivate(set) var notes: [NotePath: NoteSummary] = [:]
    public fileprivate(set) var notebooks: Set<NotebookPath> = []
    /// Pinned notes first, then the most recently changed.
    public fileprivate(set) var library: [NoteSummary] = []
    public fileprivate(set) var trash: [NoteSummary] = []
    /// Tags and statuses in use outside the trash.
    public fileprivate(set) var tags: [String] = []
    public fileprivate(set) var statuses: Set<NoteStatus> = []
    public fileprivate(set) var counts = NoteCounts()

    public init() {}

    public func note(withFileNumber number: UInt64) -> NoteSummary? {
        notes.values.first { $0.signature.fileNumber == number }
    }

    fileprivate mutating func sort() {
        let sorted = notes.values.sorted {
            if $0.pinned != $1.pinned { return $0.pinned }
            if $0.modified != $1.modified { return $0.modified > $1.modified }
            return $0.path.relativePath < $1.path.relativePath
        }
        library = sorted.filter { $0.path.area == .library }
        trash = sorted.filter { $0.path.area == .trash }
        counts = NoteCounts(library: library, trash: trash.count)
        statuses = Set(counts.statuses.keys)
        tags = counts.tags.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}

/// Reads the notes folder and keeps the index matching it. Only files that changed are opened.
public actor NoteScanner {
    private let store: NoteStore
    private let indexFile: URL
    private var index: NoteIndex?
    private var current = LibrarySnapshot()
    /// What the index holds. Compared with `current` to find what needs indexing.
    private var indexed: [NotePath: FileSignature] = [:]

    public init(store: NoteStore, indexFile: URL? = nil) {
        self.store = store
        self.indexFile = indexFile ?? NoteIndex.location(for: store.root)
    }

    /// The notes as of the last run, straight from the index. The files may have changed since.
    public func cached() -> LibrarySnapshot {
        guard current.revision == 0, let index = openIndex(), let notes = try? index.load() else { return current }
        for note in notes {
            current.notes[note.path] = note
            indexed[note.path] = note.signature
            var notebook: NotebookPath? = note.path.area == .library ? note.path.notebook : nil
            while let folder = notebook, !folder.components.isEmpty, current.notebooks.insert(folder).inserted {
                notebook = folder.parent
            }
        }
        publish()
        return current
    }

    /// Looks at every file.
    public func scan() throws -> LibrarySnapshot {
        var found = LibrarySnapshot()
        try walk(store.root.path, area: .library, into: &found)
        if access(store.trashFolder, F_OK) == 0 {
            try walk(store.trashFolder, area: .trash, into: &found)
        }
        current.notes = found.notes
        current.notebooks = found.notebooks
        publish()
        return current
    }

    /// Looks only at the files that changed, or at everything if that isn't enough.
    /// Returns nil if nothing the app shows is different.
    public func scan(_ change: FolderChange) throws -> LibrarySnapshot? {
        guard case .files(let files) = change else { return try scan() }
        var isDifferent = false
        for file in files {
            guard let path = notePath(file) else { continue }
            let known = current.notes[path]
            let note = hasExactName(file, path.fileName) ? summary(of: path) : nil
            guard note != known else { continue }
            // A note in a folder the app hasn't seen: let a full scan find the folder too.
            if known == nil, !path.notebook.components.isEmpty, path.area == .library,
               !current.notebooks.contains(path.notebook) { return try scan() }
            current.notes[path] = note
            isDifferent = true
        }
        guard isDifferent else { return nil }
        publish()
        return current
    }

    /// Brings the index closer to the files, one batch at a time, so other work can run in between.
    /// Returns whether there was anything to do.
    public func updateIndex(batchSize: Int = 500) -> Bool {
        let removed = indexed.keys.filter { current.notes[$0] == nil }
        let changed = current.notes.values.lazy.filter { self.indexed[$0.path] != $0.signature }.prefix(batchSize)
        let batch = changed.map { note in
            (note, NoteDocument(text: (try? self.store.read(note.path))?.text ?? "").body)
        }
        guard !(removed.isEmpty && batch.isEmpty), let index = openIndex() else { return false }
        do {
            try index.update(changed: Array(batch), removed: removed)
            removed.forEach { indexed[$0] = nil }
            batch.forEach { indexed[$0.0.path] = $0.0.signature }
            return true
        } catch {
            self.index = nil
            guard (error as? DatabaseError)?.isDamage == true else { return false }
            // Drop it and rebuild from the files, starting with the next call.
            indexed = [:]
            NoteIndex.delete(indexFile)
            return true
        }
    }

    private func openIndex() -> NoteIndex? {
        if index == nil { index = try? NoteIndex(file: indexFile) }
        return index
    }

    private func publish() {
        current.sort()
        current.revision += 1
    }

    // MARK: Files

    private func notePath(_ file: String) -> NotePath? {
        for (folder, area) in [(store.trashFolder, NotePath.Area.trash), (store.root.path, .library)]
        where file.hasPrefix(folder + "/") {
            return NotePath(area: area, String(file.dropFirst(folder.count + 1)))
        }
        return nil
    }

    /// After "plan.md" becomes "Plan.md", macOS still finds the file under its old name.
    private func hasExactName(_ file: String, _ name: String) -> Bool {
        (try? URL(fileURLWithPath: file).resourceValues(forKeys: [.nameKey]))?.name == name
    }

    /// Nil if there is no such note. Unchanged notes aren't read again.
    private func summary(of path: NotePath) -> NoteSummary? {
        var info = stat()
        guard stat(store.filePath(path), &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        if let known = current.notes[path], known.signature == FileSignature(info) { return known }
        do {
            return NoteSummary(path: path, text: try store.read(path).text, info: info)
        } catch NoteStoreError.missing {
            return nil
        } catch {
            return NoteSummary(path: path, text: nil, info: info)
        }
    }

    private func walk(_ folder: String, area: NotePath.Area, into snapshot: inout LibrarySnapshot) throws {
        guard let start = strdup(folder) else { throw NoteStoreError.system(ENOMEM) }
        defer { free(start) }
        var paths: [UnsafeMutablePointer<CChar>?] = [start, nil]
        guard let walk = fts_open(&paths, FTS_PHYSICAL | FTS_NOCHDIR | FTS_NOSTAT, nil) else {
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

            let relative = String(String(cString: item.pointee.fts_path).dropFirst(folder.count + 1))
            let isHidden = relative.split(separator: "/").last?.hasPrefix(".") ?? true
            switch kind {
            case FTS_D where isHidden:
                fts_set(walk, item, FTS_SKIP)
            case FTS_D:
                if area == .library,
                   let notebook = NotebookPath(components: relative.split(separator: "/").map(String.init)) {
                    snapshot.notebooks.insert(notebook)
                }
            case FTS_F, FTS_SL, FTS_NSOK:
                guard !isHidden, let path = NotePath(area: area, relative) else { continue }
                snapshot.notes[path] = summary(of: path)
            default:
                continue
            }
        }
    }
}
