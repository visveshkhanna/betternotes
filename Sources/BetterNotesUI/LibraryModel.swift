import BetterNotesCore
import Foundation

enum SidebarItem: Hashable {
    case allNotes
    case notebook(NotebookPath)
    case status(NoteStatus)
    case tag(String)
    case trash
}

/// The app's copy of what is in the notes folder.
@MainActor
final class LibraryModel {
    let store: NoteStore
    private(set) var snapshot = LibrarySnapshot()
    private(set) var problem: String?
    /// Whether the files themselves have been read, not just the index from last time.
    private(set) var hasScanned = false
    private(set) var query = SearchQuery("")
    /// Nil until the first results for a search arrive.
    private(set) var results: [NoteSummary]?
    var onChange: () -> Void = {}
    var onResults: () -> Void = {}

    private let folder: NotesFolder
    private let scanner: NoteScanner
    private let searcher: NoteSearcher
    private var watcher: FolderWatcher?
    private var searchArea = NotePath.Area.library
    private var searching: Task<Void, Never>?
    private var indexing: Task<Void, Never>?
    private var requested = 0
    private var finished = 0
    private var running: Task<Void, Never>?

    init(folder: NotesFolder, indexFile: URL? = nil) {
        self.folder = folder
        store = NoteStore(root: folder.url)
        scanner = NoteScanner(store: store, indexFile: indexFile)
        searcher = NoteSearcher(store: store, indexFile: indexFile)
    }

    /// Safe to call again, for example after the folder's disk is reconnected.
    func start() {
        if folder.createIfMissing { try? store.prepareFolder() }
        if watcher == nil || problem != nil {
            watcher = FolderWatcher(folder: store.root) { [weak self] change in
                Task { @MainActor in await self?.apply(change) }
            }
        }
        Task {
            if !hasScanned { accept(await scanner.cached()) }
            await refresh()
        }
    }

    /// Reads the whole folder. Returns once a scan that began after this call has finished.
    func refresh() async {
        requested += 1
        let wanted = requested
        while finished < wanted {
            if running == nil {
                running = Task {
                    let covered = requested
                    await apply(.anything)
                    finished = covered
                    running = nil
                }
            }
            await running?.value
        }
    }

    private func apply(_ change: FolderChange) async {
        do {
            guard let found = try await scanner.scan(change) else { return }
            problem = nil
            hasScanned = true
            accept(found)
        } catch {
            // Keep showing the last notes. An unreachable folder isn't an empty one.
            problem = "Can't read the notes folder.\n\(store.root.path)\n\n\(error.localizedDescription)"
            onChange()
        }
    }

    private func accept(_ found: LibrarySnapshot) {
        guard found.revision > snapshot.revision else { return }
        snapshot = found
        onChange()
        if hasScanned { updateIndex() }
    }

    private func updateIndex() {
        guard indexing == nil else { return }
        indexing = Task(priority: .utility) {
            while await scanner.updateIndex() { runSearch() }
            indexing = nil
        }
    }

    /// Pinned notes first, then the most recently changed.
    func notes(in item: SidebarItem) -> [NoteSummary] {
        switch item {
        case .allNotes: snapshot.library
        case .notebook(let notebook): snapshot.library.filter { notebook.contains($0.path.notebook) }
        case .status(let status): snapshot.library.filter { $0.status == status }
        case .tag(let tag): snapshot.library.filter { $0.tags.contains(tag) }
        case .trash: snapshot.trash
        }
    }

    // MARK: Search

    func search(_ text: String, in area: NotePath.Area) {
        let query = SearchQuery(text)
        guard query != self.query || area != searchArea else { return }
        self.query = query
        searchArea = area
        if query.isEmpty {
            searching?.cancel()
            results = nil
            onResults()
        } else {
            runSearch()
        }
    }

    private func runSearch() {
        guard !query.isEmpty else { return }
        searching?.cancel()
        searching = Task { [query, snapshot, searchArea] in
            let found = await searcher.search(query, in: snapshot, area: searchArea)
            guard !Task.isCancelled else { return }
            results = found
            onResults()
        }
    }
}
