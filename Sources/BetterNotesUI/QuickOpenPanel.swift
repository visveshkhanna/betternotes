import AppKit
import BetterNotesCore

/// Something Quick Open can go to or do.
struct QuickItem {
    enum Target {
        case note(NotePath)
        case place(SidebarItem)
        case heading(MarkdownEditing.Heading, number: Int, of: Int)
        case command(NSMenuItem)
        case search(String)
    }

    let target: Target
    let title: FuzzyText
    var detail = ""
    var image: NSImage?
}

/// What Quick Open looks through. A first letter of `>` or `#` narrows it.
struct QuickItems {
    /// The notes opened last come first.
    var notes: [QuickItem] = []
    var places: [QuickItem] = []
    var headings: [QuickItem] = []
    var commands: [QuickItem] = []
    /// Left out until something is typed, since it's already open.
    var openNote: NotePath?

    static let shownAtFirst = 9
    static let limit = 50

    func matching(_ typed: String) -> (items: [QuickItem], query: FuzzyText.Query) {
        let text = typed.trimmingCharacters(in: .whitespaces)
        let query = FuzzyText.Query(String(text.drop { $0 == ">" || $0 == "#" }))
        if text.hasPrefix(">") { return (query.isEmpty ? commands : Self.best([(commands, 0)], query), query) }
        if text.hasPrefix("#") { return (query.isEmpty ? headings : Self.best([(headings, 0)], query), query) }
        if query.isEmpty {
            let recent = notes.lazy.filter { if case .note(openNote) = $0.target { false } else { true } }
            return (Array(recent.prefix(Self.shownAtFirst)), query)
        }
        // Commands go below notes and places that match equally well.
        let found = Self.best([(notes, 0), (places, 0), (commands, -250)], query)
        let search = QuickItem(
            target: .search(text), title: FuzzyText("Search all notes for “\(text)”"),
            image: NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil))
        return (found + [search], query)
    }

    private static func best(_ groups: [([QuickItem], bonus: Int)], _ query: FuzzyText.Query) -> [QuickItem] {
        // Only positions are sorted, since the first letter can match thousands of notes.
        var found: [(score: Int, group: Int, index: Int)] = []
        for (group, (items, bonus)) in groups.enumerated() {
            for index in items.indices {
                if let score = items[index].title.score(query) { found.append((score + bonus, group, index)) }
            }
        }
        found.sort { ($1.score, $0.group, $0.index) < ($0.score, $1.group, $1.index) }
        return found.prefix(limit).map { groups[$0.group].0[$0.index] }
    }
}

/// One box for getting anywhere from the keyboard. Made when it's opened and freed when it closes.
final class QuickOpenPanel: NSPanel, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    var onChoose: (QuickItem.Target) -> Void = { _ in }
    var onClose: () -> Void = {}

    let field = NSTextField()
    let table = NSTableView()
    private(set) var results: [QuickItem] = []

    private let items: QuickItems
    private var query = FuzzyText.Query("")
    private var isClosing = false
    private static let rowHeight: CGFloat = 34
    private static let width: CGFloat = 580
    /// Everything but the rows.
    private static let frameHeight: CGFloat = 102
    private let nothing = NSTextField(labelWithString: "")

    init(_ items: QuickItems, typed: String) {
        self.items = items
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: Self.width, height: Self.frameHeight + Self.rowHeight), styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        delegate = self
        setAccessibilityLabel("Quick Open")

        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 18)
        field.textColor = Theme.ink
        field.placeholderString = "Go to a note, notebook or tag"
        field.stringValue = typed
        field.delegate = self
        field.setAccessibilityLabel("Quick Open")
        let glass = NSImageView(image: NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)!)
        glass.symbolConfiguration = .init(pointSize: 15, weight: .regular)
        glass.contentTintColor = Theme.faint

        table.addTableColumn(NSTableColumn(identifier: .init("result")))
        table.headerView = nil
        table.style = .plain
        table.rowHeight = Self.rowHeight
        table.intercellSpacing = .zero
        table.backgroundColor = .clear
        table.refusesFirstResponder = true
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(rowClicked(_:))
        table.setAccessibilityLabel("Results")
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false

        let rule = ColorView(Theme.rule), secondRule = ColorView(Theme.rule)
        let hint = NSTextField(labelWithString: "↩ open     > commands     # headings in this note     esc close")
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = Theme.support

        let page = PanelPage()
        nothing.textColor = Theme.support
        for view in [glass, field, rule, scroll, secondRule, hint, nothing] {
            view.translatesAutoresizingMaskIntoConstraints = false
            page.addSubview(view)
        }
        NSLayoutConstraint.activate([
            glass.leadingAnchor.constraint(equalTo: page.leadingAnchor, constant: 18),
            glass.centerYAnchor.constraint(equalTo: field.centerYAnchor),
            glass.widthAnchor.constraint(equalToConstant: 18),
            field.leadingAnchor.constraint(equalTo: glass.trailingAnchor, constant: 10),
            field.trailingAnchor.constraint(equalTo: page.trailingAnchor, constant: -18),
            field.topAnchor.constraint(equalTo: page.topAnchor, constant: 15),
            rule.topAnchor.constraint(equalTo: page.topAnchor, constant: 52),
            scroll.topAnchor.constraint(equalTo: rule.bottomAnchor, constant: 6),
            scroll.leadingAnchor.constraint(equalTo: page.leadingAnchor, constant: 8),
            scroll.trailingAnchor.constraint(equalTo: page.trailingAnchor, constant: -8),
            scroll.bottomAnchor.constraint(equalTo: secondRule.topAnchor, constant: -6),
            nothing.leadingAnchor.constraint(equalTo: field.leadingAnchor),
            nothing.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
            hint.leadingAnchor.constraint(equalTo: glass.leadingAnchor),
            hint.bottomAnchor.constraint(equalTo: page.bottomAnchor, constant: -10),
            secondRule.bottomAnchor.constraint(equalTo: hint.topAnchor, constant: -9),
        ] + [rule, secondRule].flatMap {
            [$0.leadingAnchor.constraint(equalTo: page.leadingAnchor), $0.trailingAnchor.constraint(equalTo: page.trailingAnchor),
             $0.heightAnchor.constraint(equalToConstant: 1)]
        })
        contentView = page
        refresh()
    }

    override var canBecomeKey: Bool { true }

    func show(over window: NSWindow) {
        appearance = window.appearance
        setFrameOrigin(NSPoint(
            x: (window.frame.midX - frame.width / 2).rounded(),
            y: (window.frame.maxY - min(110, window.frame.height / 6) - frame.height).rounded()))
        window.addChildWindow(self, ordered: .above)
        makeKeyAndOrderFront(nil)
        makeFirstResponder(field)
        field.currentEditor()?.selectedRange = NSRange(location: field.stringValue.utf16.count, length: 0)
    }

    override func close() {
        guard !isClosing else { return }
        isClosing = true
        parent?.removeChildWindow(self)
        super.close()
        onClose()
    }

    /// Clicking elsewhere in the app closes it. Switching to another app doesn't, so nothing typed is lost.
    func windowDidResignKey(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in
            if let self, NSApp.isActive, !isKeyWindow { close() }
        }
    }
    override func cancelOperation(_ sender: Any?) { close() }

    // MARK: Typing

    func controlTextDidChange(_ notification: Notification) { refresh() }

    private func refresh() {
        (results, query) = items.matching(field.stringValue)
        nothing.isHidden = !results.isEmpty
        let typed = field.stringValue.drop { $0.isWhitespace }
        nothing.stringValue = typed.hasPrefix(">") ? "No command matches"
            : !typed.hasPrefix("#") ? "Type to find a note, notebook, status or tag"
            : items.headings.isEmpty ? "This note has no headings" : "No heading matches"
        // As tall as the results, with the top edge staying put.
        let height = Self.frameHeight + Self.rowHeight * CGFloat(min(max(results.count, 1), 9))
        setFrame(NSRect(x: frame.minX, y: frame.maxY - height, width: Self.width, height: height), display: true)
        table.reloadData()
        highlight(0)
    }

    private func highlight(_ row: Int) {
        guard !results.isEmpty else { return }
        let row = min(max(row, 0), results.count - 1)
        table.selectRowIndexes([row], byExtendingSelection: false)
        table.scrollRowToVisible(row)
        // The typing cursor stays in the field, so say what is highlighted.
        NSAccessibility.post(element: self, notification: .announcementRequested, userInfo: [
            .announcement: results[row].title.text, .priority: NSAccessibilityPriorityLevel.medium.rawValue,
        ])
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown(_:)): highlight(table.selectedRow + 1)
        case #selector(NSResponder.moveUp(_:)): highlight(table.selectedRow - 1)
        case #selector(NSResponder.scrollPageDown(_:)), #selector(NSResponder.pageDown(_:)): highlight(table.selectedRow + 8)
        case #selector(NSResponder.scrollPageUp(_:)), #selector(NSResponder.pageUp(_:)): highlight(table.selectedRow - 8)
        case #selector(NSResponder.insertNewline(_:)): choose(table.selectedRow)
        case #selector(NSResponder.cancelOperation(_:)): close()
        default: return false
        }
        return true
    }

    @objc private func rowClicked(_ sender: Any?) { choose(table.clickedRow) }

    private func choose(_ row: Int) {
        guard results.indices.contains(row) else { return }
        let target = results[row].target
        close()
        onChoose(target)
    }

    // MARK: Rows

    func numberOfRows(in tableView: NSTableView) -> Int { results.count }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let row = SelectionRow()
        row.alwaysMarked = true
        return row
    }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("result")
        let cell = table.makeView(withIdentifier: id, owner: nil) as? QuickCell ?? QuickCell()
        cell.identifier = id
        cell.show(results[row], query)
        return cell
    }
}

private final class QuickCell: NSTableCellView {
    private let icon = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        icon.symbolConfiguration = .init(pointSize: 13, weight: .regular)
        icon.contentTintColor = Theme.support
        title.lineBreakMode = .byTruncatingTail
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        detail.font = .systemFont(ofSize: 12)
        detail.textColor = Theme.support
        detail.lineBreakMode = .byTruncatingHead
        detail.setContentCompressionResistancePriority(.defaultLow + 1, for: .horizontal)
        detail.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        for view in [icon, title, detail] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
            view.centerYAnchor.constraint(equalTo: centerYAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            icon.widthAnchor.constraint(equalToConstant: 18),
            title.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 10),
            detail.leadingAnchor.constraint(greaterThanOrEqualTo: title.trailingAnchor, constant: 12),
            detail.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
        ])
    }

    required init?(coder: NSCoder) { fatalError("Built in code") }

    func show(_ item: QuickItem, _ query: FuzzyText.Query) {
        icon.image = item.image
        if case .note(let path) = item.target {
            detail.stringValue = path.notebook.components.joined(separator: " › ")
        } else {
            detail.stringValue = item.detail
        }
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        let text = NSMutableAttributedString(string: item.title.text, attributes: [
            .font: NSFont.systemFont(ofSize: 14), .foregroundColor: Theme.ink, .paragraphStyle: paragraph,
        ])
        if case .search = item.target {} else {
            let characters = Array(item.title.text.indices)
            for index in item.title.matches(query) where index < characters.count {
                let start = characters[index]
                text.addAttributes([
                    .font: NSFont.systemFont(ofSize: 14, weight: .semibold), .foregroundColor: Theme.code,
                ], range: NSRange(start...start, in: item.title.text))
            }
        }
        title.attributedStringValue = text
    }
}

private final class PanelPage: NSView {
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        layer?.backgroundColor = Theme.page.cgColor
        layer?.borderColor = Theme.rule.cgColor
        layer?.borderWidth = 1
        layer?.cornerRadius = 12
    }
}
