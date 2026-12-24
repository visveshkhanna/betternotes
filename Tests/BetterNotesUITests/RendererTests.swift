import AppKit
import Testing
@testable import BetterNotesUI

@Suite struct RendererTests {
    private func render(_ text: String) -> NSAttributedString { MarkdownRenderer.render(text).text }

    private func attribute<T>(_ key: NSAttributedString.Key, of part: String, in text: NSAttributedString) -> T? {
        let range = (text.string as NSString).range(of: part)
        guard range.location != NSNotFound else { return nil }
        return text.attribute(key, at: range.location, effectiveRange: nil) as? T
    }

    @Test func formatsWords() {
        let text = render("# Big\n\n**bold** *it* `code` ~~gone~~ [link](https://a.b)")
        #expect((attribute(.font, of: "Big", in: text) as NSFont?)?.pointSize == 26)
        #expect((attribute(.font, of: "bold", in: text) as NSFont?)?.fontDescriptor.symbolicTraits.contains(.bold) == true)
        #expect((attribute(.font, of: "it", in: text) as NSFont?)?.fontDescriptor.symbolicTraits.contains(.italic) == true)
        #expect((attribute(.font, of: "code", in: text) as NSFont?)?.isFixedPitch == true)
        #expect((attribute(.strikethroughStyle, of: "gone", in: text) as Int?) == 1)
        #expect((attribute(.link, of: "link", in: text) as URL?)?.absoluteString == "https://a.b")
    }

    @Test func numbersAndNestsLists() {
        let text = render("3. three\n4. four\n   - inner\n\n     more\n- [x] done\n- [ ] open")
        #expect(text.string == "3.\tthree\n4.\tfour\n◦\tinner\nmore\n☑\tdone\n☐\topen\n")
        let inner: NSParagraphStyle? = attribute(.paragraphStyle, of: "inner", in: text)
        let three: NSParagraphStyle? = attribute(.paragraphStyle, of: "three", in: text)
        #expect(inner!.headIndent > three!.headIndent)
    }

    @Test func keepsCodeTogetherInOneBox() {
        let text = render("```swift\na\n\n# b\n```\nafter")
        #expect(text.string == "a\u{2028}\u{2028}# b\nafter\n")
        let box: NSParagraphStyle? = attribute(.paragraphStyle, of: "# b", in: text)
        #expect(box?.textBlocks.count == 1)
    }

    @Test func buildsTablesIncludingEmptyCells() {
        let text = render("| a | b |\n|--:|---|\n| 1 |  |\n|  | 2 |\n\nafter")
        var cells: [[Int]] = []
        text.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            for block in (value as? NSParagraphStyle)?.textBlocks ?? [] {
                if let cell = block as? NSTextTableBlock { cells.append([cell.startingRow, cell.startingColumn]) }
            }
        }
        #expect(cells == [[0, 0], [0, 1], [1, 0], [1, 1], [2, 0], [2, 1]])
        #expect((attribute(.paragraphStyle, of: "1", in: text) as NSParagraphStyle?)?.alignment == .right)
        #expect((attribute(.paragraphStyle, of: "after", in: text) as NSParagraphStyle?)?.textBlocks.isEmpty == true)
    }

    @Test func numbersTasksInOrder() {
        let text = render("- [ ] a\n- [x] b\n\n```\n- [ ] no\n```\n\n1. [ ] c")
        var links: [String] = []
        text.enumerateAttribute(.link, in: NSRange(location: 0, length: text.length)) { value, _, _ in
            if let url = value as? URL { links.append(url.absoluteString) }
        }
        #expect(links == ["betternotes-task:0", "betternotes-task:1", "betternotes-task:2"])
    }

    /// Four spaces make this code to the parser, but it looks like a task to the editor.
    @Test func tasksCannotBeClickedWhenTheCountIsUnclear() {
        let text = render("text\n\n    - [ ] code\n\ntext\n\n- [ ] real")
        #expect(text.string.contains("☐"))
        #expect((attribute(.link, of: "☐", in: text) as URL?) == nil)
    }

    /// Lays the text out as the preview does and checks that blocks use the available width.
    @MainActor @Test(arguments: ["> A short quote", "```\nlet value = 1\n```", "- item\n\n  > nested quote", "plain words here"])
    func blocksUseTheWholeWidth(_ text: String) {
        let view = PreviewView()
        view.frame = NSRect(x: 0, y: 0, width: 400, height: 400)
        view.layoutSubtreeIfNeeded()
        view.textView.textStorage?.setAttributedString(render(text))
        let layout = view.textView.layoutManager!
        layout.ensureLayout(for: view.textView.textContainer!)
        var widest: CGFloat = 0
        layout.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: layout.numberOfGlyphs)) { _, used, _, _, _ in
            widest = max(widest, used.width)
        }
        #expect(widest > 70)
        #expect(widest <= 400)
    }

    @Test(arguments: ["", "\n", "# ", "- ", "- [ ]", "> ", "|", "| a |\n|---|", "```", "---", "<b>", "![](x)", "[", "&amp;"])
    func survivesFragments(_ text: String) {
        _ = render(text)
    }

    @Test func knowsWhereHeadingsStart() {
        let result = MarkdownRenderer.render("# One\n\ntext\n\n## Two *words*")
        #expect(result.headings.map { (result.text.string as NSString).substring(from: $0).prefix(3) } == ["One", "Two"])
    }
}
