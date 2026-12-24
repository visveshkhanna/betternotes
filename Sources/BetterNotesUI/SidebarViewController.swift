import AppKit
import BetterNotesCore

final class SidebarViewController: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate, NSTextFieldDelegate {
    var onSelect: (SidebarItem) -> Void = { _ in }
    var onRename: (NotebookPath, String) -> Void = { _, _ in }
    /// Returns whether anything was done.
    var onDrop: ([DragItem], SidebarItem) -> Bool = { _, _ in false }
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
        var tags: [String]
        var counts: NoteCounts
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
        outline.setAccessibilityLabel("Notebooks, statuses and tags")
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
            notebooks: snapshot.notebooks, tags: snapshot.tags, counts: snapshot.counts)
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
        // Notebooks are always listed, because that heading has the button for adding one.
        roots = [Node(.item(.allNotes)), Node(.item(.trash)), Node(.heading("Notebooks"), top)]
            + section("Status", NoteStatus.allCases.filter { $0 != .none }.map { Node(.item(.status($0))) })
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

    func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
        guard (item as! Node).item != nil else { return nil }
        let row = SelectionRow()
        row.inset = NSSize(width: 10, height: 0)
        return row
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor column: NSTableColumn?, item: Any) -> NSView? {
        let node = item as! Node
        let id = NSUserInterfaceItemIdentifier(
            node.item != nil ? "item" : node.content == .heading("Notebooks") ? "notebooks" : "heading")
        let cell = outline.makeView(withIdentifier: id, owner: nil) as? SidebarCell ?? makeCell(id)
        cell.textField?.isEditable = node.notebook != nil
        guard let item = node.item else {
            if case .heading(let title) = node.content { cell.textField?.stringValue = title }
            return cell
        }
        cell.textField?.stringValue = item.name
        cell.imageView?.image = item.image
        // Set, because the system would turn the selected item blue.
        cell.textField?.textColor = Theme.ink
        cell.imageView?.contentTintColor = Theme.support
        cell.show(count: contents?.counts.count(of: item) ?? 0)
        return cell
    }

    private func makeCell(_ id: NSUserInterfaceItemIdentifier) -> SidebarCell {
        let cell = SidebarCell()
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
        let trailing: NSView
        if id.rawValue == "notebooks" {
            let add = NSButton(
                image: NSImage(systemSymbolName: "plus", accessibilityDescription: "New Notebook")!,
                target: nil, action: #selector(MainWindowController.newNotebook(_:)))
            add.isBordered = false
            add.symbolConfiguration = .init(pointSize: 11, weight: .medium)
            add.contentTintColor = Theme.support
            add.toolTip = "New Notebook (⇧⌘N)"
            add.widthAnchor.constraint(equalToConstant: 22).isActive = true
            add.heightAnchor.constraint(equalToConstant: 19).isActive = true
            trailing = add
        } else {
            trailing = cell.count
        }
        trailing.translatesAutoresizingMaskIntoConstraints = false
        trailing.setContentCompressionResistancePriority(.required, for: .horizontal)
        trailing.setContentHuggingPriority(.required, for: .horizontal)
        cell.addSubview(trailing)
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        NSLayoutConstraint.activate([
            // Heading cells are wider than item cells. This puts the button's plus above the counts.
            trailing.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: id.rawValue == "notebooks" ? -12 : -4),
            trailing.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            label.leadingAnchor.constraint(equalTo: leading, constant: id.rawValue == "item" ? 6 : 2),
            label.trailingAnchor.constraint(equalTo: trailing.leadingAnchor, constant: -6),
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
        case (.note, .status), (.note, .tag): return target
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
        guard !drops(info, on: item).isEmpty else { return [] }
        // Order is always alphabetical, so drop on things and not between them.
        outline.setDropItem(item, dropChildIndex: NSOutlineViewDropOnItemIndex)
        // A status or tag is added, and the note stays where it is.
        switch (item as? Node)?.item {
        case .status, .tag: return info.draggingSourceOperationMask.contains(.link) ? .link : .move
        default: return .move
        }
    }

    func outlineView(
        _ outlineView: NSOutlineView, acceptDrop info: NSDraggingInfo, item: Any?, childIndex index: Int
    ) -> Bool {
        let drops = drops(info, on: item)
        guard let target = drops.first?.target else { return false }
        return onDrop(drops.map(\.dragged), target)
    }

    private func drops(_ info: NSDraggingInfo, on item: Any?) -> [(dragged: DragItem, target: SidebarItem)] {
        DragItem.all(on: info.draggingPasteboard).compactMap { dragged in
            dropTarget(dragged, item as? Node).map { (dragged, $0) }
        }
    }
}

private final class SidebarCell: NSTableCellView {
    let count = NSTextField(labelWithString: "")

    func show(count number: Int) {
        count.stringValue = number == 0 ? "" : number.formatted()
        count.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        count.textColor = Theme.support
        count.setAccessibilityLabel(number == 1 ? "1 note" : "\(number) notes")
    }
}

extension SidebarItem {
    var name: String {
        switch self {
        case .allNotes: "All Notes"
        case .trash: "Trash"
        case .notebook(let notebook): notebook.name
        case .status(let status): status.label
        case .tag(let tag): tag
        }
    }

    var image: NSImage? {
        if case .status(let status) = self { return status.image }
        let symbol = switch self {
        case .allNotes: "note.text"
        case .trash: "trash"
        case .notebook: "folder"
        case .status, .tag: "tag"
        }
        return NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
    }
}

private extension NoteCounts {
    func count(of item: SidebarItem) -> Int {
        switch item {
        case .allNotes: library
        case .trash: trash
        case .notebook(let notebook): notebooks[notebook] ?? 0
        case .status(let status): statuses[status] ?? 0
        case .tag(let tag): tags[tag] ?? 0
        }
    }
}
