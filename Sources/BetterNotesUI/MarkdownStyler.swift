import AppKit
import BetterNotesCore

/// Styles Markdown as each paragraph is laid out.
///
/// The text itself keeps plain attributes. TextKit asks for a paragraph only when it's about to be
/// on screen, so the length of the note doesn't matter.
@MainActor
final class MarkdownStyler: NSObject, @preconcurrency NSTextContentStorageDelegate, @preconcurrency NSTextStorageDelegate {
    private var lines = MarkdownLines()
    private weak var textView: NoteTextView?

    func attach(to textView: NoteTextView) {
        self.textView = textView
        textView.textContentStorage?.delegate = self
        textView.textStorage?.delegate = self
        textView.isCode = { [weak self] in self?.lines.state(at: $0).isCode ?? false }
    }

    func textStorage(
        _ storage: NSTextStorage, didProcessEditing mask: NSTextStorageEditActions, range: NSRange, changeInLength change: Int
    ) {
        guard mask.contains(.editedCharacters),
              let changed = lines.edited(storage.mutableString, range: range, change: change) else { return }
        // Lines after the edit moved into or out of a code block. Redraw them once this edit is finished.
        DispatchQueue.main.async { [weak self] in self?.redraw(changed) }
    }

    /// Reporting an attribute change makes TextKit ask for these paragraphs again.
    /// Invalidating the layout isn't enough: it would reuse the ones it has.
    private func redraw(_ range: NSRange) {
        guard let content = textView?.textContentStorage, let storage = content.textStorage else { return }
        let range = NSIntersectionRange(range, NSRange(location: 0, length: storage.length))
        guard range.length > 0 else { return }
        content.performEditingTransaction {
            storage.edited(.editedAttributes, range: range, changeInLength: 0)
        }
    }

    func textContentStorage(_ storage: NSTextContentStorage, textParagraphWith range: NSRange) -> NSTextParagraph? {
        guard let text = storage.textStorage?.mutableString.substring(with: range) else { return nil }
        return NSTextParagraph(attributedString: Self.style(text, state: lines.state(at: range.location)))
    }

    static func style(_ text: String, state: FenceState) -> NSAttributedString {
        let result = NSMutableAttributedString(string: text, attributes: Theme.bodyAttributes)
        for span in MarkdownHighlighter.spans(in: text, state: state) {
            let range = span.range
            func color(_ color: NSColor) { result.addAttribute(.foregroundColor, value: color, range: range) }
            switch span.style {
            case .heading(let level):
                let size: CGFloat = [24, 20, 17][safe: level - 1] ?? Theme.bodySize
                result.addAttribute(.font, value: Fonts.font(size: size, traits: .bold), range: range)
            case .strong: Fonts.add(.bold, to: result, range)
            case .emphasis: Fonts.add(.italic, to: result, range)
            case .strikethrough:
                result.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: range)
            case .code:
                Fonts.add(.monoSpace, to: result, range)
                color(Theme.code)
            case .codeBlock, .table: Fonts.add(.monoSpace, to: result, range)
            case .quote: color(.secondaryLabelColor)
            case .link: color(Theme.link)
            case .marker: color(Theme.faint)
            case .listMarker:
                color(Theme.pin)
                hang(result, after: range)
            case .task(let isDone): color(isDone ? Theme.faint : Theme.pin)
            case .doneText: color(.secondaryLabelColor)
            }
        }
        return result
    }

    /// Lines up a list item's wrapped lines with its first word.
    private static func hang(_ result: NSMutableAttributedString, after marker: NSRange) {
        let prefix = NSRange(location: 0, length: min(NSMaxRange(marker) + 1, result.length))
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineHeightMultiple = Theme.lineHeight
        paragraph.headIndent = min(result.attributedSubstring(from: prefix).size().width, 200)
        result.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: result.length))
    }
}

/// Fonts are looked up for every styled word, so each one is made only once.
enum Fonts {
    private struct Key: Hashable, Sendable {
        let size: CGFloat
        let traits: NSFontDescriptor.SymbolicTraits.RawValue
    }
    /// Only touched while holding the lock. Fonts themselves never change.
    nonisolated(unsafe) private static var fonts: [Key: NSFont] = [:]
    private static let lock = NSLock()

    static func font(size: CGFloat, traits: NSFontDescriptor.SymbolicTraits) -> NSFont {
        let key = Key(size: size, traits: traits.rawValue)
        lock.lock()
        defer { lock.unlock() }
        if let known = fonts[key] { return known }
        let weight: NSFont.Weight = traits.contains(.bold) ? .bold : .regular
        // Monospaced letters look larger than the text around them.
        var font = traits.contains(.monoSpace)
            ? NSFont.monospacedSystemFont(ofSize: size * 0.9, weight: weight) : NSFont.systemFont(ofSize: size, weight: weight)
        if traits.contains(.italic) { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
        fonts[key] = font
        return font
    }

    static func add(_ trait: NSFontDescriptor.SymbolicTraits, to text: NSMutableAttributedString, _ range: NSRange) {
        text.enumerateAttribute(.font, in: range) { value, range, _ in
            guard let old = value as? NSFont else { return }
            var traits = old.fontDescriptor.symbolicTraits.intersection([.bold, .italic, .monoSpace])
            let size = traits.contains(.monoSpace) ? old.pointSize / 0.9 : old.pointSize
            traits.insert(trait)
            text.addAttribute(.font, value: font(size: size, traits: traits), range: range)
        }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
