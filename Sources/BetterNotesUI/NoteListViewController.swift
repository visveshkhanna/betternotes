import AppKit
import BetterNotesCore

final class NoteListViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    var onSelect: (NotePath) -> Void = { _ in }
    var onSelectSeveral: ([NotePath]) -> Void = { _ in }
    var onSearch: (String) -> Void = { _ in }
    /// The part of a note to show while searching. Asked only for rows on screen.
    var excerpt: (NoteSummary) -> NSAttributedString? = { _ in nil }
    var fileURL: (NotePath) -> URL? = { _ in nil }
    /// Notes sorted by creation date show that date.
    var showsCreationDate = false
    private(set) var notes: [NoteSummary] = []

    let table = NoteTable()
    let empty = EmptyView()
    let searchField = NSSearchField()
    private var isUpdating = false

    override func loadView() {
        table.addTableColumn(NSTableColumn(identifier: .init("note")))
        table.headerView = nil
        table.style = .inset
        table.rowHeight = 74
        table.allowsMultipleSelection = true
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(openSelected(_:))
        table.setAccessibilityLabel("Notes")
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        table.backgroundColor = .clear
        searchField.placeholderString = "Search all notes"
        searchField.sendsSearchStringImmediately = true
        searchField.target = self
        searchField.action = #selector(searchChanged(_:))
        searchField.delegate = self
        view = ColorView(Theme.list)
        searchField.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(searchField)
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        NSLayoutConstraint.activate([
            searchField.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 2),
            searchField.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 10),
            searchField.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -10),
            scroll.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 4),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        empty.center(in: view)
    }

    @objc private func searchChanged(_ sender: Any?) { onSearch(searchField.stringValue) }

    func clearSearch() {
        searchField.stringValue = ""
        onSearch("")
    }

    /// Down and Return move from the search field into the results.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(NSResponder.moveDown(_:)) || selector == #selector(NSResponder.insertNewline(_:)),
              !notes.isEmpty else { return false }
        view.window?.makeFirstResponder(table)
        if table.selectedRow < 0 {
            table.selectRowIndexes([0], byExtendingSelection: false)
        } else {
            openSelected(nil)
        }
        return true
    }

    func show(
        _ newNotes: [NoteSummary], selected: [NotePath], refreshesExcerpts: Bool = false
    ) {
        empty.isHidden = !newNotes.isEmpty
        let old = notes
        notes = newNotes
        isUpdating = true
        if !refreshesExcerpts, old.count == newNotes.count, zip(old, newNotes).allSatisfy({ $0 === $1 || $0.path == $1.path }) {
            // Typical while typing: one row's preview changed and nothing moved.
            let changed = IndexSet(old.indices.filter { old[$0] !== newNotes[$0] })
            if !changed.isEmpty { table.reloadData(forRowIndexes: changed, columnIndexes: [0]) }
        } else {
            table.reloadData()
        }
        isUpdating = false
        select(selected)
    }

    /// Highlights notes without reporting them as a choice.
    func select(_ paths: [NotePath]) {
        isUpdating = true
        defer { isUpdating = false }
        let wanted = Set(paths)
        let rows = paths.count == 1
            ? IndexSet(notes.firstIndex { $0.path == paths[0] }.map { [$0] } ?? [])
            : IndexSet(paths.isEmpty ? [] : notes.indices.filter { wanted.contains(notes[$0].path) })
        guard table.selectedRowIndexes != rows else { return }
        table.selectRowIndexes(rows, byExtendingSelection: false)
        if rows.count == 1 { table.scrollRowToVisible(rows.first!) }
    }

    /// Reports the selected note again, so that choosing the open note still jumps to the search match.
    @objc private func openSelected(_ sender: Any?) {
        guard table.selectedRowIndexes.count == 1, notes.indices.contains(table.selectedRow) else { return }
        onSelect(notes[table.selectedRow].path)
    }

    /// The note to show once these leave the list: the one after them, or else the one before.
    func neighbor(of paths: Set<NotePath>) -> NotePath? {
        guard let row = notes.firstIndex(where: { paths.contains($0.path) }) else { return nil }
        let isStaying = { (note: NoteSummary) in !paths.contains(note.path) }
        return (notes[row...].first(where: isStaying) ?? notes[..<row].last(where: isStaying))?.path
    }

    func numberOfRows(in tableView: NSTableView) -> Int { notes.count }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let id = NSUserInterfaceItemIdentifier("row")
        let view = table.makeView(withIdentifier: id, owner: nil) as? SelectionRow ?? SelectionRow()
        view.identifier = id
        view.inset = NSSize(width: 10, height: 1)
        return view
    }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let cell = table.makeView(withIdentifier: NoteCell.id, owner: nil) as? NoteCell ?? NoteCell()
        cell.show(notes[row], excerpt: excerpt(notes[row]), date: showsCreationDate ? notes[row].created : notes[row].modified)
        return cell
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        DragItem.note(notes[row].path).pasteboardItem(file: fileURL(notes[row].path))
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isUpdating else { return }
        let rows = table.selectedRowIndexes
        if rows.count == 1 { openSelected(nil) } else { onSelectSeveral(rows.map { notes[$0].path }) }
    }
}

final class NoteTable: NSTableView {
    /// Right-clicking a note selects it first, so the menu always acts on what is selected.
    override func menu(for event: NSEvent) -> NSMenu? {
        let row = row(at: convert(event.locationInWindow, from: nil))
        guard row >= 0 else { return nil }
        if !selectedRowIndexes.contains(row) { selectRowIndexes([row], byExtendingSelection: false) }
        return super.menu(for: event)
    }

    override func keyDown(with event: NSEvent) {
        let isDelete = event.specialKey == .delete || event.specialKey == .deleteForward || event.keyCode == 51
        if isDelete, selectedRow >= 0 {
            NSApp.sendAction(#selector(MainWindowController.trashNote(_:)), to: nil, from: self)
        } else {
            super.keyDown(with: event)
        }
    }
}

final class NoteCell: NSTableCellView {
    static let id = NSUserInterfaceItemIdentifier("note")

    private let title = NSTextField(labelWithString: "")
    private let status = NSImageView()
    private lazy var heading = NSStackView(views: [status, title])
    private let detail = NSTextField(labelWithString: "")
    private let preview = NSTextField(wrappingLabelWithString: "")
    private let extra = NSTextField(labelWithString: "")
    private var belowPreview: NSLayoutConstraint!
    private var belowExtra: NSLayoutConstraint!
    private let pin = NSImageView(image: NSImage(systemSymbolName: "pin.fill", accessibilityDescription: "Pinned")!)

    init() {
        super.init(frame: .zero)
        identifier = Self.id
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        title.lineBreakMode = .byTruncatingTail
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        preview.font = .systemFont(ofSize: 12)
        preview.textColor = Theme.support
        preview.maximumNumberOfLines = 2
        preview.lineBreakMode = .byWordWrapping
        preview.cell?.truncatesLastVisibleLine = true
        preview.isSelectable = false
        preview.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        detail.font = .systemFont(ofSize: 11)
        detail.textColor = Theme.support
        extra.font = .systemFont(ofSize: 11)
        extra.textColor = Theme.support
        extra.lineBreakMode = .byTruncatingTail
        extra.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        pin.contentTintColor = Theme.pin
        pin.symbolConfiguration = .init(pointSize: 9, weight: .regular)
        heading.spacing = 4
        status.symbolConfiguration = .init(pointSize: 11, weight: .regular)
        // Short notes sit in the middle of the row instead of leaving a gap below.
        let content = NSLayoutGuide()
        addLayoutGuide(content)
        for view in [heading, detail, preview, pin, extra] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        belowPreview = content.bottomAnchor.constraint(equalTo: preview.bottomAnchor)
        belowExtra = content.bottomAnchor.constraint(equalTo: extra.bottomAnchor)
        NSLayoutConstraint.activate([
            content.centerYAnchor.constraint(equalTo: centerYAnchor),
            heading.topAnchor.constraint(equalTo: content.topAnchor),
            heading.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            heading.trailingAnchor.constraint(lessThanOrEqualTo: pin.leadingAnchor, constant: -6),
            pin.centerYAnchor.constraint(equalTo: title.centerYAnchor),
            pin.trailingAnchor.constraint(equalTo: detail.leadingAnchor, constant: -4),
            detail.firstBaselineAnchor.constraint(equalTo: title.firstBaselineAnchor),
            detail.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            preview.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 3),
            preview.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            preview.trailingAnchor.constraint(equalTo: detail.trailingAnchor),
            extra.topAnchor.constraint(equalTo: preview.bottomAnchor, constant: 3),
            extra.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            extra.trailingAnchor.constraint(equalTo: detail.trailingAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("Built in code") }

    func show(_ note: NoteSummary, excerpt: NSAttributedString?, date: Date) {
        title.stringValue = note.title
        if let excerpt {
            preview.attributedStringValue = excerpt
        } else {
            preview.stringValue = note.preview.isEmpty ? "No text yet" : note.preview
        }
        pin.isHidden = !note.pinned
        status.isHidden = note.status == .none
        status.image = note.status.image
        // Tasks and tags take the second line of the preview, except when it shows a search match.
        var facts = note.tags.map { "#\($0)" }
        if note.tasksTotal > 0 { facts.insert("✓ \(note.tasksDone)/\(note.tasksTotal)", at: 0) }
        extra.stringValue = facts.joined(separator: "  ")
        extra.setAccessibilityLabel(
            ((note.tasksTotal > 0 ? ["\(note.tasksDone) of \(note.tasksTotal) tasks done"] : []) + note.tags)
                .joined(separator: ", "))
        extra.isHidden = facts.isEmpty || excerpt != nil
        belowPreview.isActive = false
        belowExtra.isActive = false
        (extra.isHidden ? belowPreview : belowExtra)?.isActive = true
        preview.maximumNumberOfLines = extra.isHidden ? 2 : 1
        let calendar = Calendar.current
        detail.stringValue = calendar.isDateInToday(date)
            ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(calendar.isDate(date, equalTo: .now, toGranularity: .year)
                ? .dateTime.day().month(.abbreviated) : .dateTime.day().month(.abbreviated).year())
    }
}
