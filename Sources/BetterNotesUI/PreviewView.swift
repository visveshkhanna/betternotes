import AppKit
import BetterNotesCore

/// Shows a note as formatted text.
final class PreviewView: NSScrollView, NSTextViewDelegate {
    var onTask: (Int) -> Void = { _ in }

    // TextKit 1, because only it can draw tables and boxes around text.
    let textView = NSTextView(usingTextLayoutManager: false)
    private var latest: String?
    private var isRendering = false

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
                if latest == nil { replace(result.text) }
            }
            isRendering = false
            finished()
        }
    }

    func clear() {
        latest = nil
        replace(NSAttributedString())
    }

    private func replace(_ text: NSAttributedString) {
        let position = contentView.bounds.origin
        textView.textStorage?.setAttributedString(text)
        textView.scroll(position)
    }

    /// Brings the text this far through the note to the top.
    func scroll(toFraction fraction: Double) {
        guard let layout = textView.layoutManager, let container = textView.textContainer,
              let length = textView.textStorage?.length, length > 0 else { return }
        let character = min(length - 1, max(0, Int(fraction * Double(length))))
        let glyphs = layout.glyphRange(forCharacterRange: NSRange(location: character, length: 1), actualCharacterRange: nil)
        layout.ensureLayout(forGlyphRange: glyphs)
        let line = layout.boundingRect(forGlyphRange: glyphs, in: container)
        textView.scroll(NSPoint(x: 0, y: fraction <= 0 ? 0 : line.minY + textView.textContainerOrigin.y))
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
