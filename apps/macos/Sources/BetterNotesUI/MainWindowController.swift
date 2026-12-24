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
    /// The selected notes, when there is more than one. Then no note is open.
    private(set) var several: [NotePath] = []
    /// Until a newer list arrives, moved notes seem to be missing.
    private var severalRevision = 0
    /// Where the open note is in the list.
    private var openRow: Int?
    var history = NoteHistory()
    var quickOpenPanel: QuickOpenPanel?
    private var hasLoaded = false
    private var remembersLayout = false

    init(library: LibraryModel, remembersLayout: Bool) {
        self.library = library
        editor = EditorViewController(store: library.store)

        let split = NSSplitViewController()
        let sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebar)
        sidebarItem.minimumThickness = 190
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
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        // Also shows around the sidebar, so it matches the list beside it.
        window.backgroundColor = Theme.list
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.minSize = NSSize(width: 830, height: 420)
        window.contentViewController = split
        window.setContentSize(NSSize(width: 1160, height: 740))
        window.center()
        super.init(window: window)

        if remembersLayout, let saved = ViewMode(rawValue: UserDefaults.standard.integer(forKey: "viewMode")) {
            editor.mode = saved
            library.order = ListOrder(rawValue: UserDefaults.standard.integer(forKey: "listOrder")) ?? .edited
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
        list.onSelectSeveral = { [weak self] in self?.select($0) }
        editor.onPathChange = { [weak self] new in
            guard let self else { return }
            if let old = selected, let new { history.update { $0 == old ? new : $0 } }
            selected = new
            showList()
        }
        editor.metadata.notebook.choices.delegate = self
        editor.metadata.status.choices.items = makeStatusItems()
        editor.several.move.choices.delegate = self
        editor.several.onTags = { [weak self] new in
            self?.changeHeaders { $0.tags += new.filter { [tags = $0.tags] in !tags.contains($0) } }
        }
        editor.onFilesChanged = { [weak library] in Task { await library?.refresh() } }
        editor.metadata.knownTags = { [weak library] in library?.snapshot.tags ?? [] }
        list.fileURL = { [weak library] in library?.store.url(for: $0) }
        list.table.menu = NSMenu()
        list.table.menu?.items = makeNoteItems(moveMenu: self)
        sidebar.outline.menu = makeSidebarMenu()
        sidebar.onRename = { [weak self] in self?.rename($0, to: $1) }
        sidebar.onDrop = { [weak self] in self?.drop($0, on: $1) ?? false }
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
        var notes = library.results ?? library.notes(in: sidebar.selection)
        dropMissing(from: notes)
        let count = notes.count
        keepOpenNote(in: &notes, isNewList: selectFirst)
        window?.title = isSearching ? "Search Results" : sidebar.selection.name
        window?.subtitle = !library.hasScanned && notes.isEmpty ? "" : count == 1 ? "1 note" : "\(count.formatted()) notes"
        list.showsCreationDate = library.order == .created && !isSearching
        if selectFirst, !notes.contains(where: { $0.path == selected }) { open(firstNote(in: notes)) }
        if notes.isEmpty { explainEmptyList(isSearching: isSearching) }
        editor.emptyMessage = notes.isEmpty ? "" : "Select a note, or press ⌘N to write one."
        openRow = notes.firstIndex { $0.path == selected } ?? openRow
        list.show(notes, selected: targets, refreshesExcerpts: refreshesExcerpts)
    }

    /// A note that stops belonging here, for example because it was just completed, stays listed until another
    /// is opened. Otherwise it would vanish from the list while still being written in.
    private func keepOpenNote(in notes: inout [NoteSummary], isNewList: Bool) {
        guard let selected, let note = library.snapshot.notes[selected] else {
            if selected == nil { openRow = nil }
            return
        }
        if let row = notes.firstIndex(where: { $0.path == selected }) {
            openRow = row
        } else if isNewList || !library.query.isEmpty {
            openRow = nil
        } else if let openRow {
            notes.insert(note, at: min(openRow, notes.count))
        }
    }

    private func explainEmptyList(isSearching: Bool) {
        let empty = list.empty
        if let problem = library.problem { return empty.show(problem, symbol: "exclamationmark.triangle") }
        if isSearching {
            return empty.show("No notes match", hint: "Check the spelling, or try fewer words.", symbol: "magnifyingglass")
        }
        guard library.hasScanned else { return empty.show("") }
        switch sidebar.selection {
        case .allNotes: empty.show("No notes yet", symbol: "note.text", newNote: "New Note")
        case .notebook: empty.show("This notebook is empty", hint: "Write a note in it, or drag notes onto it.", symbol: "folder", newNote: "New Note")
        case .tag: empty.show("No notes with this tag", symbol: "tag")
        case .trash: empty.show("Trash is empty", symbol: "trash")
        case .status(let status):
            empty.show(
                "No notes are \(status.label.lowercased())",
                hint: "Open a note and choose a status under its title, or drag it from All Notes onto “\(status.label)”.",
                symbol: "circle.dashed", newNote: "New \(status.label) Note")
        }
    }

    /// At launch, the note that was open last time. Otherwise the first in the list.
    private func firstNote(in notes: [NoteSummary]) -> NotePath? {
        if !hasLoaded, remembersLayout, let last = UserDefaults.standard.string(forKey: "lastNote").flatMap({ NotePath($0) }),
           notes.contains(where: { $0.path == last }) { return last }
        return notes.first?.path
    }

    private func open(_ path: NotePath?, revealsMatch: Bool = false) {
        if editor.open(path) {
            several = []
            editor.showsSeveral = false
            if path != selected { openRow = list.notes.firstIndex { $0.path == path } }
            selected = path
            if let path { history.visit(path) }
            if revealsMatch, !library.query.isEmpty { editor.reveal(library.query.bodyText) }
        } else {
            // The last note couldn't be saved, so stay on it.
            list.select(targets)
        }
    }

    /// Opens a note wherever it is, switching to a list that has it.
    func go(to path: NotePath) {
        if !list.notes.contains(where: { $0.path == path }) {
            list.clearSearch()
            sidebar.select(path.area == .trash ? .trash : .allNotes)
        }
        open(path)
        showList()
    }

    func show(_ item: SidebarItem) {
        list.clearSearch()
        sidebar.select(item)
        showList(selectFirst: true)
    }

    // MARK: Several notes at once

    /// The notes a command applies to.
    private var targets: [NotePath] { several.isEmpty ? selected.map { [$0] } ?? [] : several }

    private func select(_ paths: [NotePath]) {
        guard let paths = settled(paths), editor.open(nil) else { return list.select(targets) }
        selected = nil
        several = paths
        severalRevision = library.snapshot.revision
        showSeveral()
        list.select(several)
    }

    private func showSeveral() {
        editor.showsSeveral = !several.isEmpty
        let notes = several.map { library.snapshot.notes[$0] }
        editor.several.show(
            count: several.count, areAllPinned: notes.allSatisfy { $0?.pinned == true },
            isTrash: several.first?.area == .trash)
    }

    /// Forgets selected notes that are no longer in the list.
    private func dropMissing(from notes: [NoteSummary]) {
        guard !several.isEmpty else { return }
        let listed = Set(notes.lazy.map(\.path))
        // A note that was just moved isn't known by its new path yet. Any other that isn't shown must go,
        // or commands would change notes nobody can see.
        let isNew = library.snapshot.revision > severalRevision
        let old = several.count
        several.removeAll { !listed.contains($0) && (isNew || exists($0)) }
        guard isNew || several.count != old else { return }
        if several.count > 1 { showSeveral() } else { open(several.first ?? notes.first?.path) }
    }

    /// Saves the open note, which may rename it, and returns the paths as they are now. Nil if it couldn't be saved.
    private func settled(_ paths: [NotePath]) -> [NotePath]? {
        let old = selected
        guard editor.prepareToLeave() else { return nil }
        return paths.map { $0 == old ? selected ?? $0 : $0 }
    }

    private struct PartlyDone: LocalizedError {
        let done: Int, total: Int, problem: any Error
        var errorDescription: String? { "\(done) of \(total) notes were changed." }
        var recoverySuggestion: String? { problem.localizedDescription }
    }

    /// Does as many as it can, then reports the first problem.
    private func forEach(_ paths: [NotePath], _ work: (NotePath) throws -> Void) throws {
        var problem: (any Error)?
        var done = 0
        for path in paths {
            do {
                try work(path)
                done += 1
            } catch { problem = problem ?? error }
        }
        if let problem { throw done == 0 ? problem : PartlyDone(done: done, total: paths.count, problem: problem) }
    }

    private func changeHeaders(_ change: (inout FrontMatter) -> Void) { changeHeaders(of: targets, change) }

    @discardableResult
    private func changeHeaders(of paths: [NotePath], _ change: (inout FrontMatter) -> Void) -> Bool {
        // The open note may have unsaved text, so the editor changes that one.
        if let selected, paths == [selected] {
            editor.changeHeader(change)
            return editor.session?.state == .clean
        }
        guard paths.allSatisfy({ $0.area == .library }), let paths = settled(paths) else { return false }
        return report { try forEach(paths) { try library.store.changeHeader(of: $0, change) } }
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
            .font: NSFont.systemFont(ofSize: 12), .foregroundColor: Theme.support,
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
        sidePanes.last?.isCollapsed = false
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
        if targets.first?.area == .library { trash(targets) }
    }

    @discardableResult
    private func trash(_ paths: [NotePath]) -> Bool { moveAway(paths) { try library.store.moveToTrash($0) } }

    @objc func restoreNote(_ sender: Any?) {
        if targets.first?.area == .trash { moveAway(targets) { try library.store.restore($0) } }
    }

    @discardableResult
    private func moveAway(_ paths: [NotePath], _ move: (NotePath) throws -> NotePath) -> Bool {
        guard let paths = settled(paths) else { return false }
        return report {
            let next = list.neighbor(of: Set(paths))
            var moved = Set<NotePath>()
            defer { if !moved.isDisjoint(with: targets) { open(next) } }
            try forEach(paths) {
                _ = try move($0)
                moved.insert($0)
            }
        }
    }

    @objc func duplicateNote(_ sender: Any?) {
        guard let selected, selected.area == .library, editor.prepareToLeave() else { return }
        report {
            let path = self.selected ?? selected
            let note = NoteDocument(text: try library.store.read(path).text)
            var header = note.header
            header.created = Date()
            header.pinned = false
            open(try library.store.create(
                title: "\(note.header.title ?? path.stem) copy", in: path.notebook, body: note.body, header: header))
            editor.focusTitle()
        }
    }

    @objc func togglePin(_ sender: Any?) {
        let pins = !areAllPinned
        changeHeaders { $0.pinned = pins }
    }

    private var areAllPinned: Bool {
        several.isEmpty ? editor.session?.header.pinned == true
            : several.allSatisfy { library.snapshot.notes[$0]?.pinned == true }
    }

    @objc func setStatus(_ sender: NSMenuItem) {
        changeHeaders { $0.status = NoteStatus.allCases[sender.tag] }
    }

    @objc func editTags(_ sender: Any?) {
        window?.makeFirstResponder(several.isEmpty ? editor.metadata.tags : editor.several.tags)
    }

    @objc func moveNote(_ sender: NSMenuItem) {
        if let notebook = sender.representedObject as? NotebookPath { move(targets, to: notebook) }
    }

    @discardableResult
    private func move(_ paths: [NotePath], to notebook: NotebookPath) -> Bool {
        guard let paths = settled(paths) else { return false }
        return report {
            defer { severalRevision = library.snapshot.revision }
            try forEach(paths) { path in
                let new = try library.store.move(path, to: notebook)
                if path == selected { return editor.fileMoved(to: new) }
                history.update { $0 == path ? new : $0 }
                several = several.map { $0 == path ? new : $0 }
            }
        }
    }

    // MARK: Order and focus

    @objc func sortNotes(_ sender: NSMenuItem) {
        library.order = ListOrder(rawValue: sender.tag) ?? .edited
        if remembersLayout { UserDefaults.standard.set(library.order.rawValue, forKey: "listOrder") }
        showList()
        // Rows show the date they are sorted by.
        list.table.reloadData()
        list.select(targets)
        if let row = list.table.selectedRowIndexes.first { list.table.scrollRowToVisible(row) }
    }

    private var sidePanes: ArraySlice<NSSplitViewItem> {
        ((contentViewController as? NSSplitViewController)?.splitViewItems ?? []).prefix(2)
    }
    private var isFocused: Bool { sidePanes.allSatisfy(\.isCollapsed) }

    /// Hides everything but the note, or brings it back.
    @objc func toggleFocus(_ sender: Any?) {
        let hides = !isFocused
        for pane in sidePanes { pane.isCollapsed = hides }
        if hides, let view = editor.mode == .preview ? editor.preview?.textView : editor.textView {
            window?.makeFirstResponder(view)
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

    @objc func addSampleNotes(_ sender: Any?) {
        report {
            try library.store.addSampleNotes()
            Task {
                await library.refresh()
                show(.notebook(SampleNotes.notebook))
                go(to: SampleNotes.welcome)
            }
        }
    }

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

    @discardableResult
    private func relocate(_ notebook: NotebookPath, _ work: () throws -> NotebookPath) -> Bool {
        guard editor.prepareToLeave() else { return false }
        return report {
            let new = try work()
            sidebar.moved(notebook, to: new)
            history.update {
                $0.area == .library
                    ? NotePath(notebook: $0.notebook.following(notebook, to: new), fileName: $0.fileName) ?? $0 : $0
            }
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

    /// Returns false if nothing was changed, so that what was dragged slides back.
    @discardableResult
    func drop(_ dragged: [DragItem], on target: SidebarItem) -> Bool {
        let notes = dragged.compactMap { if case .note(let path) = $0 { path } else { nil } }
        guard let first = dragged.first else { return false }
        switch (first, target) {
        case (.note, .notebook(let notebook)): return move(notes, to: notebook)
        case (.note, .allNotes): return move(notes, to: .root)
        case (.note, .trash): return trash(notes)
        case (.note, .status(let status)): return changeHeaders(of: notes) { $0.status = status }
        case (.note, .tag(let tag)): return changeHeaders(of: notes) { if !$0.tags.contains(tag) { $0.tags.append(tag) } }
        case (.notebook(let path), .notebook(let parent)):
            return relocate(path) { try library.store.moveNotebook(path, to: parent) }
        case (.notebook(let path), .allNotes): return relocate(path) { try library.store.moveNotebook(path, to: .root) }
        case (.notebook(let path), .trash):
            confirmTrash(path)
            return true
        default: return false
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
            item.state = !targets.isEmpty && targets.allSatisfy { $0.notebook == notebook } ? .on : .off
            return item
        }
        if !notebooks.isEmpty { menu.insertItem(.separator(), at: 1) }
    }

    @objc func showInFinder(_ sender: Any?) {
        guard !targets.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(targets.map(library.store.url))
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
                if self.targets.first?.area == .trash { self.open(nil) }
                try self.library.store.emptyTrash()
            }
        }
    }

    /// Runs file work, then brings the list up to date.
    /// Returns whether at least part of it was done.
    @discardableResult
    private func report(_ work: () throws -> Void) -> Bool {
        defer { Task { await library.refresh() } }
        do {
            try work()
            return true
        } catch {
            let alert = NSAlert(error: error)
            if let window { alert.beginSheetModal(for: window) }
            return error is PartlyDone
        }
    }

    private func isEnabled(_ action: Selector?) -> Bool {
        switch action {
        case #selector(trashNote(_:)), #selector(togglePin(_:)), #selector(setStatus(_:)), #selector(editTags(_:)),
             #selector(moveNote(_:)):
            targets.first?.area == .library
        case #selector(duplicateNote(_:)): selected?.area == .library
        case #selector(quickOpenHeadings(_:)): selected != nil
        // Search results are ordered by how well they match.
        case #selector(sortNotes(_:)): library.query.isEmpty
        case #selector(goBack(_:)): history.next(-1, where: exists) != nil
        case #selector(goForward(_:)): history.next(1, where: exists) != nil
        case #selector(renameNotebook(_:)), #selector(trashNotebook(_:)), #selector(newNotebookInside(_:)):
            sidebar.targetNotebook != nil
        case #selector(restoreNote(_:)): targets.first?.area == .trash
        case #selector(showInFinder(_:)): !targets.isEmpty
        case #selector(emptyTrash(_:)): library.snapshot.notes.keys.contains { $0.area == .trash }
        default: true
        }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(togglePin(_:)) { item.title = areAllPinned ? "Unpin" : "Pin" }
        if item.action == #selector(setStatus(_:)) {
            let wanted = NoteStatus.allCases[item.tag]
            item.state = (several.isEmpty ? editor.session?.header.status == wanted
                : several.allSatisfy { library.snapshot.notes[$0]?.status == wanted }) ? .on : .off
        }
        if item.action == #selector(sortNotes(_:)) { item.state = item.tag == library.order.rawValue ? .on : .off }
        if item.action == #selector(toggleFocus(_:)) { item.state = isFocused ? .on : .off }
        if item.action == #selector(togglePreview(_:)) { item.state = editor.mode == .preview ? .on : .off }
        if item.action == #selector(toggleSideBySide(_:)) { item.state = editor.mode == .both ? .on : .off }
        return isEnabled(item.action)
    }

    func validateToolbarItem(_ item: NSToolbarItem) -> Bool { isEnabled(item.action) }

    // MARK: Toolbar

    private static let newNoteItem = NSToolbarItem.Identifier("newNote")
    private static let modeItem = NSToolbarItem.Identifier("viewMode")
    private static let sortItem = NSToolbarItem.Identifier("sort")
    private static let listSeparator = NSToolbarItem.Identifier("listSeparator")

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.toggleSidebar, .sidebarTrackingSeparator, .flexibleSpace, Self.sortItem, Self.listSeparator, .flexibleSpace,
         Self.modeItem, Self.newNoteItem]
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
        if id == Self.listSeparator, let split = contentViewController as? NSSplitViewController {
            return NSTrackingSeparatorToolbarItem(identifier: id, splitView: split.splitView, dividerIndex: 1)
        }
        if id == Self.sortItem {
            let item = NSMenuToolbarItem(itemIdentifier: id)
            item.label = "Sort"
            item.toolTip = "Sort notes"
            item.image = NSImage(systemSymbolName: "arrow.up.arrow.down", accessibilityDescription: "Sort notes")
            item.showsIndicator = false
            item.menu.items = makeSortItems()
            return item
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
