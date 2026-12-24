import AppKit
import BetterNotesCore

final class SidebarViewController: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate {
    var onSelect: (SidebarItem) -> Void = { _ in }
    private(set) var selection = SidebarItem.allNotes

    private final class Node {
        let item: SidebarItem
        var children: [Node] = []
        init(_ item: SidebarItem) { self.item = item }
    }

    let outline = NSOutlineView()
    private var roots: [Node] = []
    private var notebooks: Set<NotebookPath>?
    private var expanded: Set<NotebookPath> = []
    private var isUpdating = false
    /// While searching all notes, no notebook is highlighted.
    var isMuted = false {
        didSet {
            guard isMuted != oldValue else { return }
            isUpdating = true
            if isMuted { outline.deselectAll(nil) } else { select(selection) }
            isUpdating = false
        }
    }

    override func loadView() {
        outline.addTableColumn(NSTableColumn(identifier: .init("name")))
        outline.outlineTableColumn = outline.tableColumns[0]
        outline.headerView = nil
        outline.style = .sourceList
        outline.dataSource = self
        outline.delegate = self
        outline.setAccessibilityLabel("Notebooks")
        let scroll = NSScrollView()
        scroll.documentView = outline
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        view = scroll
        show([])
    }

    func show(_ notebooks: Set<NotebookPath>) {
        guard notebooks != self.notebooks else { return }
        self.notebooks = notebooks
        var nodes: [NotebookPath: Node] = [:]
        var top: [Node] = []
        // Sorting puts every parent before its children.
        for notebook in notebooks.sorted(by: {
            $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending
        }) {
            let node = Node(.notebook(notebook))
            nodes[notebook] = node
            if let parent = notebook.parent.flatMap({ nodes[$0] }) { parent.children.append(node) } else { top.append(node) }
        }
        roots = [Node(.allNotes)] + top + [Node(.trash)]

        isUpdating = true
        outline.reloadData()
        for (notebook, node) in nodes.sorted(by: { $0.key.components.count < $1.key.components.count })
        where expanded.contains(notebook) {
            outline.expandItem(node)
        }
        isUpdating = false
        if !select(selection) {
            select(.allNotes)
            onSelect(.allNotes)
        }
    }

    /// Highlights an item without reporting it as a choice. Fails if it's no longer there.
    @discardableResult
    func select(_ item: SidebarItem) -> Bool {
        guard let row = (0..<outline.numberOfRows).first(where: { (outline.item(atRow: $0) as? Node)?.item == item })
        else {
            // A notebook inside a collapsed one is still there, just not visible.
            if case .notebook(let notebook) = item, notebooks?.contains(notebook) == true { return true }
            return false
        }
        selection = item
        guard !isMuted else { return true }
        isUpdating = true
        outline.selectRowIndexes([row], byExtendingSelection: false)
        isUpdating = false
        return true
    }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        (item as? Node)?.children.count ?? roots.count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        (item as? Node)?.children[index] ?? roots[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        !(item as! Node).children.isEmpty
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor column: NSTableColumn?, item: Any) -> NSView? {
        let (name, symbol) = switch (item as! Node).item {
        case .allNotes: ("All Notes", "note.text")
        case .notebook(let notebook): (notebook.name, "folder")
        case .trash: ("Trash", "trash")
        }
        let id = NSUserInterfaceItemIdentifier("sidebar")
        let cell = outline.makeView(withIdentifier: id, owner: nil) as? NSTableCellView ?? {
            let cell = NSTableCellView()
            cell.identifier = id
            let image = NSImageView()
            let label = NSTextField(labelWithString: "")
            label.lineBreakMode = .byTruncatingTail
            for view in [image, label] {
                view.translatesAutoresizingMaskIntoConstraints = false
                cell.addSubview(view)
            }
            NSLayoutConstraint.activate([
                image.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                image.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                image.widthAnchor.constraint(equalToConstant: 18),
                label.leadingAnchor.constraint(equalTo: image.trailingAnchor, constant: 6),
                label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
                label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            cell.imageView = image
            cell.textField = label
            return cell
        }()
        cell.textField?.stringValue = name
        cell.imageView?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        return cell
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard !isUpdating, let node = outline.item(atRow: outline.selectedRow) as? Node,
              node.item != selection || isMuted else { return }
        selection = node.item
        onSelect(node.item)
    }

    func outlineViewItemDidExpand(_ notification: Notification) { remember(notification, isExpanded: true) }
    func outlineViewItemDidCollapse(_ notification: Notification) { remember(notification, isExpanded: false) }

    private func remember(_ notification: Notification, isExpanded: Bool) {
        guard !isUpdating, case .notebook(let notebook) = (notification.userInfo?["NSObject"] as? Node)?.item
        else { return }
        if isExpanded { expanded.insert(notebook) } else { expanded.remove(notebook) }
    }
}
