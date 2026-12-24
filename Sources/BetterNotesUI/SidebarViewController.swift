import AppKit
import BetterNotesCore

final class SidebarViewController: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate, NSTextFieldDelegate {
    var onSelect: (SidebarItem) -> Void = { _ in }
    var onRename: (NotebookPath, String) -> Void = { _, _ in }
    var onDrop: (DragItem, SidebarItem) -> Void = { _, _ in }
    private(set) var selection = SidebarItem.allNotes

    private final class Node {
        enum Content: Equatable { case heading(String), item(SidebarItem) }
        let content: Content
        var children: [Node]
        init(_ content: Content, _ children: [Node] = []) {
            self.content = content
            self.children = children
        }
        var item: SidebarItem? { if case .item(let item) = content { item } else { nil } }
        var notebook: NotebookPath? { if case .notebook(let path) = item { path } else { nil } }
    }

    private struct Contents: Equatable {
        var notebooks: Set<NotebookPath>
        var statuses: Set<NoteStatus>
        var tags: [String]
    }

    let outline = NSOutlineView()
    private var roots: [Node] = []
    private var contents: Contents?
    private var waiting: LibrarySnapshot?
    private var isRenaming: Bool {
        let editor = view.window?.firstResponder as? NSTextView
        return (editor?.delegate as? NSView)?.isDescendant(of: outline) == true
    }
    private var expanded: Set<NotebookPath> = []
    private var isUpdating = false
    /// While searching all notes, nothing here is highlighted.
    var isMuted = false {
        didSet {
            guard isMuted != oldValue else { return }
            isUpdating = true
            if isMuted { outline.deselectAll(nil) } else { select(selection) }
            isUpdating = false
        }
    }

    /// The notebook a command applies to: the one right-clicked, or else the selected one.
    var targetNotebook: NotebookPath? {
        if outline.clickedRow >= 0 { return node(outline.clickedRow)?.notebook }
        if case .notebook(let path) = selection { return path }
        return nil
    }

    override func loadView() {
        outline.addTableColumn(NSTableColumn(identifier: .init("name")))
        outline.outlineTableColumn = outline.tableColumns[0]
        outline.headerView = nil
        outline.style = .sourceList
        outline.floatsGroupRows = false
        outline.dataSource = self
        outline.delegate = self
        outline.registerForDraggedTypes([DragItem.noteType, DragItem.notebookType])
        outline.setAccessibilityLabel("Notebooks and tags")
        let scroll = NSScrollView()
        scroll.documentView = outline
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        view = scroll
        show(LibrarySnapshot())
    }

    // MARK: Contents

    func show(_ snapshot: LibrarySnapshot) {
        let new = Contents(
            notebooks: snapshot.notebooks, statuses: snapshot.statuses.subtracting([.none]), tags: snapshot.tags)
        // Rebuilding would end a rename in progress, so wait until it's done.
        waiting = isRenaming ? snapshot : nil
        guard new != contents, !isRenaming else { return }
        contents = new

        var nodes: [NotebookPath: Node] = [:]
        var top: [Node] = []
        // Shorter paths first, so every parent exists before its children.
        for notebook in new.notebooks.sorted(by: {
            $0.components.count != $1.components.count ? $0.components.count < $1.components.count
                : $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }) {
            let node = Node(.item(.notebook(notebook)))
            nodes[notebook] = node
            if let parent = notebook.parent.flatMap({ nodes[$0] }) { parent.children.append(node) } else { top.append(node) }
        }
        func section(_ title: String, _ children: [Node]) -> [Node] {
            children.isEmpty ? [] : [Node(.heading(title), children)]
        }
        roots = [Node(.item(.allNotes)), Node(.item(.trash))]
            + section("Notebooks", top)
            + section("Status", NoteStatus.allCases.filter(new.statuses.contains).map { Node(.item(.status($0))) })
            + section("Tags", new.tags.map { Node(.item(.tag($0))) })

        isUpdating = true
        outline.reloadData()
        for node in roots where node.item == nil { outline.expandItem(node) }
        for notebook in expanded.sorted(by: { $0.components.count < $1.components.count }) {
            if let node = nodes[notebook] { outline.expandItem(node) }
        }
        isUpdating = false
        if !select(selection) {
            select(.allNotes)
            onSelect(.allNotes)
        }
    }

    private func node(_ row: Int) -> Node? { outline.item(atRow: row) as? Node }

    private func row(of item: SidebarItem) -> Int? {
        (0..<outline.numberOfRows).first { node($0)?.item == item }
    }

    /// Highlights an item without reporting it as a choice. Fails if it's no longer there.
    @discardableResult
    func select(_ item: SidebarItem) -> Bool {
        if case .notebook(let notebook) = item, contents?.notebooks.contains(notebook) == true { reveal(notebook) }
        guard let row = row(of: item) else { return false }
        selection = item
        guard !isMuted else { return true }
        let wasUpdating = isUpdating
        isUpdating = true
        outline.selectRowIndexes([row], byExtendingSelection: false)
        isUpdating = wasUpdating
        return true
    }

    /// Opens the notebooks around this one.
    private func reveal(_ notebook: NotebookPath) {
        guard let parent = notebook.parent, !parent.components.isEmpty else { return }
        reveal(parent)
        guard let row = row(of: .notebook(parent)), let node = node(row), !outline.isItemExpanded(node) else { return }
        outline.expandItem(node)
        expanded.insert(parent)
    }

    /// Keeps the selection and open folders when a notebook gets a new path.
    func moved(_ old: NotebookPath, to new: NotebookPath) {
        expanded = Set(expanded.map { $0.following(old, to: new) })
        if case .notebook(let path) = selection { selection = .notebook(path.following(old, to: new)) }
    }

    func startRenaming(_ notebook: NotebookPath) {
        reveal(notebook)
        guard let row = row(of: .notebook(notebook)) else { return }
        outline.scrollRowToVisible(row)
        outline.editColumn(0, row: row, with: nil, select: true)
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard let field = notification.object as? NSTextField, let notebook = node(outline.row(for: field))?.notebook
        else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        field.stringValue = notebook.name
        if !name.isEmpty, name != notebook.name { onRename(notebook, name) }
        // The field is still being edited until this returns.
        DispatchQueue.main.async { [weak self] in
            if let self, let waiting { show(waiting) }
        }
    }

    // MARK: Outline

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        (item as? Node)?.children.count ?? roots.count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        (item as? Node)?.children[index] ?? roots[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        !(item as! Node).children.isEmpty
    }

    func outlineView(_ outlineView: NSOutlineView, isGroupItem item: Any) -> Bool { (item as! Node).item == nil }
    func outlineView(_ outlineView: NSOutlineView, shouldShowOutlineCellForItem item: Any) -> Bool { (item as! Node).item != nil }
    func outlineView(_ outlineView: NSOutlineView, shouldCollapseItem item: Any) -> Bool { (item as! Node).item != nil }
    func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool { (item as! Node).item != nil }

    func outlineView(_ outlineView: NSOutlineView, viewFor column: NSTableColumn?, item: Any) -> NSView? {
        let node = item as! Node
        let id = NSUserInterfaceItemIdentifier(node.item == nil ? "heading" : "item")
        let cell = outline.makeView(withIdentifier: id, owner: nil) as? NSTableCellView ?? makeCell(id)
        cell.textField?.isEditable = node.notebook != nil
        guard let item = node.item else {
            if case .heading(let title) = node.content { cell.textField?.stringValue = title }
            return cell
        }
        let (name, image): (String, NSImage?) = switch item {
        case .allNotes: ("All Notes", symbol("note.text"))
        case .trash: ("Trash", symbol("trash"))
        case .notebook(let notebook): (notebook.name, symbol("folder"))
        case .status(let status): (status.label, status.image)
        case .tag(let tag): (tag, symbol("tag"))
        }
        cell.textField?.stringValue = name
        cell.imageView?.image = image
        return cell
    }

    private func symbol(_ name: String) -> NSImage? { NSImage(systemSymbolName: name, accessibilityDescription: nil) }

    private func makeCell(_ id: NSUserInterfaceItemIdentifier) -> NSTableCellView {
        let cell = NSTableCellView()
        cell.identifier = id
        let label = NSTextField(labelWithString: "")
        label.lineBreakMode = .byTruncatingTail
        label.delegate = self
        label.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(label)
        cell.textField = label
        var leading = cell.leadingAnchor
        if id.rawValue == "item" {
            let image = NSImageView()
            image.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(image)
            cell.imageView = image
            NSLayoutConstraint.activate([
                image.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                image.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                image.widthAnchor.constraint(equalToConstant: 18),
            ])
            leading = image.trailingAnchor
        }
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leading, constant: id.rawValue == "item" ? 6 : 2),
            label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
            label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard !isUpdating, let item = node(outline.selectedRow)?.item, item != selection || isMuted else { return }
        selection = item
        onSelect(item)
    }

    func outlineViewItemDidExpand(_ notification: Notification) { remember(notification, isExpanded: true) }
    func outlineViewItemDidCollapse(_ notification: Notification) { remember(notification, isExpanded: false) }

    private func remember(_ notification: Notification, isExpanded: Bool) {
        guard !isUpdating, let notebook = (notification.userInfo?["NSObject"] as? Node)?.notebook else { return }
        if isExpanded { expanded.insert(notebook) } else { expanded.remove(notebook) }
    }

    // MARK: Dragging

    func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
        (item as! Node).notebook.map { DragItem.notebook($0).pasteboardItem() }
    }

    /// Where a drop would go, or nil if it makes no sense there.
    private func dropTarget(_ dragged: DragItem, _ node: Node?) -> SidebarItem? {
        let target: SidebarItem? = node?.content == .heading("Notebooks") ? .allNotes : node?.item
        switch (dragged, target) {
        case (.note, .trash), (.notebook, .trash): return .trash
        case (.note(let path), .notebook(let notebook)): return path.notebook == notebook ? nil : target
        case (.note(let path), .allNotes): return path.notebook == .root ? nil : target
        case (.notebook(let path), .notebook(let parent)):
            return path.contains(parent) || path.parent == parent ? nil : target
        case (.notebook(let path), .allNotes): return path.parent == .root ? nil : target
        default: return nil
        }
    }

    func outlineView(
        _ outlineView: NSOutlineView, validateDrop info: NSDraggingInfo, proposedItem item: Any?, proposedChildIndex index: Int
    ) -> NSDragOperation {
        guard let dragged = DragItem(info.draggingPasteboard), dropTarget(dragged, item as? Node) != nil else { return [] }
        // Order is always alphabetical, so drop on things and not between them.
        outline.setDropItem(item, dropChildIndex: NSOutlineViewDropOnItemIndex)
        return .move
    }

    func outlineView(
        _ outlineView: NSOutlineView, acceptDrop info: NSDraggingInfo, item: Any?, childIndex index: Int
    ) -> Bool {
        guard let dragged = DragItem(info.draggingPasteboard), let target = dropTarget(dragged, item as? Node)
        else { return false }
        onDrop(dragged, target)
        return true
    }
}
