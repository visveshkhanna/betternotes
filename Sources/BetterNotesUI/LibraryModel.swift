import BetterNotesCore
import Foundation

enum SidebarItem: Hashable {
    case allNotes
    case notebook(NotebookPath)
    case trash
}

/// The app's copy of what is in the notes folder.
@MainActor
final class LibraryModel {
    let store: NoteStore
    private(set) var snapshot = LibrarySnapshot()
    private(set) var problem: String?
    var onChange: () -> Void = {}

    private let folder: NotesFolder
    private let scanner: NoteScanner
    private var watcher: FolderWatcher?
    private var requested = 0
    private var finished = 0
    private var running: Task<Void, Never>?

    init(folder: NotesFolder) {
        self.folder = folder
        store = NoteStore(root: folder.url)
        scanner = NoteScanner(store: store)
    }

    /// Safe to call again, for example after the folder's disk is reconnected.
    func start() {
        if folder.createIfMissing { try? store.prepareFolder() }
        if watcher == nil || problem != nil {
            watcher = FolderWatcher(folder: store.root) { [weak self] in
                Task { @MainActor in await self?.refresh() }
            }
        }
        Task { await refresh() }
    }

    /// Returns once a scan that began after this call has finished.
    func refresh() async {
        requested += 1
        let wanted = requested
        while finished < wanted {
            if running == nil {
                running = Task {
                    let covered = requested
                    await scan()
                    finished = covered
                    running = nil
                }
            }
            await running?.value
        }
    }

    private func scan() async {
        do {
            snapshot = try await scanner.scan()
            problem = nil
        } catch {
            // Keep showing the last notes. An unreachable folder isn't an empty one.
            problem = "Can't read the notes folder.\n\(store.root.path)\n\n\(error.localizedDescription)"
        }
        onChange()
    }

    /// Pinned notes first, then the most recently changed.
    func notes(in item: SidebarItem) -> [NoteSummary] {
        snapshot.notes.values.filter { note in
            switch item {
            case .allNotes: note.path.area == .library
            case .notebook(let notebook): note.path.area == .library && notebook.contains(note.path.notebook)
            case .trash: note.path.area == .trash
            }
        }
        .sorted {
            if $0.pinned != $1.pinned { return $0.pinned }
            if $0.modified != $1.modified { return $0.modified > $1.modified }
            return $0.path.relativePath < $1.path.relativePath
        }
    }
}
