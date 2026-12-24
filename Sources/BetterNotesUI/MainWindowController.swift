import AppKit
import BetterNotesCore

final class MainWindowController: NSWindowController, NSToolbarDelegate, NSMenuDelegate, NSMenuItemValidation,
    NSToolbarItemValidation {
    let library: LibraryModel
    let sidebar = SidebarViewController()
    let list = NoteListViewController()
    let editor: EditorViewController
    private(set) var selected: NotePath? {
        didSet {
            if remembersLayout, let selected, selected.area == .library, selected != oldValue {
                UserDefaults.standard.set(selected.relativePath, forKey: "lastNote")
            }
        }
    }
    private var hasLoaded = false
    private var remembersLayout = false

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
        split.splitViewItems.forEach { $0.titlebarSeparatorStyle = .none }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1160, height: 740),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.title = "BetterNotes"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.minSize = NSSize(width: 800, height: 420)
        window.contentViewController = split
        window.setContentSize(NSSize(width: 1160, height: 740))
        window.center()
        super.init(window: window)

        if remembersLayout, let saved = ViewMode(rawValue: UserDefaults.standard.integer(forKey: "viewMode")) {
            editor.mode = saved
        }
        self.remembersLayout = remembersLayout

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
        editor.metadata.knownTags = { [weak library] in library?.snapshot.tags ?? [] }
        list.fileURL = { [weak library] in library?.store.url(for: $0) }
        list.table.menu = NSMenu()
        list.table.menu?.items = makeNoteItems(moveMenu: self)
        sidebar.outline.menu = makeSidebarMenu()
        sidebar.onRename = { [weak self] in self?.rename($0, to: $1) }
        sidebar.onDrop = { [weak self] in self?.drop($0, on: $1) }
        editor.findMovedFile = { [weak library] in library?.snapshot.note(withFileNumber: $0)?.path }
    }

    required init?(coder: NSCoder) { fatalError("Built in code") }

    func start() { library.start() }

    // MARK: Keeping the panes in step

    private func libraryChanged() {
        sidebar.show(library.snapshot)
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
        if selectFirst, !notes.contains(where: { $0.path == selected }) { open(firstNote(in: notes)) }
        let emptyMessage = library.problem ?? (
            isSearching ? "No notes match." : !library.hasScanned ? "" :
            sidebar.selection == .trash ? "The trash is empty." : "No notes here yet.")
        list.show(notes, selected: selected, emptyMessage: emptyMessage, refreshesExcerpts: refreshesExcerpts)
    }

    /// At launch, the note that was open last time. Otherwise the first in the list.
    private func firstNote(in notes: [NoteSummary]) -> NotePath? {
        if !hasLoaded, remembersLayout, let last = UserDefaults.standard.string(forKey: "lastNote").flatMap({ NotePath($0) }),
           notes.contains(where: { $0.path == last }) { return last }
        return notes.first?.path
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
        // The new note belongs to whatever is being looked at.
        var notebook = NotebookPath.root
        var header = FrontMatter()
        header.created = Date()
        switch sidebar.selection {
        case .notebook(let current): notebook = current
        case .tag(let tag): header.tags = [tag]
        case .status(let status): header.status = status
        case .allNotes, .trash: break
        }
        report {
            if editor.mode == .preview { setMode(.edit) }
            open(try library.store.create(title: "Untitled", in: notebook, header: header))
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

    @objc func togglePin(_ sender: Any?) { editor.changeHeader { $0.pinned.toggle() } }

    @objc func setStatus(_ sender: NSMenuItem) {
        editor.changeHeader { $0.status = NoteStatus.allCases[sender.tag] }
    }

    @objc func editTags(_ sender: Any?) { window?.makeFirstResponder(editor.metadata.tags) }

    @objc func moveNote(_ sender: NSMenuItem) {
        guard let selected, let notebook = sender.representedObject as? NotebookPath else { return }
        move(selected, to: notebook)
    }

    private func move(_ path: NotePath, to notebook: NotebookPath) {
        let isOpen = path == selected
        guard editor.prepareToLeave() else { return }
        report {
            // Saving may have renamed the open note.
            let new = try library.store.move(isOpen ? selected ?? path : path, to: notebook)
            if isOpen { editor.fileMoved(to: new) }
        }
    }

    /// Reached when neither the editor nor the preview has focus, for example from the note list.
    @objc func performFindPanelAction(_ sender: Any?) {
        guard selected != nil else { return NSSound.beep() }
        let view: NSTextView = editor.mode == .preview ? editor.preview?.textView ?? editor.textView : editor.textView
        window?.makeFirstResponder(view)
        view.performFindPanelAction(sender)
    }

    // MARK: Preview

    @objc func togglePreview(_ sender: Any?) { setMode(editor.mode == .preview ? .edit : .preview) }
    @objc func toggleSideBySide(_ sender: Any?) { setMode(editor.mode == .both ? .edit : .both) }
    @objc private func modeChosen(_ sender: NSToolbarItemGroup) { setMode(ViewMode(rawValue: sender.selectedIndex) ?? .edit) }

    private func setMode(_ mode: ViewMode) {
        editor.mode = mode
        modeItem?.selectedIndex = mode.rawValue
        if remembersLayout { UserDefaults.standard.set(mode.rawValue, forKey: "viewMode") }
    }

    private var modeItem: NSToolbarItemGroup? {
        window?.toolbar?.items.first { $0.itemIdentifier == Self.modeItem } as? NSToolbarItemGroup
    }

    // MARK: Notebooks

    @objc func newNotebook(_ sender: Any?) { createNotebook(in: .root) }

    @objc func newNotebookInside(_ sender: Any?) { createNotebook(in: sidebar.targetNotebook ?? .root) }

    private func createNotebook(in parent: NotebookPath) {
        report {
            let notebook = try library.store.createNotebook(named: "New Notebook", in: parent)
            Task {
                await library.refresh()
                sidebar.startRenaming(notebook)
            }
        }
    }

    @objc func renameNotebook(_ sender: Any?) {
        if let notebook = sidebar.targetNotebook { sidebar.startRenaming(notebook) }
    }

    private func rename(_ notebook: NotebookPath, to name: String) {
        relocate(notebook) { try library.store.renameNotebook(notebook, to: name) }
    }

    private func relocate(_ notebook: NotebookPath, _ work: () throws -> NotebookPath) {
        guard editor.prepareToLeave() else { return }
        report {
            let new = try work()
            sidebar.moved(notebook, to: new)
            if let selected, selected.area == .library, notebook.contains(selected.notebook),
               let path = NotePath(notebook: selected.notebook.following(notebook, to: new), fileName: selected.fileName) {
                editor.fileMoved(to: path)
            }
        }
    }

    @objc func trashNotebook(_ sender: Any?) {
        if let notebook = sidebar.targetNotebook { confirmTrash(notebook) }
    }

    private func confirmTrash(_ notebook: NotebookPath) {
        let count = library.notes(in: .notebook(notebook)).count
        guard count > 0, let window else { return trash(notebook) }
        let alert = NSAlert()
        alert.messageText = "Move “\(notebook.name)” to the trash?"
        alert.informativeText = count == 1 ? "The note in it moves too." : "The \(count) notes in it move too."
        alert.addButton(withTitle: "Move to Trash")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [weak self] response in
            if response == .alertFirstButtonReturn { self?.trash(notebook) }
        }
    }

    func trash(_ notebook: NotebookPath) {
        guard editor.prepareToLeave() else { return }
        report {
            try library.store.moveToTrash(notebook)
            if let selected, selected.area == .library, notebook.contains(selected.notebook) { open(nil) }
        }
    }

    func drop(_ dragged: DragItem, on target: SidebarItem) {
        switch (dragged, target) {
        case (.note(let path), .notebook(let notebook)): move(path, to: notebook)
        case (.note(let path), .allNotes): move(path, to: .root)
        case (.note(let path), .trash) where path == selected: trashNote(nil)
        case (.note(let path), .trash): report { _ = try library.store.moveToTrash(path) }
        case (.notebook(let path), .notebook(let parent)):
            relocate(path) { try library.store.moveNotebook(path, to: parent) }
        case (.notebook(let path), .allNotes): relocate(path) { try library.store.moveNotebook(path, to: .root) }
        case (.notebook(let path), .trash): confirmTrash(path)
        default: break
        }
    }

    /// Fills the "Move to" menu just before it opens.
    func menuNeedsUpdate(_ menu: NSMenu) {
        let notebooks = library.snapshot.notebooks.sorted {
            $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending
        }
        menu.items = ([.root] + notebooks).map { notebook in
            let item = NSMenuItem(
                title: notebook == .root ? "No Notebook" : notebook.name, action: #selector(moveNote(_:)), keyEquivalent: "")
            item.indentationLevel = max(0, notebook.components.count - 1)
            item.representedObject = notebook
            item.state = selected?.notebook == notebook ? .on : .off
            return item
        }
        if !notebooks.isEmpty { menu.insertItem(.separator(), at: 1) }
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
        case #selector(trashNote(_:)), #selector(togglePin(_:)), #selector(setStatus(_:)), #selector(editTags(_:)),
             #selector(moveNote(_:)):
            selected?.area == .library
        case #selector(renameNotebook(_:)), #selector(trashNotebook(_:)), #selector(newNotebookInside(_:)):
            sidebar.targetNotebook != nil
        case #selector(restoreNote(_:)): selected?.area == .trash
        case #selector(showInFinder(_:)): selected != nil
        case #selector(emptyTrash(_:)): library.snapshot.notes.keys.contains { $0.area == .trash }
        default: true
        }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let header = editor.session?.header
        if item.action == #selector(togglePin(_:)) { item.title = header?.pinned == true ? "Unpin" : "Pin" }
        if item.action == #selector(setStatus(_:)) {
            item.state = NoteStatus.allCases[item.tag] == header?.status ? .on : .off
        }
        if item.action == #selector(togglePreview(_:)) { item.state = editor.mode == .preview ? .on : .off }
        if item.action == #selector(toggleSideBySide(_:)) { item.state = editor.mode == .both ? .on : .off }
        return isEnabled(item.action)
    }

    func validateToolbarItem(_ item: NSToolbarItem) -> Bool { isEnabled(item.action) }

    // MARK: Toolbar

    private static let newNoteItem = NSToolbarItem.Identifier("newNote")
    private static let modeItem = NSToolbarItem.Identifier("viewMode")

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.toggleSidebar, .sidebarTrackingSeparator, .flexibleSpace, Self.modeItem, Self.newNoteItem]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(
        _ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        if id == Self.modeItem {
            func image(_ symbol: String, _ name: String) -> NSImage {
                NSImage(systemSymbolName: symbol, accessibilityDescription: name)!
            }
            let group = NSToolbarItemGroup(
                itemIdentifier: id, images: [
                    image("pencil", "Editor"), image("rectangle.split.2x1", "Side by Side"), image("eye", "Preview"),
                ], selectionMode: .selectOne, labels: ["Editor", "Side by Side", "Preview"],
                target: self, action: #selector(modeChosen(_:)))
            group.label = "View"
            group.selectedIndex = editor.mode.rawValue
            for (item, tip) in zip(group.subitems, ["Editor", "Side by Side (⌥⌘P)", "Preview (⇧⌘P)"]) { item.toolTip = tip }
            return group
        }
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
