import Foundation
import Testing
@testable import BetterNotesCore

@Suite struct MarkdownTests {
    // MARK: Code blocks

    @Test func tracksFences() {
        let text = "a\n```swift\nlet x\n~~~\n````\nafter\n~~~\n```\nstill\n~~~~\nend" as NSString
        let lines = MarkdownLines(text)
        var code: [String] = []
        text.enumerateSubstrings(in: NSRange(location: 0, length: text.length), options: .byLines) { line, range, _, _ in
            if lines.state(at: range.location).isCode { code.append(line!) }
        }
        #expect(code == ["let x", "~~~", "````", "```", "still", "~~~~"])
    }

    /// After any series of edits, the tracked lines must equal a fresh reading of the text.
    @Test func editsMatchAFreshReading() {
        var random = SystemRandomNumberGenerator()
        let pieces = ["\n", "```", "~~~", "a", "\n```\n", "\n\n", "é👍", "`", "````\n", "text\nmore\n", " ", "\r\n"]
        for _ in 0..<30 {
            let text = NSMutableString(string: (0..<20).map { _ in pieces.randomElement()! }.joined())
            var lines = MarkdownLines(text)
            for _ in 0..<100 {
                let start = Int.random(in: 0...text.length, using: &random)
                let length = Int.random(in: 0...min(12, text.length - start), using: &random)
                let new = Bool.random() ? "" : (0..<Int.random(in: 1...4)).map { _ in pieces.randomElement()! }.joined()
                let before = lines
                let old = text.copy() as! NSString
                text.replaceCharacters(in: NSRange(location: start, length: length), with: new)
                let added = new.utf16.count
                let changed = lines.edited(text, range: NSRange(location: start, length: added), change: added - length)
                guard lines == MarkdownLines(text) else {
                    Issue.record("Replacing \(length) at \(start) with \(new.debugDescription) in \((old as String).debugDescription)")
                    return
                }
                // Every line after the edit whose state changed must be reported.
                let rest = NSRange(location: start + added, length: text.length - start - added)
                let newline = text.range(of: "\n", options: .literal, range: rest)
                let after = newline.location == NSNotFound ? text.length : NSMaxRange(newline)
                for location in after..<max(after, text.length)
                where lines.state(at: location) != before.state(at: location - added + length) {
                    #expect(changed?.contains(location) == true)
                }
            }
        }
    }

    // MARK: Highlighting

    private func styled(_ text: String, _ style: MarkdownStyle) -> [String] {
        MarkdownHighlighter.spans(in: text).filter { $0.style == style }.map { (text as NSString).substring(with: $0.range) }
    }

    @Test func findsInlineStyles() {
        #expect(styled("a **bold** and *it* and __b__ _i_", .strong) == ["**bold**", "__b__"])
        #expect(styled("a **bold** and *it* and __b__ _i_", .emphasis) == ["*it*", "_i_"])
        #expect(styled("***both***", .strong) == ["***both***"])
        #expect(styled("***both***", .emphasis) == ["***both***"])
        #expect(styled("~~gone~~ ~5~", .strikethrough) == ["~~gone~~"])
        #expect(styled("snake_case_name 2 * 3 * 4", .emphasis) == [])
        #expect(styled("\\*no\\*", .emphasis) == [])
        #expect(styled("`a *b*` and ``c ` d``", .code) == ["`a *b*`", "``c ` d``"])
        #expect(styled("`a *b*`", .emphasis) == [])
        #expect(styled("[text](https://a.b) ![i](x.png)", .link) == ["[text](https://a.b)", "[i](x.png)"])
        #expect(styled("See https://a.b/c_d_e, ok", .link) == ["https://a.b/c_d_e"])
        #expect(styled("é👍 **x**", .strong) == ["**x**"])
    }

    @Test func findsLineStyles() {
        #expect(styled("## Title\n", .heading(2)) == ["## Title"])
        #expect(styled("#tag", .heading(1)) == [])
        #expect(styled("- [ ] a", .task(isDone: false)) == ["[ ]"])
        #expect(styled("  1. [x] a", .task(isDone: true)) == ["[x]"])
        #expect(styled("- [x] done", .doneText) == ["done"])
        #expect(styled("* * *", .marker) == ["* * *"])
        #expect(styled("> - *q*", .emphasis) == ["*q*"])
        #expect(styled("| a | b |", .table) == ["| a | b |"])
        #expect(styled("```code```", .code) == ["```code```"])
    }

    @Test func strangeLinesStayInBounds() {
        for text in ["*", "[", "[](", "`", "\\", "#", "- ", "-", "1.", "> ", "|", "~~", "***", "[a](b", "http://", "\n"] {
            for span in MarkdownHighlighter.spans(in: text) { #expect(NSMaxRange(span.range) <= text.utf16.count) }
        }
    }

    /// Compares two lengths, because a time limit fails on slow machines. Four times the text takes
    /// 4 to 6 times as long, or 16 times if the work is quadratic. The 20 ms allow for noise in tiny times.
    @Test(arguments: ["[", "*a", "`", "_", "**a ", "[]("])
    func longLinesTakeTimeInProportion(piece: String) {
        func milliseconds(_ length: Int) -> Double {
            let line = String(repeating: piece, count: length / piece.count)
            return (0..<3).map { _ in
                // Time on the processor, which leaves out waiting for other programs.
                let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
                _ = MarkdownHighlighter.spans(in: line)
                return Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1e6
            }.min()!
        }
        #expect(milliseconds(9_900) < milliseconds(2_475) * 10 + 20)
    }

    // MARK: Editing. The selection is written as ‹›, or | when it's empty.

    private func parse(_ marked: String) -> (NSString, NSRange) {
        if let cursor = marked.range(of: "|") {
            let location = marked[..<cursor.lowerBound].utf16.count
            return (marked.replacingOccurrences(of: "|", with: "") as NSString, NSRange(location: location, length: 0))
        }
        let start = marked[..<marked.firstIndex(of: "‹")!].utf16.count
        let end = marked[..<marked.firstIndex(of: "›")!].utf16.count - 1
        return (marked.filter { $0 != "‹" && $0 != "›" } as NSString, NSRange(location: start, length: end - start))
    }

    private func result(_ text: NSString, _ edit: TextEdit?) -> String? {
        guard let edit else { return nil }
        let new = NSMutableString(string: text.replacingCharacters(in: edit.range, with: edit.replacement))
        if edit.selection.length == 0 {
            new.insert("|", at: edit.selection.location)
        } else {
            new.insert("›", at: NSMaxRange(edit.selection))
            new.insert("‹", at: edit.selection.location)
        }
        return new as String
    }

    @Test(arguments: [
        ("- a|", "- a\n- |"), ("- a|b", "- a\n- |b"), ("  * a|\nnext", "  * a\n  * |\nnext"),
        ("9. a|", "9. a\n10. |"), ("2) a|", "2) a\n3) |"), ("- [x] a|", "- [x] a\n- [ ] |"),
        ("- |", "|"), ("a\n  - [ ] |\nb", "a\n|\nb"), ("> a|", "> a\n> |"), ("> - [x] a|", "> - [x] a\n> - [ ] |"), (">> a|", ">> a\n>> |"), ("> |", "|"),
        ("plain|", nil), ("|- a", nil), ("-|", nil),
    ])
    func returnContinuesLists(_ before: String, _ after: String?) {
        let (text, selection) = parse(before)
        #expect(result(text, MarkdownEditing.newLine(in: text, selection: selection)) == after)
    }

    @Test(arguments: [
        ("- a|", false, "  - a|"), ("1. a|", false, "   1. a|"), ("  - a|", true, "- a|"), ("- a|", true, "- a|"),
        ("- ‹a\n- b›\n- c", false, "  - ‹a\n  - b›\n- c"), ("  - ‹a\n  - b›", true, "- ‹a\n- b›"),
        ("\t- a|", true, "- a|"), ("plain|", false, nil),
    ])
    func tabMovesListItems(_ before: String, _ outward: Bool, _ after: String?) {
        let (text, selection) = parse(before)
        #expect(result(text, MarkdownEditing.indent(in: text, selection: selection, outward: outward)) == after)
    }

    @Test(arguments: [
        ("- [ ] a|", "- [x] a|"), ("  1. [X] a|", "  1. [ ] a|"), ("- a|", "- [ ] a|"), ("a|b", "- [ ] a|b"), ("> - [ ] a|", "> - [x] a|"), ("|", "- [ ] |"),
    ])
    func togglesTasks(_ before: String, _ after: String) {
        let (text, selection) = parse(before)
        #expect(result(text, MarkdownEditing.toggleTask(in: text, selection: selection)) == after)
    }

    @Test(arguments: [
        ("a ‹b› c", MarkdownEditing.Wrap.strong, "a **‹b›** c"), ("a **‹b›** c", .strong, "a ‹b› c"),
        ("a ‹**b**› c", .strong, "a ‹b› c"), ("|", .strong, "**|**"), ("**|**", .strong, "|"),
        ("**‹b›**", .emphasis, "***‹b›***"), ("***‹b›***", .emphasis, "**‹b›**"), ("*‹b›*", .emphasis, "‹b›"),
        ("‹b›", .code, "`‹b›`"),
    ])
    func togglesFormatting(_ before: String, _ wrap: MarkdownEditing.Wrap, _ after: String) {
        let (text, selection) = parse(before)
        #expect(result(text, MarkdownEditing.toggle(wrap, in: text, selection: selection)) == after)
    }

    @Test(arguments: [("a|", 2, "## a|"), ("## a|", 2, "a|"), ("## a|", 1, "# a|"), ("# a|", 0, "a|"), ("x\n#|", 1, "x\n|")])
    func setsHeadings(_ before: String, _ level: Int, _ after: String) {
        let (text, selection) = parse(before)
        #expect(result(text, MarkdownEditing.setHeading(level, in: text, selection: selection)) == after)
    }

    @Test func makesAndReadsLinks() {
        let (text, selection) = parse("see ‹this› now")
        #expect(result(text, MarkdownEditing.link(in: text, selection: selection)) == "see [this](|) now")
        #expect(result(text, MarkdownEditing.link(in: text, selection: selection, address: "https://a.b"))
            == "see [this](https://a.b)| now")
        #expect(MarkdownEditing.linkAddress(in: "x [a](https://a.b \"t\") y", at: 4) == "https://a.b")
        #expect(MarkdownEditing.linkAddress(in: "go https://a.b/c.", at: 6) == "https://a.b/c")
        #expect(MarkdownEditing.linkAddress(in: "nothing", at: 2) == nil)
    }

    @Test func findsHeadingsOutsideCode() {
        let text = "# One #\n#not\n```\n# code\n```\n  ### C# notes\n####### seven\n## Émile 🎉 ##\n## C#" as NSString
        let headings = MarkdownEditing.headings(in: text)
        #expect(headings.map(\.title) == ["One", "C# notes", "Émile 🎉", "C#"])
        #expect(headings.map(\.level) == [1, 3, 2, 2])
        #expect(headings.allSatisfy { text.substring(from: $0.location).trimmingCharacters(in: .whitespaces).hasPrefix("#") })
    }
}
