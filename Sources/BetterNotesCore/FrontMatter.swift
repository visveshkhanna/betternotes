import Foundation

public enum NoteStatus: String, CaseIterable, Sendable {
    case none, active, onHold, completed, dropped
}

/// A note's text, split into the header the app manages and the body the user edits.
/// `header.text + body` is always the exact file contents.
public struct NoteDocument: Equatable, Sendable {
    public var header: FrontMatter
    public var body: String

    public init(text: String) {
        (header, body) = FrontMatter.split(text)
    }

    public init(header: FrontMatter = FrontMatter(), body: String) {
        self.header = header
        self.body = body
    }

    public var text: String { header.text + body }
}

/// The YAML block at the top of a note.
///
/// This reads only the few YAML forms the app needs. Each field keeps its original
/// lines, so fields the app doesn't know, or can't read, are written back unchanged.
public struct FrontMatter: Equatable, Sendable {
    private struct Entry: Equatable, Sendable {
        var key: String?
        var lines: [String]
    }

    private var opening = ""
    private var entries: [Entry] = []
    private var closing = ""

    public init() {}

    public var text: String {
        opening + entries.flatMap(\.lines).joined() + closing
    }

    // MARK: Fields

    public var title: String? {
        get { scalar("title").flatMap { $0.isEmpty ? nil : $0 } }
        set { set("title", newValue.map(Self.quoteIfNeeded)) }
    }

    public var tags: [String] {
        get { list("tags") }
        set { set("tags", newValue.isEmpty ? nil : "[" + newValue.map(Self.quoteIfNeeded).joined(separator: ", ") + "]") }
    }

    public var status: NoteStatus {
        get {
            let value = scalar("status")?.lowercased().filter(\.isLetter)
            return NoteStatus.allCases.first { $0.rawValue.lowercased() == value } ?? .none
        }
        set { set("status", newValue == .none ? nil : newValue.rawValue) }
    }

    public var pinned: Bool {
        get { ["true", "yes"].contains(scalar("pinned")?.lowercased()) }
        set { set("pinned", newValue ? "true" : nil) }
    }

    public var created: Date? {
        get {
            guard let value = scalar("created") else { return nil }
            return (try? Date(value, strategy: .iso8601))
                ?? (try? Date(value, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
                ?? (try? Date(value, strategy: Date.ISO8601FormatStyle().year().month().day()))
        }
        set { set("created", newValue?.formatted(.iso8601)) }
    }

    // MARK: Parsing

    static func split(_ text: String) -> (FrontMatter, body: String) {
        var reader = LineReader(text)
        guard let first = reader.next(), trimmed(first) == "---", first.last?.isNewline == true else {
            return (FrontMatter(), text)
        }
        var result = FrontMatter()
        result.opening = String(first)
        // Blank lines and comments belong to the field before them only if more of it follows.
        var loose: [String] = []
        func flushLoose() {
            result.entries += loose.map { Entry(key: nil, lines: [$0]) }
            loose = []
        }
        while let line = reader.next() {
            let content = trimmed(line)
            if content == "---" || content == "..." {
                flushLoose()
                result.closing = String(line)
                if line.last?.isNewline == true, let blank = reader.peek(), trimmed(blank).isEmpty {
                    result.closing += reader.next()!
                }
                return (result, String(reader.rest))
            }
            if content.isEmpty || content.hasPrefix("#") {
                loose.append(String(line))
            } else if line.first == " " || line.first == "\t" || line.first == "-" {
                guard !result.entries.isEmpty else { break }
                result.entries[result.entries.count - 1].lines += loose + [String(line)]
                loose = []
            } else if let key = key(of: line) {
                flushLoose()
                result.entries.append(Entry(key: key, lines: [String(line)]))
            } else {
                break
            }
        }
        // No closing line, or something that isn't YAML: the dashes are part of the note.
        return (FrontMatter(), text)
    }

    private static func key(of line: Substring) -> String? {
        guard let colon = line.firstIndex(of: ":") else { return nil }
        let name = line[..<colon]
        guard !name.isEmpty, name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" || $0 == " " })
        else { return nil }
        let after = line.index(after: colon)
        guard after == line.endIndex || line[after].isWhitespace else { return nil }
        return trimmed(name)
    }

    private func entry(_ key: String) -> Entry? {
        entries.first { $0.key == key }
    }

    /// The text after `key:` on its first line.
    private func inlineValue(_ entry: Entry) -> String {
        let line = entry.lines[0]
        return Self.trimmed(line[line.index(after: line.firstIndex(of: ":")!)...])
    }

    private func scalar(_ key: String) -> String? {
        guard let entry = entry(key), entry.lines.count == 1 else { return nil }
        let value = inlineValue(entry)
        guard !value.isEmpty, !"[{|>&*!".contains(value.first!) else { return nil }
        return Self.items(in: value, separatedByCommas: false).first
    }

    private func list(_ key: String) -> [String] {
        guard let entry = entry(key) else { return [] }
        let value = inlineValue(entry)
        let raw: [String]
        if value.isEmpty || value.hasPrefix("#") {
            raw = entry.lines.dropFirst().compactMap { line in
                let content = Self.trimmed(line)
                guard content.hasPrefix("- ") else { return nil }
                return Self.items(in: Self.trimmed(content.dropFirst(2)), separatedByCommas: false).first
            }
        } else if value.hasPrefix("[") {
            let joined = ([value] + entry.lines.dropFirst().map { Self.trimmed($0) }).joined(separator: " ")
            guard let end = joined.lastIndex(of: "]") else { return [] }
            raw = Self.items(in: String(joined[joined.index(after: joined.startIndex)..<end]), separatedByCommas: true)
        } else {
            raw = Self.items(in: value, separatedByCommas: true)
        }
        var seen = Set<String>()
        return raw.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// Reads plain, 'single' and "double" quoted values, and stops at a ` #` comment.
    private static func items(in text: String, separatedByCommas: Bool) -> [String] {
        var items: [String] = []
        var current = ""
        var quote: Character?
        var wasQuoted = false
        var escaped = false
        var previous: Character = " "
        func finish() {
            items.append(wasQuoted ? current : trimmed(current))
            current = ""
            wasQuoted = false
        }
        for character in text {
            defer { previous = character }
            if let open = quote {
                if escaped {
                    current.append(character == "n" ? "\n" : character == "t" ? "\t" : character)
                    escaped = false
                } else if open == "\"", character == "\\" {
                    escaped = true
                } else if character == open {
                    quote = nil
                } else {
                    current.append(character)
                }
            } else if open(character, current: current, wasQuoted: wasQuoted) {
                quote = character
                current = ""
                wasQuoted = true
            } else if wasQuoted, character == "'", previous == "'" {
                current.append("'")
                quote = "'"
            } else if separatedByCommas, character == "," {
                finish()
            } else if character == "#", previous.isWhitespace {
                break
            } else if !wasQuoted {
                current.append(character)
            }
        }
        finish()
        return items

        func open(_ character: Character, current: String, wasQuoted: Bool) -> Bool {
            (character == "\"" || character == "'") && !wasQuoted && trimmed(current).isEmpty
        }
    }

    // MARK: Writing

    private mutating func set(_ key: String, _ value: String?) {
        let index = entries.firstIndex { $0.key == key }
        guard let value else {
            guard let index else { return }
            entries.remove(at: index)
            if entries.isEmpty { self = FrontMatter() }
            return
        }
        if opening.isEmpty {
            opening = "---\n"
            closing = "---\n\n"
        }
        let newline = opening.hasSuffix("\r\n") ? "\r\n" : "\n"
        let entry = Entry(key: key, lines: ["\(key): \(value)\(newline)"])
        if let index { entries[index] = entry } else { entries.append(entry) }
    }

    private static func quoteIfNeeded(_ value: String) -> String {
        let reserved: Set<String> = ["", "true", "false", "yes", "no", "on", "off", "null", "~"]
        let plain = value.allSatisfy { $0.isLetter || $0.isNumber || " -_./".contains($0) }
            && !reserved.contains(value.lowercased())
            && value.first!.isLetter
            && value == trimmed(value)
        if plain { return value }
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\t", with: "\\t")
        return "\"\(escaped)\""
    }

    private static func trimmed(_ text: some StringProtocol) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Reads lines with their endings, so nothing is lost when they are joined again.
struct LineReader {
    private(set) var rest: Substring

    init(_ text: some StringProtocol) {
        rest = Substring(text)
    }

    func peek() -> Substring? {
        guard !rest.isEmpty else { return nil }
        guard let newline = rest.utf8.firstIndex(of: UInt8(ascii: "\n")) else { return rest }
        return rest[..<rest.utf8.index(after: newline)]
    }

    mutating func next() -> Substring? {
        guard let line = peek() else { return nil }
        rest = rest[line.endIndex...]
        return line
    }
}
