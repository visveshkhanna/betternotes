/// The open note's relationship with its file. The text view owns the body while editing.
public struct EditingSession: Sendable {
    public enum State: Equatable, Sendable {
        case clean
        case edited
        case conflicted(DiskState)
    }

    public enum Reaction: Equatable, Sendable {
        case none
        /// Show this body in place of the current one.
        case show(body: String)
        /// The file is gone and there was nothing unsaved.
        case close
    }

    public private(set) var path: NotePath
    public private(set) var header: FrontMatter
    public private(set) var version: FileVersion
    public private(set) var state: State = .clean

    public init(path: NotePath, note: LoadedNote) {
        self.path = path
        header = NoteDocument(text: note.text).header
        version = note.version
    }

    public func text(body: String) -> String {
        header.text + body
    }

    public mutating func edited() {
        if state == .clean { state = .edited }
    }

    public mutating func changeHeader(_ change: (inout FrontMatter) -> Void) {
        let old = header
        change(&header)
        if header != old { edited() }
    }

    public mutating func moved(to path: NotePath) {
        self.path = path
    }

    public mutating func finishedSave(_ outcome: SaveOutcome) {
        switch outcome {
        case .saved(let version):
            self.version = version
            state = .clean
        case .conflict(let disk):
            state = .conflicted(disk)
        }
    }

    /// Call when the file may have changed.
    public mutating func observed(_ disk: DiskState, body: String) -> Reaction {
        if case .changed(let note) = disk {
            if note.version.hash == version.hash {
                version = note.version
                if case .conflicted = state { state = .edited }
                return .none
            }
            if state == .clean || note.text == text(body: body) { return adopt(note, body: body) }
        } else if state == .clean {
            return disk == .missing ? .close : .none
        }
        state = .conflicted(disk)
        return .none
    }

    /// Accepts the file's contents as the new starting point.
    public mutating func adopt(_ note: LoadedNote, body: String) -> Reaction {
        let document = NoteDocument(text: note.text)
        header = document.header
        version = note.version
        state = .clean
        return document.body == body ? .none : .show(body: document.body)
    }

    /// Lets the next save replace the version the user has just been told about.
    public mutating func keepMine() {
        guard case .conflicted(.changed(let note)) = state else { return }
        version = note.version
        state = .edited
    }
}
