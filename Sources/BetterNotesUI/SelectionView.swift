import AppKit
import BetterNotesCore

/// Takes the editor's place while several notes are selected. The buttons send the same commands as the Note menu.
final class SelectionView: NSStackView, NSTextFieldDelegate {
    var onTags: ([String]) -> Void = { _ in }

    let move = MenuButton(symbol: "folder", label: "Move to")
    let tags = NSTextField()
    private let heading = NSTextField(labelWithString: "")
    private let status = MenuButton(symbol: "circle.lefthalf.filled", label: "Status")
    private let pin = NSButton(title: "Pin", target: nil, action: #selector(MainWindowController.togglePin(_:)))
    private let trash = NSButton(title: "Move to Trash", target: nil, action: #selector(MainWindowController.trashNote(_:)))
    private let restore = NSButton(
        title: "Restore from Trash", target: nil, action: #selector(MainWindowController.restoreNote(_:)))

    init() {
        super.init(frame: .zero)
        orientation = .vertical
        spacing = 18
        heading.font = Theme.titleFont
        heading.textColor = Theme.ink
        for (button, title) in [(move, "Move to"), (status, "Status")] {
            button.bezelStyle = .push
            button.showsBorderOnlyWhileMouseInside = false
            button.text = title
        }
        status.choices.items = makeStatusItems()
        for (button, symbol) in [(pin, "pin"), (trash, "trash"), (restore, "arrow.uturn.backward")] {
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            button.imagePosition = .imageLeading
            button.symbolConfiguration = .init(pointSize: 11, weight: .regular)
        }
        tags.placeholderString = "Add tags to all, separated by commas"
        tags.setAccessibilityLabel("Add tags to all")
        tags.target = self
        tags.action = #selector(tagsEntered(_:))
        tags.cell?.sendsActionOnEndEditing = false
        tags.widthAnchor.constraint(equalToConstant: 260).isActive = true
        for row in rows { row.spacing = 8 }
        let buttons = NSStackView(views: rows)
        buttons.orientation = .vertical
        buttons.spacing = 8
        setViews([heading, buttons, tags], in: .center)
        arrange()
    }

    /// Two rows of buttons fit where one doesn't.
    var isNarrow = false { didSet { if isNarrow != oldValue { arrange() } } }
    private let rows = [NSStackView(), NSStackView()]

    private func arrange() {
        rows[0].setViews(isNarrow ? [move, status] : [move, status, pin, trash, restore], in: .center)
        rows[1].setViews(isNarrow ? [pin, trash, restore] : [], in: .center)
        rows[1].isHidden = !isNarrow
    }

    required init?(coder: NSCoder) { fatalError("Built in code") }

    func show(count: Int, areAllPinned: Bool, isTrash: Bool) {
        heading.stringValue = "\(count.formatted()) notes selected"
        pin.title = areAllPinned ? "Unpin" : "Pin"
        for view in [move, status, pin, trash, tags] { view.isHidden = isTrash }
        restore.isHidden = !isTrash
    }

    @objc private func tagsEntered(_ sender: Any?) {
        let entered = tags.stringValue.split(separator: ",").map(MetadataBar.cleanTag).filter { !$0.isEmpty }
        guard !entered.isEmpty else { return }
        tags.stringValue = ""
        onTags(entered)
    }
}
