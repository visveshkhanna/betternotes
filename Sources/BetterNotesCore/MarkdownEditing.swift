import Foundation

/// One change to the text and where the selection goes afterwards.
public struct TextEdit: Equatable, Sendable {
    public let range: NSRange
    public let replacement: String
    public let selection: NSRange
}

/// What the editor's keys and commands do to Markdown text.
public enum MarkdownEditing {
    public enum Wrap: String, Sendable {
        case strong = "**", emphasis = "*", strikethrough = "~~", code = "`"
    }

    private struct Line {
        let range: NSRange
        /// Without the line ending.
        let text: [UInt16]
        /// Spaces and quote marks before the line's own content.
        let indent: Int
        let item: ListItem?
        var isQuoted: Bool { text[..<indent].contains(.quote) }

        init(_ all: NSString, at location: Int) {
            range = all.lineRange(for: NSRange(location: location, length: 0))
            var characters = Array(all.substring(with: range).utf16)
            while let last = characters.last, last == 0x0A || last == 0x0D { characters.removeLast() }
            text = characters
            indent = characters.prefix { $0 == 0x20 || $0 == 0x09 || $0 == .quote }.count
            item = ListItem(characters[indent...])
        }

        func string(_ range: Range<Int>) -> String { String(decoding: text[range], as: UTF16.self) }
    }

    /// Return inside a list or quote starts the next item. On an empty item it ends the list.
    /// Nil means an ordinary new line.
    public static func newLine(in text: NSString, selection: NSRange) -> TextEdit? {
        let line = Line(text, at: selection.location)
        let cursor = selection.location - line.range.location
        var prefix: String
        let contentStart: Int
        if let item = line.item {
            contentStart = line.indent + item.contentOffset
            let marker = line.string(line.indent..<(line.indent + item.markerLength))
            let next = item.number.map { "\($0 + 1)\(marker.last!)" } ?? marker
            prefix = line.string(0..<line.indent) + next + " " + (item.isDone == nil ? "" : "[ ] ")
        } else if line.isQuoted {
            contentStart = line.indent
            prefix = line.string(0..<contentStart)
            if !prefix.hasSuffix(" ") { prefix += " " }
        } else {
            return nil
        }
        // Before the text, Return just moves the item down.
        guard cursor >= min(contentStart, line.text.count) else { return nil }
        if contentStart >= line.text.count, selection.length == 0 {
            let range = NSRange(location: line.range.location, length: line.text.count)
            return TextEdit(range: range, replacement: "", selection: NSRange(location: range.location, length: 0))
        }
        let replacement = "\n" + prefix
        return TextEdit(
            range: selection, replacement: replacement,
            selection: NSRange(location: selection.location + replacement.utf16.count, length: 0))
    }

    /// Moves the selected list items in or out a level. Nil if the selection isn't in a list.
    public static func indent(in text: NSString, selection: NSRange, outward: Bool) -> TextEdit? {
        let block = text.lineRange(for: selection)
        let first = Line(text, at: block.location)
        guard first.item != nil, !first.isQuoted else { return nil }
        var result = ""
        var selectionStart = selection.location, selectionEnd = NSMaxRange(selection)
        var location = block.location
        repeat {
            let line = Line(text, at: location)
            let old = text.substring(with: line.range)
            // Children line up with their parent's text: two spaces under "-", three under "1.".
            let step = line.item?.number == nil ? 2 : 3
            var change = 0
            if outward {
                change = -(line.text.first == 0x09 ? 1 : min(step, line.text.prefix { $0 == 0x20 }.count))
                result += old.dropFirst(-change)
            } else if line.text.isEmpty {
                result += old
            } else {
                change = step
                result += String(repeating: " ", count: step) + old
            }
            if line.range.location < selection.location || line.range.location == block.location {
                selectionStart = max(line.range.location, selectionStart + change)
            }
            selectionEnd = max(selectionStart, selectionEnd + change)
            location = NSMaxRange(line.range)
        } while location < NSMaxRange(block)
        return TextEdit(
            range: block, replacement: result,
            selection: NSRange(location: selectionStart, length: selectionEnd - selectionStart))
    }

    /// Ticks or unticks the task on this line. A plain line or list item becomes a task.
    public static func toggleTask(in text: NSString, selection: NSRange) -> TextEdit {
        let line = Line(text, at: selection.location)
        let start = line.range.location + line.indent
        func edit(_ offset: Int, _ length: Int, _ replacement: String) -> TextEdit {
            let range = NSRange(location: start + offset, length: length)
            let change = replacement.utf16.count - length
            let moved = selection.location >= NSMaxRange(range) ? selection.location + change : selection.location
            return TextEdit(range: range, replacement: replacement, selection: NSRange(location: moved, length: selection.length))
        }
        guard let item = line.item else { return edit(0, 0, "- [ ] ") }
        guard let box = item.boxOffset, let isDone = item.isDone else { return edit(item.contentOffset, 0, "[ ] ") }
        return edit(box + 1, 1, isDone ? " " : "x")
    }

    /// The task box at a position, if there is one, so that clicking it can toggle the task.
    public static func isTaskBox(in text: NSString, at location: Int) -> Bool {
        guard location < text.length else { return false }
        let line = Line(text, at: location)
        guard let box = line.item?.boxOffset else { return false }
        let start = line.range.location + line.indent + box
        return (start..<(start + 3)).contains(location)
    }

    /// Where every task's box starts, from the top of the note, leaving out code blocks.
    public static func taskBoxes(in text: NSString) -> [Int] {
        var boxes: [Int] = []
        eachLineOutsideCode(of: text) { line in
            // Tasks can be inside quotes.
            let content = line.drop { $0 == 0x20 || $0 == 0x09 || $0 == .quote }
            if let box = ListItem(content)?.boxOffset { boxes.append(content.startIndex + box) }
        }
        return boxes
    }

    public struct Heading: Equatable, Sendable {
        public let level: Int
        public let title: String
        public let location: Int
    }

    /// The `#` headings from the top of the note, leaving out code blocks.
    public static func headings(in text: NSString) -> [Heading] {
        var headings: [Heading] = []
        eachLineOutsideCode(of: text) { line in
            let content = line.drop { $0 == 0x20 }
            let level = content.prefix { $0 == 0x23 }.count
            let rest = content.dropFirst(level)
            guard content.startIndex - line.startIndex < 4, (1...6).contains(level),
                  rest.first.map({ $0 == 0x20 || $0 == 0x09 }) == true else { return }
            var title = String(decoding: rest, as: UTF16.self).trimmingCharacters(in: .whitespacesAndNewlines)
            // "## Title ##" is the same heading as "## Title".
            let end = title.reversed().prefix { $0 == "#" }.count
            if end == title.count || title.dropLast(end).last == " " {
                title = title.dropLast(end).trimmingCharacters(in: .whitespaces)
            }
            headings.append(Heading(level: level, title: title, location: line.startIndex))
        }
        return headings
    }

    private static func eachLineOutsideCode(of text: NSString, _ visit: (ArraySlice<UInt16>) -> Void) {
        var state = FenceState.none
        var characters = [UInt16](repeating: 0, count: text.length)
        text.getCharacters(&characters, range: NSRange(location: 0, length: text.length))
        var start = 0
        while start < characters.count {
            let end = characters[start...].firstIndex(of: 0x0A).map { $0 + 1 } ?? characters.count
            let line = characters[start..<end]
            let wasCode = state.isCode
            state = state.after(line).state
            if !wasCode, !state.isCode { visit(line) }
            start = end
        }
    }

    /// Adds formatting around the selection, or removes it if it's already there.
    public static func toggle(_ wrap: Wrap, in text: NSString, selection: NSRange) -> TextEdit {
        let mark = wrap.rawValue
        let length = mark.utf16.count
        let selected = text.substring(with: selection)
        func has(_ location: Int) -> Bool {
            guard location >= 0, location + length <= text.length,
                  text.substring(with: NSRange(location: location, length: length)) == mark else { return false }
            guard wrap == .emphasis else { return true }
            // One star of a "**" pair isn't italic, but the third star of "***" is.
            var first = location, last = location
            while first > 0, text.character(at: first - 1) == .star { first -= 1 }
            while last + 1 < text.length, text.character(at: last + 1) == .star { last += 1 }
            return (last - first + 1) % 2 == 1
        }
        if has(selection.location - length), has(NSMaxRange(selection)) {
            return TextEdit(
                range: NSRange(location: selection.location - length, length: selection.length + 2 * length),
                replacement: selected, selection: NSRange(location: selection.location - length, length: selection.length))
        }
        if selection.length >= 2 * length, has(selection.location), has(NSMaxRange(selection) - length) {
            let inner = (selected as NSString).substring(with: NSRange(location: length, length: selection.length - 2 * length))
            return TextEdit(
                range: selection, replacement: inner,
                selection: NSRange(location: selection.location, length: selection.length - 2 * length))
        }
        return TextEdit(
            range: selection, replacement: mark + selected + mark,
            selection: NSRange(location: selection.location + length, length: selection.length))
    }

    /// Makes a link. With text selected, the cursor goes where the address belongs.
    public static func link(in text: NSString, selection: NSRange, address: String = "") -> TextEdit {
        let selected = text.substring(with: selection)
        let start = selection.location + 1
        let end = start + selection.length
        let cursor = selected.isEmpty ? start : address.isEmpty ? end + 2 : end + 3 + address.utf16.count
        return TextEdit(
            range: selection, replacement: "[\(selected)](\(address))", selection: NSRange(location: cursor, length: 0))
    }

    /// Sets the line's heading level. Zero, or the level it already has, makes it plain text.
    public static func setHeading(_ level: Int, in text: NSString, selection: NSRange) -> TextEdit {
        let line = Line(text, at: selection.location)
        let hashes = line.text.prefix { $0 == .hash }.count
        let isHeading = (1...6).contains(hashes) && (hashes == line.text.count || line.text[hashes] == 0x20)
        let old = isHeading ? hashes + line.text.dropFirst(hashes).prefix { $0 == 0x20 }.count : 0
        let new = level == 0 || (isHeading && hashes == level) ? "" : String(repeating: "#", count: level) + " "
        let start = max(line.range.location, selection.location + new.utf16.count - old)
        return TextEdit(
            range: NSRange(location: line.range.location, length: old), replacement: new,
            selection: NSRange(location: start, length: selection.length))
    }

    /// The address of the link at a position, for opening it.
    public static func linkAddress(in text: NSString, at location: Int) -> String? {
        guard location < text.length else { return nil }
        let line = Line(text, at: location)
        let offset = location - line.range.location
        let spans = MarkdownHighlighter.spans(in: String(decoding: line.text, as: UTF16.self))
        guard let span = spans.first(where: { $0.style == .link && $0.range.contains(offset) }) else { return nil }
        let link = line.string(span.range.location..<NSMaxRange(span.range))
        guard link.hasPrefix("["), let open = link.range(of: "](", options: .backwards) else { return link }
        let address = link[open.upperBound...].dropLast().trimmingCharacters(in: .whitespaces)
        // Leave out a title: [text](address "title").
        return address.split(separator: " ").first.map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: "<>")) }
    }
}
