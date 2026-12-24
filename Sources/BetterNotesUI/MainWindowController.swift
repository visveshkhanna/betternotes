import AppKit
import BetterNotesCore

final class MainWindowController: NSWindowController, NSToolbarDelegate, NSMenuItemValidation, NSToolbarItemValidation {
    let library: LibraryModel
    let sidebar = SidebarViewController()
    let list = NoteListViewController()
    let editor: EditorViewController
    private(set) var selected: NotePath?
    private var hasLoaded = false

    init(library: LibraryModel, remembersLayout: Bool) {
        self.library = library
        editor = EditorViewController(store: library.store)

        let split = NSSplitViewController()
        let sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebar)
        sidebarItem.minimumThickness = 160
        sidebarItem.maximumThickness = 320
        let listItem = NSSplitViewItem(contentListWithViewController: list)
        listItem.minimumThickness = 270
        listItem.maximumThickness = 420
        let editorItem = NSSplitViewItem(viewController: editor)
        editorItem.minimumThickness = 360
        split.splitViewItems = [sidebarItem, listItem, editorItem]

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1160, height: 740),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.title = "BetterNotes"
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.minSize = NSSize(width: 800, height: 420)
        window.contentViewController = split
        window.setContentSize(NSSize(width: 1160, height: 740))
        window.center()
        super.init(window: window)

        let toolbar = NSToolbar(identifier: "main")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar
        window.toolbarStyle = .unified
        if remembersLayout {
            window.setFrameAutosaveName("main")
            split.splitView.autosaveName = "main"
        }

        library.onChange = { [weak self] in self?.libraryChanged() }
        library.onResults = { [weak self] in self?.showList(refreshesExcerpts: true) }
        sidebar.onSelect = { [weak self] _ in
            self?.list.clearSearch()
            self?.showList(selectFirst: true)
        }
        list.onSelect = { [weak self] in self?.open($0, revealsMatch: true) }
        list.onSearch = { [weak self] in self?.search($0) }
        list.excerpt = { [weak self] in self?.excerpt(of: $0) }
        editor.onPathChange = { [weak self] in
            self?.selected = $0
            self?.showList()
        }
        editor.onFilesChanged = { [weak library] in Task { await library?.refresh() } }
        editor.findMovedFile = { [weak library] in library?.snapshot.note(withFileNumber: $0)?.path }
    }

    required init?(coder: NSCoder) { fatalError("Built in code") }

    func start() { library.start() }

    // MARK: Keeping the panes in step

    private func libraryChanged() {
        sidebar.show(library.snapshot.notebooks)
        editor.checkFile()
        showList(selectFirst: !hasLoaded)
        hasLoaded = library.hasScanned
    }

    private func showList(selectFirst: Bool = false, refreshesExcerpts: Bool = false) {
        let isSearching = !library.query.isEmpty
        sidebar.isMuted = isSearching && sidebar.selection != .trash
        list.searchField.placeholderString = sidebar.selection == .trash ? "Search the trash" : "Search all notes"
        // Keep the last list on screen until the first results arrive.
        if isSearching, library.results == nil { return }
        let notes = library.results ?? library.notes(in: sidebar.selection)
        if selectFirst, !notes.contains(where: { $0.path == selected }) { open(notes.first?.path) }
        let emptyMessage = library.problem ?? (
            isSearching ? "No notes match." : !library.hasScanned ? "" :
            sidebar.selection == .trash ? "The trash is empty." : "No notes here yet.")
        list.show(notes, selected: selected, emptyMessage: emptyMessage, refreshesExcerpts: refreshesExcerpts)
    }

    private func open(_ path: NotePath?, revealsMatch: Bool = false) {
        if editor.open(path) {
            selected = path
            if revealsMatch, !library.query.isEmpty { editor.reveal(library.query.bodyText) }
        } else {
            // The last note couldn't be saved, so stay on it.
            list.select(selected)
        }
    }

    // MARK: Search

    private func search(_ text: String) {
        library.search(text, in: sidebar.selection == .trash ? .trash : .library)
        showList()
    }

    private func excerpt(of note: NoteSummary) -> NSAttributedString? {
        let words = library.query.bodyText
        guard !words.isEmpty, let text = try? library.store.read(note.path).text,
              let excerpt = SearchMatch.excerpt(of: NoteDocument(text: text).body, around: words) else { return nil }
        let result = NSMutableAttributedString(string: excerpt, attributes: [
            .font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.secondaryLabelColor,
        ])
        for word in words {
            var start = excerpt.startIndex
            while let match = excerpt.range(of: word, options: SearchMatch.comparison, range: start..<excerpt.endIndex) {
                result.addAttributes([
                    .font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.labelColor,
                ], range: NSRange(match, in: excerpt))
                start = match.upperBound
            }
        }
        return result
    }

    @objc func searchNotes(_ sender: Any?) {
        window?.makeFirstResponder(list.searchField)
    }

    // MARK: Actions

    @objc func newNote(_ sender: Any?) {
        guard editor.prepareToLeave() else { return }
        list.clearSearch()
        if sidebar.selection == .trash { sidebar.select(.allNotes) }
        var notebook = NotebookPath.root
        if case .notebook(let current) = sidebar.selection { notebook = current }
        report {
            open(try library.store.create(title: "Untitled", in: notebook))
            editor.focusTitle()
        }
    }

    @objc func saveNote(_ sender: Any?) { editor.save() }

    @objc func trashNote(_ sender: Any?) {
        guard let path = selected, path.area == .library, editor.prepareToLeave() else { return }
        moveAway(selected ?? path) { try library.store.moveToTrash($0) }
    }

    @objc func restoreNote(_ sender: Any?) {
        guard let path = selected, path.area == .trash else { return }
        moveAway(path) { try library.store.restore($0) }
    }

    private func moveAway(_ path: NotePath, _ move: (NotePath) throws -> NotePath) {
        report {
            let next = list.neighbor(of: path)
            _ = try move(path)
            open(next)
        }
    }

    @objc func showInFinder(_ sender: Any?) {
        guard let selected else { return }
        NSWorkspace.shared.activateFileViewerSelecting([library.store.url(for: selected)])
    }

    @objc func emptyTrash(_ sender: Any?) {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = "Empty BetterNotes' trash?"
        alert.informativeText = "The notes move to the Mac's Trash, where you can still get them back."
        alert.addButton(withTitle: "Empty Trash")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .alertFirstButtonReturn else { return }
            report {
                if self.selected?.area == .trash { self.open(nil) }
                try self.library.store.emptyTrash()
            }
        }
    }

    /// Runs file work, then brings the list up to date.
    private func report(_ work: () throws -> Void) {
        do { try work() } catch {
            let alert = NSAlert(error: error)
            if let window { alert.beginSheetModal(for: window) }
        }
        Task { await library.refresh() }
    }

    private func isEnabled(_ action: Selector?) -> Bool {
        switch action {
        case #selector(trashNote(_:)): selected?.area == .library
        case #selector(restoreNote(_:)): selected?.area == .trash
        case #selector(showInFinder(_:)): selected != nil
        case #selector(emptyTrash(_:)): library.snapshot.notes.keys.contains { $0.area == .trash }
        default: true
        }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool { isEnabled(item.action) }
    func validateToolbarItem(_ item: NSToolbarItem) -> Bool { isEnabled(item.action) }

    // MARK: Toolbar

    private static let newNoteItem = NSToolbarItem.Identifier("newNote")

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.toggleSidebar, .sidebarTrackingSeparator, .flexibleSpace, Self.newNoteItem]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(
        _ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        guard id == Self.newNoteItem else { return nil }
        let item = NSToolbarItem(itemIdentifier: id)
        item.label = "New Note"
        item.toolTip = "New Note (⌘N)"
        item.image = NSImage(systemSymbolName: "square.and.pencil", accessibilityDescription: "New Note")
        item.action = #selector(newNote(_:))
        item.target = self
        item.isBordered = true
        return item
    }
}
