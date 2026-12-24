import AppKit
import BetterNotesCore

/// Under the title: notebook, status, pin and tags. In a narrow window the tags get their own row.
final class MetadataBar: NSStackView, NSTokenFieldDelegate {
    var onPin: () -> Void = {}
    var onTags: ([String]) -> Void = { _ in }
    var knownTags: () -> [String] = { [] }

    let notebook = MenuButton(symbol: "folder", label: "Notebook")
    let status = MenuButton(symbol: "circle.dashed", label: "Status")
    let pin = NSButton(image: NSImage(systemSymbolName: "pin", accessibilityDescription: "Pin")!, target: nil, action: nil)
    let tags: NSTokenField = TagField()
    private let firstRow = NSStackView()
    private let secondRow = NSStackView()
    private var height: NSLayoutConstraint!
    private static let rowHeight: CGFloat = 24

    var isNarrow = false {
        didSet {
            guard isNarrow != oldValue else { return }
            // Moving the field would end typing in it.
            guard tags.currentEditor() == nil else { isNarrow = oldValue; return }
            arrange()
        }
    }

    private func arrange() {
        tags.removeFromSuperview()
        (isNarrow ? secondRow : firstRow).addArrangedSubview(tags)
        secondRow.isHidden = !isNarrow
        notebook.maxTextWidth = isNarrow ? 100 : 200
        height.constant = isNarrow ? Self.rowHeight * 2 + spacing : Self.rowHeight
    }

    init() {
        super.init(frame: .zero)
        status.toolTip = "Change the status"

        pin.setButtonType(.toggle)
        pin.bezelStyle = .accessoryBarAction
        pin.showsBorderOnlyWhileMouseInside = true
        pin.target = self
        pin.action = #selector(pinPressed(_:))

        tags.isBordered = false
        tags.drawsBackground = false
        tags.focusRingType = .none
        tags.font = .systemFont(ofSize: 12)
        tags.textColor = Theme.support
        tags.tokenStyle = .plainSquared
        tags.placeholderString = "Add tags"
        tags.delegate = self
        tags.cell?.wraps = false
        tags.cell?.isScrollable = true
        tags.setAccessibilityLabel("Tags")
        tags.setContentHuggingPriority(.defaultLow, for: .horizontal)
        tags.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        notebook.toolTip = "Move to another notebook"
        notebook.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        height = heightAnchor.constraint(equalToConstant: Self.rowHeight)

        orientation = .vertical
        alignment = .leading
        spacing = 4
        firstRow.spacing = 0
        firstRow.alignment = .firstBaseline
        // Lines the tags up with the title, as the padding of the buttons does in the first row.
        secondRow.edgeInsets.left = 8
        firstRow.setViews([notebook, status, pin], in: .leading)
        for row in [firstRow, secondRow] {
            addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
            row.heightAnchor.constraint(equalToConstant: Self.rowHeight).isActive = true
        }
        height.isActive = true
        arrange()
        setHuggingPriority(.defaultLow, for: .horizontal)
    }

    required init?(coder: NSCoder) { fatalError("Built in code") }

    func show(_ header: FrontMatter, in path: NotePath) {
        let isEditable = path.area == .library
        notebook.text = path.notebook == .root ? "No Notebook" : path.notebook.components.joined(separator: MenuButton.separator)
        notebook.isEnabled = isEditable
        status.text = header.status.label
        status.image = header.status.image
        status.isEnabled = isEditable
        pin.state = header.pinned ? .on : .off
        pin.image = NSImage(
            systemSymbolName: header.pinned ? "pin.fill" : "pin", accessibilityDescription: header.pinned ? "Unpin" : "Pin")
        // The tint alone is ignored by this kind of button.
        pin.symbolConfiguration = .init(paletteColors: [header.pinned ? Theme.pin : Theme.support])
        pin.toolTip = header.pinned ? "Unpin" : "Pin to the top of the list"
        pin.isEnabled = isEditable
        tags.isEditable = isEditable
        if tags.currentEditor() == nil, enteredTags != header.tags { tags.objectValue = header.tags }
    }

    /// The tags as typed, without a leading # or repeats.
    var enteredTags: [String] {
        let entered = (tags.objectValue as? [String]) ?? [tags.stringValue]
        var seen = Set<String>()
        return entered
            .map(Self.cleanTag)
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    static func cleanTag(_ text: some StringProtocol) -> String {
        String(text.trimmingCharacters(in: .whitespacesAndNewlines).drop { $0 == "#" })
    }

    @objc private func pinPressed(_ sender: Any?) { onPin() }

    func controlTextDidEndEditing(_ notification: Notification) { onTags(enteredTags) }

    func tokenField(
        _ tokenField: NSTokenField, completionsForSubstring part: String, indexOfToken index: Int,
        indexOfSelectedItem selected: UnsafeMutablePointer<Int>?
    ) -> [Any]? {
        // Offer matches without filling one in, so that new tags are easy to type.
        selected?.pointee = -1
        let used = Set(enteredTags)
        return knownTags().filter { $0.lowercased().hasPrefix(part.lowercased()) && !used.contains($0) }
    }
}

/// A token field draws its text one point above the baseline it reports.
private final class TagField: NSTokenField {
    override var firstBaselineOffsetFromTop: CGFloat { super.firstBaselineOffsetFromTop - 1 }
}
