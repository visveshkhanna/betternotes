import Foundation
import Testing
@testable import BetterNotesCore

@Suite struct FrontMatterTests {
    @Test func readsTheFieldsTheAppUses() {
        let document = NoteDocument(text: """
        ---
        title: "Q1: plan"
        created: 2026-12-24T10:00:00Z
        tags: [swift, "a, b", 'it''s']
        status: on-hold
        pinned: true # keep on top
        ---

        Body
        """)
        #expect(document.header.title == "Q1: plan")
        #expect(document.header.created == Date(timeIntervalSince1970: 1_798_106_400))
        #expect(document.header.tags == ["swift", "a, b", "it's"])
        #expect(document.header.status == .onHold)
        #expect(document.header.pinned)
        #expect(document.body == "Body")
    }

    @Test func readsListTags() {
        #expect(NoteDocument(text: "---\ntags:\n  - one\n# note\n  - \"two\"\n---\n").header.tags == ["one", "two"])
        #expect(NoteDocument(text: "---\ntags: one, two\n---\n").header.tags == ["one", "two"])
    }

    @Test(arguments: [
        "", "plain", "\n\nleading blanks", "---", "---\n", "---\nno closing\n", "---\ntitle: x\n---",
        "---\ntitle: x\n---\nno gap", "---\ntitle: x\n---\n\n\n\nthree blanks",
        "---\r\ntitle: x\r\ntags:\r\n  - a\r\n---\r\n\r\nwindows\r\n",
        "---\n# comment\n\nnested:\n  deep: 1\n  list:\n    - a\nother: |\n  text\n---\n\nbody",
        "---\nThis is a rule, not a header.\n---\n", "# é 日本語 👩‍👩‍👧\n",
    ])
    func keepsEveryByte(_ text: String) {
        #expect(Array(NoteDocument(text: text).text.utf8) == Array(text.utf8))
    }

    @Test func horizontalRulesAreNotAHeader() {
        let text = "---\nThis is a rule, not a header.\n---\nmore"
        #expect(NoteDocument(text: text).body == text)
    }

    @Test func changingOneFieldLeavesTheRestAlone() {
        var document = NoteDocument(text: "---\nauthor:   me   # odd spacing\ntags:\n  - a\n  - b\ncustom: {x: 1}\n---\n\nBody")
        document.header.tags = ["a", "c d"]
        document.header.status = .active
        #expect(document.text
            == "---\nauthor:   me   # odd spacing\ntags: [a, c d]\ncustom: {x: 1}\nstatus: active\n---\n\nBody")
    }

    @Test func addsAndRemovesTheHeader() {
        var document = NoteDocument(text: "Body")
        document.header.pinned = true
        #expect(document.text == "---\npinned: true\n---\n\nBody")
        document.header.pinned = false
        #expect(document.text == "Body")
    }

    @Test(arguments: ["yes", "a: b", "#tag", "it's", "say \"hi\"", "back\\slash", "2026", "- dash", "a, b", "[x]", "日本"])
    func writtenValuesReadBackTheSame(_ value: String) {
        var header = FrontMatter()
        header.title = value
        header.tags = [value, "other"]
        let read = NoteDocument(text: header.text).header
        #expect(read.title == value)
        #expect(read.tags == [value, "other"])
    }
}
