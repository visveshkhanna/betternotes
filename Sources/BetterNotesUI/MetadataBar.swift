import AppKit
import BetterNotesCore

/// The row under the title: notebook, status, pin and tags.
final class MetadataBar: NSStackView, NSTokenFieldDelegate {
    var onStatus: (NoteStatus) -> Void = { _ in }
    var onPin: () -> Void = {}
    var onTags: ([String]) -> Void = { _ in }
    var knownTags: () -> [String] = { [] }

    let notebook = MenuButton(symbol: "folder", label: "Notebook")
    let status = NSPopUpButton(frame: .zero, pullsDown: false)
    let pin = NSButton(image: NSImage(systemSymbolName: "pin", accessibilityDescription: "Pin")!, target: nil, action: nil)
    let tags = NSTokenField()

    init() {
        super.init(frame: .zero)
        spacing = 10
        for value in NoteStatus.allCases {
            status.addItem(withTitle: value.label)
            status.lastItem?.image = value.image
        }
        status.isBordered = false
        status.controlSize = .small
        status.font = .systemFont(ofSize: 12)
        status.target = self
        status.action = #selector(statusChosen(_:))
        status.setAccessibilityLabel("Status")

        pin.isBordered = false
        pin.setButtonType(.toggle)
        pin.target = self
        pin.action = #selector(pinPressed(_:))

        tags.isBordered = false
        tags.drawsBackground = false
        tags.focusRingType = .none
        tags.font = .systemFont(ofSize: 12)
        tags.placeholderString = "Add tags"
        tags.delegate = self
        tags.cell?.wraps = false
        tags.cell?.isScrollable = true
        tags.setAccessibilityLabel("Tags")
        tags.setContentHuggingPriority(.defaultLow, for: .horizontal)
        tags.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        notebook.toolTip = "Move to another notebook"
        notebook.widthAnchor.constraint(lessThanOrEqualToConstant: 220).isActive = true
        notebook.setContentHuggingPriority(.defaultHigh, for: .horizontal)

        setViews([notebook, status, pin, tags], in: .leading)
        setHuggingPriority(.defaultLow, for: .horizontal)
    }

    required init?(coder: NSCoder) { fatalError("Built in code") }

    func show(_ header: FrontMatter, in path: NotePath) {
        let isEditable = path.area == .library
        notebook.title = path.notebook == .root ? "No Notebook" : path.notebook.components.joined(separator: " › ")
        notebook.isEnabled = isEditable
        status.selectItem(at: NoteStatus.allCases.firstIndex(of: header.status) ?? 0)
        status.isEnabled = isEditable
        pin.state = header.pinned ? .on : .off
        pin.image = NSImage(
            systemSymbolName: header.pinned ? "pin.fill" : "pin", accessibilityDescription: header.pinned ? "Unpin" : "Pin")
        pin.contentTintColor = header.pinned ? Theme.pin : .secondaryLabelColor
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

    @objc private func statusChosen(_ sender: Any?) { onStatus(NoteStatus.allCases[status.indexOfSelectedItem]) }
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
