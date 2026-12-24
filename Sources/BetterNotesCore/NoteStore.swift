import CryptoKit
import Darwin
import Foundation

/// Identifies the exact contents a note had when it was read or saved.
public struct ContentHash: Hashable, Sendable {
    private let digest: SHA256Digest
    init(_ data: Data) { digest = SHA256.hash(data: data) }
}

/// One state of a note's file. The file number lets the app follow a note renamed elsewhere.
public struct FileVersion: Equatable, Sendable {
    public let hash: ContentHash
    public let fileNumber: UInt64
}

public struct LoadedNote: Equatable, Sendable {
    public let text: String
    public let version: FileVersion
}

/// What is in the way when a note can't simply be saved.
public enum DiskState: Equatable, Sendable {
    case changed(LoadedNote)
    case missing
    case unreadable
}

public enum SaveOutcome: Equatable, Sendable {
    case saved(FileVersion)
    case conflict(DiskState)
}

public enum NoteStoreError: LocalizedError, Equatable {
    case missing
    case notText
    case conflict
    case nameTaken(String)
    case system(Int32)

    public var errorDescription: String? {
        switch self {
        case .missing: "The note is no longer there."
        case .notText: "The file isn't UTF-8 text, so it can't be opened as a note."
        case .conflict: "The note was changed by another program."
        case .nameTaken(let name): "There is already a notebook called “\(name)” there."
        case .system(let code): String(cString: strerror(code))
        }
    }
}

/// All reading and writing of note files goes through here.
///
/// Writes take turns through a lock on the notes folder, which other processes using this
/// code respect too. Programs that don't know about the lock are caught by the check in `save`.
public struct NoteStore: Sendable {
    public let root: URL

    public init(root: URL) {
        self.root = root.standardizedFileURL
    }

    var trashFolder: String { root.path + "/.trash" }

    public func prepareFolder() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    public func url(for path: NotePath) -> URL { URL(fileURLWithPath: filePath(path)) }

    func filePath(_ path: NotePath) -> String {
        (path.area == .library ? root.path : trashFolder) + "/" + path.relativePath
    }

    // MARK: Read

    public func read(_ path: NotePath) throws -> LoadedNote {
        try Self.load(filePath(path))
    }

    public func diskState(of path: NotePath) -> DiskState {
        Self.diskState(filePath(path))
    }

    private static func diskState(_ file: String) -> DiskState {
        do { return .changed(try load(file)) }
        catch NoteStoreError.missing { return .missing }
        catch { return .unreadable }
    }

    static func load(_ file: String) throws -> LoadedNote {
        let (data, version) = try loadData(file)
        guard let text = String(validating: data, as: UTF8.self) else { throw NoteStoreError.notText }
        return LoadedNote(text: text, version: version)
    }

    private static func loadData(_ file: String) throws -> (Data, FileVersion) {
        let descriptor = open(file, O_RDONLY | O_CLOEXEC)
        guard descriptor >= 0 else { throw errno == ENOENT ? .missing : NoteStoreError.system(errno) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var info = stat()
        guard fstat(descriptor, &info) == 0 else { throw NoteStoreError.system(errno) }
        let data = try handle.readToEnd() ?? Data()
        return (data, FileVersion(hash: ContentHash(data), fileNumber: info.st_ino))
    }

    // MARK: Save

    /// Replaces a note only if the file still holds the contents the caller last saw.
    public func save(_ text: String, to path: NotePath, expecting expected: ContentHash) throws -> SaveOutcome {
        try save(text, to: path, expecting: expected, beforeSwap: {})
    }

    /// `beforeSwap` lets tests write to the file at the worst possible moment.
    func save(
        _ text: String, to path: NotePath, expecting expected: ContentHash, beforeSwap: () throws -> Void
    ) throws -> SaveOutcome {
        try locked { try saveLocked(text, to: path, expecting: expected, beforeSwap: beforeSwap) }
    }

    private func saveLocked(
        _ text: String, to path: NotePath, expecting expected: ContentHash, beforeSwap: () throws -> Void = {}
    ) throws -> SaveOutcome {
        // Follow links, so that saving never replaces a link with a plain file.
        guard let resolved = realpath(filePath(path), nil) else {
            if errno == ENOENT { return .conflict(.missing) }
            throw NoteStoreError.system(errno)
        }
        defer { free(resolved) }
        let target = String(cString: resolved)

        let current = try Self.loadData(target).1
        let newData = Data(text.utf8)
        let newHash = ContentHash(newData)
        if current.hash == newHash { return .saved(current) }
        guard current.hash == expected else { return .conflict(Self.diskState(target)) }

        let temporary = try Self.writeTemporary(newData, besideFile: target)
        Self.copyAttributes(from: target, to: temporary.path)
        try beforeSwap()

        guard renamex_np(temporary.path, target, UInt32(RENAME_SWAP)) == 0 else {
            let code = errno
            if code == ENOTSUP, try Self.loadData(target).1.hash == expected {
                // Some external disks can't swap. A plain replace leaves a tiny gap after the check.
                guard Darwin.rename(temporary.path, target) == 0 else { throw NoteStoreError.system(errno) }
                return .saved(FileVersion(hash: newHash, fileNumber: temporary.fileNumber))
            }
            unlink(temporary.path)
            if code == ENOENT { return .conflict(.missing) }
            if code == ENOTSUP { return .conflict(Self.diskState(target)) }
            throw NoteStoreError.system(code)
        }

        // The temporary path now holds whatever was in the note. Check it's what we meant to replace.
        if let displaced = try? Self.loadData(temporary.path).1.hash, displaced == expected {
            unlink(temporary.path)
            return .saved(FileVersion(hash: newHash, fileNumber: temporary.fileNumber))
        }
        guard renamex_np(temporary.path, target, UInt32(RENAME_SWAP)) == 0 else {
            throw NoteStoreError.system(errno)
        }
        // Delete our copy only if it's still ours. A third write would otherwise be lost.
        if let ours = try? Self.loadData(temporary.path).1.hash, ours == newHash {
            unlink(temporary.path)
        }
        return .conflict(Self.diskState(target))
    }

    // MARK: Create, rename, trash

    /// Creates a note, adding a number to the file name if it's taken.
    @discardableResult
    public func create(
        title: String, in notebook: NotebookPath, body: String = "", header: FrontMatter? = nil, now: Date = Date()
    ) throws -> NotePath {
        var newHeader = header ?? FrontMatter()
        if header == nil { newHeader.created = now }
        let stem = Self.fileStem(for: title)
        newHeader.title = stem == title ? nil : title
        let folder = folderPath(notebook, area: .library)
        try Self.makeFolder(folder)
        let text = NoteDocument(header: newHeader, body: body).text
        let temporary = try Self.writeTemporary(Data(text.utf8), besideFile: folder + "/note")
        do {
            return try locked {
                try place(temporary.path, stem: stem, notebook: notebook, area: .library, current: nil)
            }
        } catch {
            unlink(temporary.path)
            throw error
        }
    }

    /// Changes the header of a note that isn't open. If another program writes at the same moment, starts again.
    public func changeHeader(of path: NotePath, _ change: (inout FrontMatter) -> Void) throws {
        for _ in 0..<3 {
            let note = try read(path)
            var document = NoteDocument(text: note.text)
            change(&document.header)
            guard document.text != note.text else { return }
            if case .saved = try save(document.text, to: path, expecting: note.version.hash) { return }
        }
        throw NoteStoreError.conflict
    }

    /// Puts a note back at a path whose file has disappeared. Fails if something is there now.
    public func recreate(_ text: String, at path: NotePath) throws -> FileVersion {
        let file = filePath(path)
        try Self.makeFolder((file as NSString).deletingLastPathComponent)
        let data = Data(text.utf8)
        let temporary = try Self.writeTemporary(data, besideFile: file)
        let code = try locked { Self.renameWithoutReplacing(temporary.path, file) }
        guard code == 0 else {
            unlink(temporary.path)
            throw code == EEXIST ? NoteStoreError.conflict : .system(code)
        }
        return FileVersion(hash: ContentHash(data), fileNumber: temporary.fileNumber)
    }

    /// Changes a note's title and renames its file to match.
    public func rename(_ path: NotePath, to title: String) throws -> NotePath {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return path }
        return try locked { try place(path, title: title, in: path.notebook) }
    }

    /// Moves a note to another notebook. Its title stays the same even if the file name is taken there.
    public func move(_ path: NotePath, to notebook: NotebookPath) throws -> NotePath {
        guard path.area == .library, path.notebook != notebook else { return path }
        let title = NoteDocument(text: try read(path).text).header.title ?? path.stem
        try Self.makeFolder(folderPath(notebook, area: .library))
        return try locked { try place(path, title: title, in: notebook) }
    }

    private func place(_ path: NotePath, title: String, in notebook: NotebookPath) throws -> NotePath {
        let stem = Self.fileStem(for: title)
        // Move first: the final file name decides whether the header needs the title.
        let newPath = try place(
            filePath(path), stem: stem, notebook: notebook, area: path.area,
            current: path.notebook == notebook ? path : nil)
        let note = try read(newPath)
        var document = NoteDocument(text: note.text)
        let wanted = newPath.stem == title ? nil : title
        guard document.header.title != wanted else { return newPath }
        document.header.title = wanted
        guard case .saved = try saveLocked(document.text, to: newPath, expecting: note.version.hash) else {
            throw NoteStoreError.conflict
        }
        return newPath
    }

    public func moveToTrash(_ path: NotePath) throws -> NotePath {
        try transfer(path, to: .trash)
    }

    public func restore(_ path: NotePath) throws -> NotePath {
        try transfer(path, to: .library)
    }

    // MARK: Notebooks

    /// Creates a notebook, adding a number to the name if it's taken.
    public func createNotebook(named name: String, in parent: NotebookPath) throws -> NotebookPath {
        try Self.makeFolder(folderPath(parent, area: .library))
        for number in 1...10_000 {
            let base = Self.fileStem(for: name)
            guard let candidate = NotebookPath(components: parent.components + [number == 1 ? base : "\(base) \(number)"])
            else { throw NoteStoreError.system(EINVAL) }
            if mkdir(folderPath(candidate, area: .library), 0o755) == 0 { return candidate }
            guard errno == EEXIST else { throw NoteStoreError.system(errno) }
        }
        throw NoteStoreError.system(EEXIST)
    }

    public func renameNotebook(_ notebook: NotebookPath, to name: String) throws -> NotebookPath {
        guard let parent = notebook.parent else { return notebook }
        return try moveNotebook(notebook, to: parent, name: Self.fileStem(for: name))
    }

    public func moveNotebook(_ notebook: NotebookPath, to parent: NotebookPath) throws -> NotebookPath {
        try moveNotebook(notebook, to: parent, name: notebook.name)
    }

    private func moveNotebook(_ notebook: NotebookPath, to parent: NotebookPath, name: String) throws -> NotebookPath {
        guard !notebook.components.isEmpty, !notebook.contains(parent),
              let destination = NotebookPath(components: parent.components + [name])
        else { throw NoteStoreError.system(EINVAL) }
        guard destination.relativePath != notebook.relativePath else { return notebook }
        let (from, to) = (folderPath(notebook, area: .library), folderPath(destination, area: .library))
        try locked {
            var code = Self.renameWithoutReplacing(from, to)
            if code == EEXIST, Self.isSameFile(from, to) { code = Darwin.rename(from, to) == 0 ? 0 : errno }
            if code == EEXIST { throw NoteStoreError.nameTaken(name) }
            guard code == 0 else { throw NoteStoreError.system(code) }
        }
        return destination
    }

    /// Moves a notebook and everything in it to the trash, including files that aren't notes.
    public func moveToTrash(_ notebook: NotebookPath) throws {
        guard let parent = notebook.parent else { return }
        try Self.makeFolder(folderPath(parent, area: .trash))
        try locked {
            for number in 1...10_000 {
                let name = number == 1 ? notebook.name : "\(notebook.name) \(number)"
                guard let destination = NotebookPath(components: parent.components + [name]) else { break }
                let code = Self.renameWithoutReplacing(
                    folderPath(notebook, area: .library), folderPath(destination, area: .trash))
                if code == 0 { return }
                guard code == EEXIST else { throw NoteStoreError.system(code) }
            }
            throw NoteStoreError.system(EEXIST)
        }
    }

    /// Hands everything in the app's trash to the macOS Trash. Nothing is erased.
    public func emptyTrash() throws {
        let folder = URL(fileURLWithPath: trashFolder)
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        for item in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
            try FileManager.default.trashItem(at: item, resultingItemURL: nil)
        }
    }

    private func transfer(_ path: NotePath, to area: NotePath.Area) throws -> NotePath {
        guard path.area != area else { return path }
        try Self.makeFolder(folderPath(path.notebook, area: area))
        return try locked {
            try place(filePath(path), stem: path.stem, notebook: path.notebook, area: area, current: nil)
        }
    }

    // MARK: File helpers

    private func locked<Result>(_ work: () throws -> Result) throws -> Result {
        let descriptor = open(root.path, O_RDONLY | O_CLOEXEC)
        guard descriptor >= 0 else { throw errno == ENOENT ? .missing : NoteStoreError.system(errno) }
        defer { close(descriptor) }
        // Writes take milliseconds. Give up after two seconds rather than freeze the app.
        var attempts = 0
        while flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
            if errno == ENOTSUP { break }
            guard errno == EWOULDBLOCK || errno == EINTR, attempts < 2000 else { throw NoteStoreError.system(errno) }
            attempts += 1
            usleep(1000)
        }
        return try work()
    }

    private func folderPath(_ notebook: NotebookPath, area: NotePath.Area) -> String {
        let base = area == .library ? root.path : trashFolder
        return notebook.components.isEmpty ? base : base + "/" + notebook.relativePath
    }

    /// Moves a file to the first free name: `stem.md`, `stem 2.md` and so on.
    private func place(
        _ file: String, stem: String, notebook: NotebookPath, area: NotePath.Area, current: NotePath?
    ) throws -> NotePath {
        for number in 1...10_000 {
            let name = number == 1 ? "\(stem).md" : "\(stem) \(number).md"
            guard let candidate = NotePath(area: area, notebook: notebook, fileName: name) else {
                throw NoteStoreError.system(EINVAL)
            }
            if let current, candidate.fileName.utf8.elementsEqual(current.fileName.utf8) { return candidate }
            let destination = filePath(candidate)
            var code = Self.renameWithoutReplacing(file, destination)
            if code == EEXIST, Self.isSameFile(file, destination) {
                // Only the capitals changed, which macOS sees as the same name.
                code = Darwin.rename(file, destination) == 0 ? 0 : errno
            }
            switch code {
            case 0: return candidate
            case EEXIST: continue
            case ENOENT: throw NoteStoreError.missing
            default: throw NoteStoreError.system(code)
            }
        }
        throw NoteStoreError.system(EEXIST)
    }

    private static func renameWithoutReplacing(_ source: String, _ destination: String) -> Int32 {
        if renamex_np(source, destination, UInt32(RENAME_EXCL)) == 0 { return 0 }
        guard errno == ENOTSUP else { return errno }
        if access(destination, F_OK) == 0 { return EEXIST }
        return Darwin.rename(source, destination) == 0 ? 0 : errno
    }

    private static func isSameFile(_ first: String, _ second: String) -> Bool {
        var a = stat(), b = stat()
        return lstat(first, &a) == 0 && lstat(second, &b) == 0 && a.st_ino == b.st_ino && a.st_dev == b.st_dev
    }

    private static func makeFolder(_ path: String) throws {
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
    }

    private static func writeTemporary(_ data: Data, besideFile file: String) throws -> (path: String, fileNumber: UInt64) {
        let folder = (file as NSString).deletingLastPathComponent
        let path = folder + "/.betternotes-\(UUID().uuidString).tmp"
        let descriptor = open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o644)
        guard descriptor >= 0 else { throw NoteStoreError.system(errno) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        do {
            try handle.write(contentsOf: data)
            try handle.synchronize()
            var info = stat()
            guard fstat(descriptor, &info) == 0 else { throw NoteStoreError.system(errno) }
            return (path, info.st_ino)
        } catch {
            unlink(path)
            throw error
        }
    }

    /// Keeps permissions, Finder tags and the creation date, which a new file would lose.
    private static func copyAttributes(from source: String, to destination: String) {
        copyfile(source, destination, nil, copyfile_flags_t(COPYFILE_ACL | COPYFILE_XATTR))
        var info = stat()
        guard stat(source, &info) == 0 else { return }
        chmod(destination, info.st_mode & 0o7777)
        let created = Date(timeIntervalSince1970: Double(info.st_birthtimespec.tv_sec))
        try? FileManager.default.setAttributes([.creationDate: created], ofItemAtPath: destination)
    }

    static func fileStem(for title: String) -> String {
        var stem = String(title.map { character in
            "/:\\".contains(character) || character.isNewline
                || character.unicodeScalars.contains { $0.properties.generalCategory == .control } ? "-" : character
        })
        stem = stem.trimmingCharacters(in: .whitespaces)
        while stem.hasPrefix(".") { stem.removeFirst() }
        // File names are limited to 255 bytes. Leave room for a number and the extension.
        while stem.utf8.count > 200 { stem.removeLast() }
        stem = stem.trimmingCharacters(in: .whitespaces)
        return stem.isEmpty ? "Untitled" : stem
    }
}
