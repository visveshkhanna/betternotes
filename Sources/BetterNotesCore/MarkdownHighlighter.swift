import Foundation

public enum MarkdownStyle: Equatable, Sendable {
    case heading(Int)
    case strong, emphasis, strikethrough
    case code
    /// A whole line inside a fenced block.
    case codeBlock
    case quote
    case table
    case link
    /// Symbols that format the text around them, such as `**` and `#`.
    case marker
    case listMarker
    case task(isDone: Bool)
    /// The text of a finished task.
    case doneText
}

public struct MarkdownSpan: Equatable, Sendable {
    public let range: NSRange
    public let style: MarkdownStyle

    init(_ start: Int, _ end: Int, _ style: MarkdownStyle) {
        range = NSRange(location: start, length: end - start)
        self.style = style
    }
}

/// Finds what to style in one line. It aims to look right while typing, not to follow every Markdown rule.
public enum MarkdownHighlighter {
    /// Longer lines are left plain. They are data, not writing.
    static let longestLine = 10_000

    public static func spans(in text: String, state: FenceState = .none) -> [MarkdownSpan] {
        let line = Array(text.utf16)
        guard line.count <= longestLine else { return [] }
        var end = line.count
        while end > 0, line[end - 1] == 0x0A || line[end - 1] == 0x0D { end -= 1 }
        guard end > 0 else { return [] }

        let fence = state.after(line)
        if fence.isFence { return [MarkdownSpan(0, end, .codeBlock), MarkdownSpan(0, end, .marker)] }
        if state.isCode { return [MarkdownSpan(0, end, .codeBlock)] }

        var spans: [MarkdownSpan] = []
        var start = 0
        func skipSpaces() { while start < end, line[start] == 0x20 || line[start] == 0x09 { start += 1 } }

        skipSpaces()
        if start < end, line[start] == .quote {
            spans.append(MarkdownSpan(0, end, .quote))
            while start < end, line[start] == .quote {
                spans.append(MarkdownSpan(start, start + 1, .marker))
                start += 1
                skipSpaces()
            }
        }
        if start < end, line[start] == .hash {
            let level = line[start..<end].prefix { $0 == .hash }.count
            if level <= 6, start + level == end || line[start + level] == 0x20 {
                spans.append(MarkdownSpan(start, end, .heading(level)))
                spans.append(MarkdownSpan(start, start + level, .marker))
                start += level
            }
        } else if isRule(line[start..<end]) {
            return spans + [MarkdownSpan(start, end, .marker)]
        } else if start < end, line[start] == .pipe {
            spans.append(MarkdownSpan(start, end, .table))
            for index in start..<end where line[index] == .pipe { spans.append(MarkdownSpan(index, index + 1, .marker)) }
        } else if let item = ListItem(line[start..<end]) {
            spans.append(MarkdownSpan(start, start + item.markerLength, .listMarker))
            start += item.contentOffset
            if let isDone = item.isDone {
                let box = start - item.contentOffset + item.boxOffset!
                spans.append(MarkdownSpan(box, box + 3, .task(isDone: isDone)))
                if isDone, start < end { spans.append(MarkdownSpan(start, end, .doneText)) }
            }
        }
        inline(line, start, end, &spans)
        return spans
    }

    /// Three or more of the same `-`, `*` or `_` and nothing else.
    private static func isRule(_ line: ArraySlice<UInt16>) -> Bool {
        guard let first = line.first, first == .dash || first == .star || first == .underscore else { return false }
        let marks = line.filter { $0 != 0x20 && $0 != 0x09 }
        return marks.count >= 3 && marks.allSatisfy { $0 == first }
    }

    private static func inline(_ line: [UInt16], _ from: Int, _ end: Int, _ spans: inout [MarkdownSpan]) {
        var open: [(mark: UInt16, length: Int, at: Int)] = []
        var index = from
        // The address of a link isn't text, so it's skipped once the link's text has been read.
        var address: (start: Int, end: Int)?
        while index < end {
            if let skipped = address, index >= skipped.start {
                index = max(index, skipped.end)
                address = nil
                continue
            }
            let character = line[index]
            switch character {
            case .backslash:
                index += 2
                continue
            case .backtick:
                let length = run(line, index, end)
                if let close = closingCode(line, index + length, end, length) {
                    spans.append(MarkdownSpan(index, close + length, .code))
                    spans.append(MarkdownSpan(index, index + length, .marker))
                    spans.append(MarkdownSpan(close, close + length, .marker))
                    index = close + length
                } else {
                    index += length
                }
                continue
            case .star, .underscore, .tilde:
                let length = run(line, index, end)
                let before = index > from ? line[index - 1] : 0x20
                let after = index + length < end ? line[index + length] : 0x20
                var canOpen = !isSpace(after)
                var canClose = !isSpace(before)
                if character == .underscore {
                    // snake_case isn't emphasis.
                    canOpen = canOpen && !isWord(before)
                    canClose = canClose && !isWord(after)
                }
                if character == .tilde, length != 2 { canOpen = false; canClose = false }
                if canClose, let match = open.lastIndex(where: { $0.mark == character && $0.length == length }) {
                    let start = open[match].at
                    if character == .tilde {
                        spans.append(MarkdownSpan(start, index + length, .strikethrough))
                    } else {
                        if length != 1 { spans.append(MarkdownSpan(start, index + length, .strong)) }
                        if length != 2 { spans.append(MarkdownSpan(start, index + length, .emphasis)) }
                    }
                    spans.append(MarkdownSpan(start, start + length, .marker))
                    spans.append(MarkdownSpan(index, index + length, .marker))
                    open.removeSubrange(match...)
                } else if canOpen, length <= 3, open.count < 32 {
                    open.append((character, length, index))
                }
                index += length
                continue
            case .openBracket:
                if let link = link(line, index, end) {
                    spans.append(MarkdownSpan(index, link.end, .link))
                    spans.append(MarkdownSpan(index, index + 1, .marker))
                    spans.append(MarkdownSpan(link.textEnd, link.end, .marker))
                    address = (link.textEnd, link.end)
                }
            case 0x68 where index == from || !isWord(line[index - 1]):
                if let stop = webAddress(line, index, end) {
                    spans.append(MarkdownSpan(index, stop, .link))
                    index = stop
                    continue
                }
            default: break
            }
            index += 1
        }
    }

    private static func run(_ line: [UInt16], _ index: Int, _ end: Int) -> Int {
        var stop = index
        while stop < end, line[stop] == line[index] { stop += 1 }
        return stop - index
    }

    private static func closingCode(_ line: [UInt16], _ from: Int, _ end: Int, _ length: Int) -> Int? {
        var index = from
        while index < end {
            guard line[index] == .backtick else { index += 1; continue }
            let found = run(line, index, end)
            if found == length { return index }
            index += found
        }
        return nil
    }

    /// `[text](address)`. `textEnd` is the closing bracket.
    private static func link(_ line: [UInt16], _ from: Int, _ end: Int) -> (textEnd: Int, end: Int)? {
        var depth = 0
        // Links are short. The limit keeps a line full of brackets from taking forever.
        for index in from..<min(end, from + 500) {
            if line[index] == .openBracket { depth += 1 }
            if line[index] == .closeBracket { depth -= 1 }
            guard depth == 0 else { continue }
            guard index + 1 < end, line[index + 1] == .openParen,
                  let close = line[(index + 1)..<min(end, index + 2000)].firstIndex(of: .closeParen) else { return nil }
            return (index, close + 1)
        }
        return nil
    }

    private static func webAddress(_ line: [UInt16], _ from: Int, _ end: Int) -> Int? {
        let start = String(decoding: line[from..<min(end, from + 8)], as: UTF16.self)
        guard start.hasPrefix("https://") || start.hasPrefix("http://") else { return nil }
        var stop = from
        while stop < end, !isSpace(line[stop]), line[stop] != 0x3E, line[stop] != 0x22 { stop += 1 }
        // Punctuation after an address belongs to the sentence.
        while stop > from, [0x2E, 0x2C, 0x3B, 0x3A, 0x21, 0x3F, 0x29, 0x2A].contains(line[stop - 1]) { stop -= 1 }
        return stop
    }

    private static func isSpace(_ character: UInt16) -> Bool { character == 0x20 || character == 0x09 || character == 0xA0 }

    private static func isWord(_ character: UInt16) -> Bool {
        (0x30...0x39).contains(character) || (0x41...0x5A).contains(character) || (0x61...0x7A).contains(character)
            || character >= 0x80
    }
}

/// The start of a list line, after its indentation.
struct ListItem: Equatable {
    /// `-`, `*`, `+`, or the number before `.` or `)`.
    let number: Int?
    let markerLength: Int
    /// Where `[ ]` starts, for a task.
    let boxOffset: Int?
    let isDone: Bool?
    let contentOffset: Int

    init?(_ line: ArraySlice<UInt16>) {
        let characters = Array(line.prefix(64))
        guard let first = characters.first else { return nil }
        if first == .dash || first == .star || first == .plus {
            number = nil
            markerLength = 1
        } else {
            let digits = characters.prefix { (0x30...0x39).contains($0) }
            guard (1...9).contains(digits.count), characters.count > digits.count,
                  characters[digits.count] == 0x2E || characters[digits.count] == .closeParen else { return nil }
            number = Int(String(decoding: digits, as: UTF16.self))
            markerLength = digits.count + 1
        }
        let spaces = characters.dropFirst(markerLength).prefix { $0 == 0x20 || $0 == 0x09 }.count
        guard spaces > 0 else { return nil }
        let offset = markerLength + spaces
        let box = characters.dropFirst(offset).prefix(4)
        if box.count >= 3, box[offset] == .openBracket, box[offset + 2] == .closeBracket,
           box.count == 3 || box[offset + 3] == 0x20, [0x20, 0x78, 0x58].contains(box[offset + 1]) {
            boxOffset = offset
            isDone = box[offset + 1] != 0x20
            contentOffset = offset + box.count
        } else {
            boxOffset = nil
            isDone = nil
            contentOffset = offset
        }
    }
}

extension UInt16 {
    static let hash: UInt16 = 0x23, star: UInt16 = 0x2A, plus: UInt16 = 0x2B, dash: UInt16 = 0x2D
    static let quote: UInt16 = 0x3E, openParen: UInt16 = 0x28, closeParen: UInt16 = 0x29
    static let openBracket: UInt16 = 0x5B, backslash: UInt16 = 0x5C, closeBracket: UInt16 = 0x5D
    static let underscore: UInt16 = 0x5F, backtick: UInt16 = 0x60, pipe: UInt16 = 0x7C, tilde: UInt16 = 0x7E
}
