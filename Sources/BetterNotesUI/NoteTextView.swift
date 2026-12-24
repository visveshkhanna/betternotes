import AppKit
import BetterNotesCore

/// The note editor. Markdown behaviour lives in `MarkdownEditing`; this applies it as ordinary typing.
final class NoteTextView: NSTextView {
    private var string16: NSString { textStorage?.mutableString ?? "" }

    /// Goes through the same steps as typing, so undo and saving work.
    private func apply(_ edit: TextEdit?) -> Bool {
        guard let edit, isEditable, shouldChangeText(in: edit.range, replacementString: edit.replacement) else { return false }
        breakUndoCoalescing()
        textStorage?.replaceCharacters(
            in: edit.range, with: NSAttributedString(string: edit.replacement, attributes: Theme.bodyAttributes))
        didChangeText()
        breakUndoCoalescing()
        setSelectedRange(edit.selection)
        scrollRangeToVisible(edit.selection)
        return true
    }

    private var isInCode: Bool { isCode(selectedRange().location) }
    var isCode: (Int) -> Bool = { _ in false }

    // MARK: Keys

    override func insertNewline(_ sender: Any?) {
        if !isInCode, !hasMarkedText(), apply(MarkdownEditing.newLine(in: string16, selection: selectedRange())) { return }
        super.insertNewline(sender)
    }

    override func insertTab(_ sender: Any?) {
        if !isInCode, apply(MarkdownEditing.indent(in: string16, selection: selectedRange(), outward: false)) { return }
        super.insertTab(sender)
    }

    override func insertBacktab(_ sender: Any?) {
        if !isInCode, apply(MarkdownEditing.indent(in: string16, selection: selectedRange(), outward: true)) { return }
        super.insertBacktab(sender)
    }

    // MARK: Format menu

    @objc func toggleStrong(_ sender: Any?) { toggle(.strong) }
    @objc func toggleEmphasis(_ sender: Any?) { toggle(.emphasis) }
    @objc func toggleStrikethrough(_ sender: Any?) { toggle(.strikethrough) }
    @objc func toggleCode(_ sender: Any?) { toggle(.code) }

    private func toggle(_ wrap: MarkdownEditing.Wrap) {
        _ = apply(MarkdownEditing.toggle(wrap, in: string16, selection: selectedRange()))
    }

    @objc func insertLink(_ sender: Any?) {
        _ = apply(MarkdownEditing.link(in: string16, selection: selectedRange()))
    }

    @objc func setHeading(_ sender: NSMenuItem) {
        _ = apply(MarkdownEditing.setHeading(sender.tag, in: string16, selection: selectedRange()))
    }

    @objc func toggleTask(_ sender: Any?) {
        _ = apply(MarkdownEditing.toggleTask(in: string16, selection: selectedRange()))
    }

    override func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let formatting = [
            #selector(toggleStrong(_:)), #selector(toggleEmphasis(_:)), #selector(toggleStrikethrough(_:)),
            #selector(toggleCode(_:)), #selector(insertLink(_:)), #selector(setHeading(_:)), #selector(toggleTask(_:)),
        ]
        if let action = item.action, formatting.contains(action) { return isEditable }
        return super.validateMenuItem(item)
    }

    // MARK: Pasting and clicking

    /// Pasting keeps only the words, so notes stay plain Markdown.
    /// An address pasted over selected words turns them into a link.
    override func paste(_ sender: Any?) {
        let selection = selectedRange()
        if selection.length > 0, !isInCode,
           let address = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
           address.hasPrefix("https://") || address.hasPrefix("http://"), !address.contains(where: \.isWhitespace),
           !string16.substring(with: selection).contains(where: \.isNewline),
           apply(MarkdownEditing.link(in: string16, selection: selection, address: address)) { return }
        pasteAsPlainText(sender)
    }

    override func mouseDown(with event: NSEvent) {
        if let location = character(at: event) {
            if event.modifierFlags.contains(.command), let link = webLink(at: location) {
                NSWorkspace.shared.open(link)
                return
            }
            if event.clickCount == 1, event.modifierFlags.isDisjoint(with: [.shift, .option, .command, .control]),
               clickTask(at: location) { return }
        }
        super.mouseDown(with: event)
    }

    /// Ticks the task whose box is at this position, leaving the cursor where it was.
    func clickTask(at location: Int) -> Bool {
        guard isEditable, !isCode(location), MarkdownEditing.isTaskBox(in: string16, at: location) else { return false }
        let selection = selectedRange()
        guard apply(MarkdownEditing.toggleTask(in: string16, selection: NSRange(location: location, length: 0)))
        else { return false }
        setSelectedRange(selection)
        return true
    }

    /// Only web and mail links open. A note could come from anywhere, and other kinds can start programs.
    func webLink(at location: Int) -> URL? {
        guard !isCode(location), let address = MarkdownEditing.linkAddress(in: string16, at: location),
              let url = URL(string: address), ["http", "https", "mailto"].contains(url.scheme?.lowercased())
        else { return nil }
        return url
    }

    /// The character under the pointer, or nil if it isn't over any text.
    private func character(at event: NSEvent) -> Int? {
        let point = convert(event.locationInWindow, from: nil)
        let location = characterIndexForInsertion(at: point)
        for candidate in [location, location - 1] where candidate >= 0 && candidate < string16.length {
            let frame = firstRect(forCharacterRange: NSRange(location: candidate, length: 1), actualRange: nil)
            if let window, frame.contains(window.convertPoint(toScreen: event.locationInWindow)) { return candidate }
        }
        return nil
    }
}
