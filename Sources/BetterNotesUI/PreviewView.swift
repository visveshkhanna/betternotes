import AppKit
import BetterNotesCore

/// Shows a note as formatted text.
final class PreviewView: NSScrollView, NSTextViewDelegate {
    var onTask: (Int) -> Void = { _ in }

    // TextKit 1, because only it can draw tables and boxes around text.
    let textView = NSTextView(usingTextLayoutManager: false)
    private var latest: String?
    private var isRendering = false
    private var headings: [Int] = []

    init() {
        super.init(frame: .zero)
        textView.isEditable = false
        textView.drawsBackground = false
        textView.usesFindBar = true
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.layoutManager?.allowsNonContiguousLayout = true
        textView.linkTextAttributes = [.cursor: NSCursor.pointingHand]
        textView.delegate = self
        textView.setAccessibilityLabel("Preview")
        documentView = textView
        hasVerticalScroller = true
        drawsBackground = false
    }

    required init?(coder: NSCoder) { fatalError("Built in code") }

    /// Renders in the background. While one is running, only the newest text waits its turn.
    func show(_ markdown: String, then finished: @escaping () -> Void = {}) {
        latest = markdown
        guard !isRendering else { return }
        isRendering = true
        Task {
            while let next = latest {
                latest = nil
                let result = await Task.detached { MarkdownRenderer.render(next) }.value
                if latest == nil { replace(result.text, headings: result.headings) }
            }
            isRendering = false
            finished()
        }
    }

    func clear() {
        latest = nil
        replace(NSAttributedString(), headings: [])
    }

    private func replace(_ text: NSAttributedString, headings: [Int]) {
        self.headings = headings
        let position = contentView.bounds.origin
        textView.textStorage?.setAttributedString(text)
        textView.scroll(position)
    }

    /// Brings a heading to the top. If the preview counts the headings differently, goes about as far as it should be.
    func scroll(toHeading number: Int, of count: Int, fallback: Double) {
        guard headings.count == count, headings.indices.contains(number) else { return scroll(toFraction: fallback) }
        scroll(toCharacter: headings[number])
    }

    /// Brings the text this far through the note to the top.
    func scroll(toFraction fraction: Double) {
        guard fraction > 0, let length = textView.textStorage?.length, length > 0 else { return textView.scroll(.zero) }
        scroll(toCharacter: min(length - 1, Int(fraction * Double(length))))
    }

    private func scroll(toCharacter character: Int) {
        guard let layout = textView.layoutManager, let container = textView.textContainer else { return }
        let glyphs = layout.glyphRange(forCharacterRange: NSRange(location: character, length: 1), actualCharacterRange: nil)
        layout.ensureLayout(forGlyphRange: glyphs)
        let line = layout.boundingRect(forGlyphRange: glyphs, in: container)
        textView.scroll(NSPoint(x: 0, y: character == 0 ? 0 : line.minY + textView.textContainerOrigin.y))
    }

    func textView(_ textView: NSTextView, clickedOnLink link: Any, at index: Int) -> Bool {
        guard let url = link as? URL else { return true }
        if url.scheme == MarkdownRenderer.taskScheme {
            if let number = Int(url.absoluteString.dropFirst(MarkdownRenderer.taskScheme.count + 1)) { onTask(number) }
        } else if url.isSafeToOpen {
            NSWorkspace.shared.open(url)
        }
        return true
    }
}

extension URL {
    /// Only web and mail links open. A note could come from anywhere, and other kinds can start programs.
    var isSafeToOpen: Bool { ["http", "https", "mailto"].contains(scheme?.lowercased()) }
}
