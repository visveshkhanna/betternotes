/// Where a notebook sits inside the notes folder. The root has no components.
public struct NotebookPath: Hashable, Sendable {
    public static let root = NotebookPath(components: [])!

    public let components: [String]

    /// Fails for names that would be hidden or would leave the notes folder.
    public init?(components: [String]) {
        guard components.allSatisfy(isVisibleName) else { return nil }
        self.components = components
    }

    public var name: String { components.last ?? "" }
    public var relativePath: String { components.joined(separator: "/") }
    public var parent: NotebookPath? {
        components.isEmpty ? nil : NotebookPath(components: components.dropLast())
    }

    public func contains(_ other: NotebookPath) -> Bool {
        other.components.starts(with: components)
    }

    /// Where this notebook is after `old` became `new`. Notebooks outside `old` stay put.
    public func following(_ old: NotebookPath, to new: NotebookPath) -> NotebookPath {
        guard old.contains(self) else { return self }
        return NotebookPath(components: new.components + components.dropFirst(old.components.count)) ?? self
    }
}

/// A note's identity: its file's place in the notes folder or in the trash.
public struct NotePath: Hashable, Sendable {
    public enum Area: Sendable { case library, trash }

    public let area: Area
    public let notebook: NotebookPath
    public let fileName: String

    public init?(area: Area = .library, notebook: NotebookPath, fileName: String) {
        guard isVisibleName(fileName), NotePath.isNoteFile(fileName) else { return nil }
        self.area = area
        self.notebook = notebook
        self.fileName = fileName
    }

    public init?(area: Area = .library, _ relativePath: String) {
        var parts = relativePath.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard let fileName = parts.popLast(), let notebook = NotebookPath(components: parts) else { return nil }
        self.init(area: area, notebook: notebook, fileName: fileName)
    }

    public var relativePath: String {
        (notebook.components + [fileName]).joined(separator: "/")
    }

    /// The file name without `.md`.
    public var stem: String { String(fileName.dropLast(3)) }

    static func isNoteFile(_ name: String) -> Bool {
        name.count > 3 && name.suffix(3).lowercased() == ".md"
    }
}

private func isVisibleName(_ name: String) -> Bool {
    !name.isEmpty && !name.hasPrefix(".") && !name.utf8.contains(UInt8(ascii: "/")) && !name.utf8.contains(0)
}
