import AppKit
import BetterNotesCore

final class NoteListViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    var onSelect: (NotePath) -> Void = { _ in }
    private(set) var notes: [NoteSummary] = []

    let table = NoteTable()
    let empty = EmptyLabel()
    private var isUpdating = false

    override func loadView() {
        table.addTableColumn(NSTableColumn(identifier: .init("note")))
        table.headerView = nil
        table.style = .inset
        table.rowHeight = 74
        table.dataSource = self
        table.delegate = self
        table.setAccessibilityLabel("Notes")
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        view = NSView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        empty.center(in: view)
    }

    func show(_ newNotes: [NoteSummary], selected: NotePath?, emptyMessage: String) {
        empty.stringValue = emptyMessage
        empty.isHidden = !newNotes.isEmpty
        let old = notes
        notes = newNotes
        isUpdating = true
        if old.map(\.path) == newNotes.map(\.path) {
            // Typical while typing: one row's preview changed and nothing moved.
            table.reloadData(
                forRowIndexes: IndexSet(old.indices.filter { old[$0] != newNotes[$0] }), columnIndexes: [0])
        } else {
            table.reloadData()
        }
        isUpdating = false
        select(selected)
    }

    /// Highlights a note without reporting it as a choice.
    func select(_ path: NotePath?) {
        isUpdating = true
        defer { isUpdating = false }
        guard let row = notes.firstIndex(where: { $0.path == path }) else { return table.deselectAll(nil) }
        guard table.selectedRow != row else { return }
        table.selectRowIndexes([row], byExtendingSelection: false)
        table.scrollRowToVisible(row)
    }

    /// The note to show once this one leaves the list.
    func neighbor(of path: NotePath) -> NotePath? {
        guard let row = notes.firstIndex(where: { $0.path == path }) else { return nil }
        if row + 1 < notes.count { return notes[row + 1].path }
        return row > 0 ? notes[row - 1].path : nil
    }

    func numberOfRows(in tableView: NSTableView) -> Int { notes.count }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let cell = table.makeView(withIdentifier: NoteCell.id, owner: nil) as? NoteCell ?? NoteCell()
        cell.show(notes[row])
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isUpdating else { return }
        if notes.indices.contains(table.selectedRow) { onSelect(notes[table.selectedRow].path) }
    }
}

final class NoteTable: NSTableView {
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
    private let detail = NSTextField(labelWithString: "")
    private let preview = NSTextField(wrappingLabelWithString: "")
    private let pin = NSImageView(image: NSImage(systemSymbolName: "pin.fill", accessibilityDescription: "Pinned")!)

    init() {
        super.init(frame: .zero)
        identifier = Self.id
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        title.lineBreakMode = .byTruncatingTail
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        preview.font = .systemFont(ofSize: 12)
        preview.textColor = .secondaryLabelColor
        preview.maximumNumberOfLines = 2
        preview.lineBreakMode = .byWordWrapping
        preview.cell?.truncatesLastVisibleLine = true
        preview.isSelectable = false
        preview.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        detail.font = .systemFont(ofSize: 11)
        detail.textColor = .tertiaryLabelColor
        pin.contentTintColor = Theme.pin
        pin.symbolConfiguration = .init(pointSize: 9, weight: .regular)
        for view in [title, detail, preview, pin] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: topAnchor, constant: 9),
            title.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            title.trailingAnchor.constraint(lessThanOrEqualTo: pin.leadingAnchor, constant: -6),
            pin.centerYAnchor.constraint(equalTo: title.centerYAnchor),
            pin.trailingAnchor.constraint(equalTo: detail.leadingAnchor, constant: -4),
            detail.firstBaselineAnchor.constraint(equalTo: title.firstBaselineAnchor),
            detail.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            preview.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 3),
            preview.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            preview.trailingAnchor.constraint(equalTo: detail.trailingAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("Built in code") }

    func show(_ note: NoteSummary) {
        title.stringValue = note.title
        preview.stringValue = note.preview.isEmpty ? "No text yet" : note.preview
        pin.isHidden = !note.pinned
        let calendar = Calendar.current
        detail.stringValue = calendar.isDateInToday(note.modified)
            ? note.modified.formatted(date: .omitted, time: .shortened)
            : note.modified.formatted(calendar.isDate(note.modified, equalTo: .now, toGranularity: .year)
                ? .dateTime.day().month(.abbreviated) : .dateTime.day().month(.abbreviated).year())
    }
}
