import AppKit
import BetterNotesCore

final class NoteListViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    var onSelect: (NotePath) -> Void = { _ in }
    var onSearch: (String) -> Void = { _ in }
    /// The part of a note to show while searching. Asked only for rows on screen.
    var excerpt: (NoteSummary) -> NSAttributedString? = { _ in nil }
    var fileURL: (NotePath) -> URL? = { _ in nil }
    private(set) var notes: [NoteSummary] = []

    let table = NoteTable()
    let empty = EmptyLabel()
    let searchField = NSSearchField()
    private var isUpdating = false

    override func loadView() {
        table.addTableColumn(NSTableColumn(identifier: .init("note")))
        table.headerView = nil
        table.style = .inset
        table.rowHeight = 74
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(openSelected(_:))
        table.setAccessibilityLabel("Notes")
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        searchField.placeholderString = "Search all notes"
        searchField.sendsSearchStringImmediately = true
        searchField.target = self
        searchField.action = #selector(searchChanged(_:))
        searchField.delegate = self
        view = NSView()
        searchField.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(searchField)
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        NSLayoutConstraint.activate([
            searchField.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 2),
            searchField.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            searchField.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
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
        _ newNotes: [NoteSummary], selected: NotePath?, emptyMessage: String, refreshesExcerpts: Bool = false
    ) {
        empty.stringValue = emptyMessage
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

    /// Highlights a note without reporting it as a choice.
    func select(_ path: NotePath?) {
        isUpdating = true
        defer { isUpdating = false }
        guard let row = notes.firstIndex(where: { $0.path == path }) else { return table.deselectAll(nil) }
        guard table.selectedRow != row else { return }
        table.selectRowIndexes([row], byExtendingSelection: false)
        table.scrollRowToVisible(row)
    }

    /// Reports the selected note again, so that choosing the open note still jumps to the search match.
    @objc private func openSelected(_ sender: Any?) {
        guard notes.indices.contains(table.selectedRow) else { return }
        onSelect(notes[table.selectedRow].path)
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
        cell.show(notes[row], excerpt: excerpt(notes[row]))
        return cell
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        DragItem.note(notes[row].path).pasteboardItem(file: fileURL(notes[row].path))
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        if !isUpdating { openSelected(nil) }
    }
}

final class NoteTable: NSTableView {
    /// Right-clicking a note opens it first, so the menu always acts on the note in the editor.
    override func menu(for event: NSEvent) -> NSMenu? {
        let row = row(at: convert(event.locationInWindow, from: nil))
        guard row >= 0 else { return nil }
        if row != selectedRow { selectRowIndexes([row], byExtendingSelection: false) }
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
        heading.spacing = 4
        status.symbolConfiguration = .init(pointSize: 11, weight: .regular)
        for view in [heading, detail, preview, pin] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            heading.topAnchor.constraint(equalTo: topAnchor, constant: 9),
            heading.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            heading.trailingAnchor.constraint(lessThanOrEqualTo: pin.leadingAnchor, constant: -6),
            pin.centerYAnchor.constraint(equalTo: title.centerYAnchor),
            pin.trailingAnchor.constraint(equalTo: detail.leadingAnchor, constant: -4),
            detail.firstBaselineAnchor.constraint(equalTo: title.firstBaselineAnchor),
            detail.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            preview.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 3),
            preview.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            preview.trailingAnchor.constraint(equalTo: detail.trailingAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("Built in code") }

    func show(_ note: NoteSummary, excerpt: NSAttributedString?) {
        title.stringValue = note.title
        if let excerpt {
            preview.attributedStringValue = excerpt
        } else {
            preview.stringValue = note.preview.isEmpty ? "No text yet" : note.preview
        }
        pin.isHidden = !note.pinned
        status.isHidden = note.status == .none
        status.image = note.status.image
        let calendar = Calendar.current
        let tasks = note.tasksTotal == 0 ? "" : "\(note.tasksDone)/\(note.tasksTotal) ✓  "
        detail.setAccessibilityLabel(note.tasksTotal == 0 ? nil : "\(note.tasksDone) of \(note.tasksTotal) tasks done")
        detail.stringValue = tasks + (calendar.isDateInToday(note.modified)
            ? note.modified.formatted(date: .omitted, time: .shortened)
            : note.modified.formatted(calendar.isDate(note.modified, equalTo: .now, toGranularity: .year)
                ? .dateTime.day().month(.abbreviated) : .dateTime.day().month(.abbreviated).year()))
    }
}
