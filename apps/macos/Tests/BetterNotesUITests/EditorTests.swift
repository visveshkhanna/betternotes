import AppKit
import Testing
@testable import BetterNotesCore
@testable import BetterNotesUI

/// Types into the real editor view and checks what is drawn.
@MainActor
@Suite(.serialized) struct EditorTests {
    let window: NSWindow
    let view = NoteTextView(usingTextLayoutManager: true)
    let styler = MarkdownStyler()
    let undo = UndoOwner()

    @MainActor final class UndoOwner: NSObject, NSTextViewDelegate {
        let manager = UndoManager()
        func undoManager(for view: NSTextView) -> UndoManager? { manager }
    }

    init() {
        _ = NSApplication.shared
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        view.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        view.isRichText = false
        view.allowsUndo = true
        view.delegate = undo
        window.contentView = view
        styler.attach(to: view)
        window.makeFirstResponder(view)
    }

    func set(_ text: String, cursor: Int? = nil) {
        view.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: Theme.bodyAttributes))
        view.setSelectedRange(NSRange(location: cursor ?? text.utf16.count, length: 0))
    }

    /// The font used on screen for the paragraph at a position.
    func drawnFont(at location: Int) async -> NSFont? {
        try? await Task.sleep(for: .milliseconds(30))
        let layout = view.textLayoutManager!, content = view.textContentStorage!
        layout.ensureLayout(for: content.documentRange)
        var font: NSFont?
        layout.enumerateTextLayoutFragments(from: content.location(content.documentRange.location, offsetBy: location)) {
            font = $0.textLineFragments.first?.attributedString.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
            return false
        }
        return font
    }

    @Test func drawsHeadingsWithoutChangingTheText() async {
        set("# Title\nbody")
        #expect(await drawnFont(at: 0)?.pointSize == 24)
        #expect(await drawnFont(at: 8)?.pointSize == Theme.bodySize)
        let stored = view.textStorage?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        #expect(stored?.pointSize == Theme.bodySize)
    }

    @Test func openingACodeBlockRedrawsTheLinesBelow() async {
        set("intro\n\nlet x = 1\n# not a heading", cursor: 6)
        #expect(await drawnFont(at: 8)?.isFixedPitch == false)
        view.insertText("```", replacementRange: view.selectedRange())
        #expect(await drawnFont(at: 11)?.isFixedPitch == true)
        #expect(await drawnFont(at: 21)?.isFixedPitch == true)
        view.undoManager?.undo()
        #expect(view.string.hasPrefix("intro\n\nlet"))
        #expect(await drawnFont(at: 8)?.isFixedPitch == false)
        #expect(await drawnFont(at: 18)?.pointSize == 24)
    }

    @Test func returnAndTabWorkInListsAndUndo() {
        set("- one")
        view.insertNewline(nil)
        view.insertText("two", replacementRange: view.selectedRange())
        view.insertTab(nil)
        #expect(view.string == "- one\n  - two")
        view.insertNewline(nil)
        view.insertNewline(nil)
        #expect(view.string == "- one\n  - two\n")
        while view.undoManager?.canUndo == true { view.undoManager?.undo() }
        #expect(view.string == "- one")
    }

    @Test func codeBlocksGetPlainReturnsAndTabs() {
        set("```\n- a")
        view.insertNewline(nil)
        view.insertTab(nil)
        #expect(view.string == "```\n- a\n\t")
    }

    @Test func clickingABoxTicksTheTaskAndKeepsTheCursor() {
        set("- [ ] a\ntext", cursor: 10)
        #expect(view.clickTask(at: 3))
        #expect(view.string == "- [x] a\ntext")
        #expect(view.selectedRange().location == 10)
        #expect(!view.clickTask(at: 6))
        view.isEditable = false
        #expect(!view.clickTask(at: 3))
    }

    @Test func onlyWebAndMailLinksOpen() {
        set("[a](https://a.b) [b](file:///Applications/x.app) [c](javascript:1) [d](mailto:a@b.c)")
        #expect(view.webLink(at: 1)?.absoluteString == "https://a.b")
        #expect(view.webLink(at: 19) == nil)
        #expect(view.webLink(at: 52) == nil)
        #expect(view.webLink(at: 70)?.scheme == "mailto")
    }
}
