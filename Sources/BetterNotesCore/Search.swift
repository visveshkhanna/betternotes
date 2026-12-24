import Foundation

/// What was typed in the search field, for example `kyoto tag:travel -status:dropped "exact words"`.
public struct SearchQuery: Equatable, Sendable {
    public enum Field: String, CaseIterable, Sendable {
        case any, book, tag, status, title, body
    }

    public struct Term: Equatable, Sendable {
        public var field: Field
        public var text: String
        public var isExcluded = false
        public var isQuoted = false
    }

    public let terms: [Term]

    public init(_ input: String) {
        var terms: [Term] = []
        var rest = Substring(input)
        while true {
            rest = rest.drop(while: \.isWhitespace)
            guard !rest.isEmpty else { break }
            var term = Term(field: .any, text: "")
            if rest.first == "-", let next = rest.dropFirst().first, !next.isWhitespace {
                term.isExcluded = true
                rest = rest.dropFirst()
            }
            for field in Field.allCases where field != .any {
                let prefix = field.rawValue + ":"
                if rest.lowercased().hasPrefix(prefix) {
                    term.field = field
                    rest = rest.dropFirst(prefix.count)
                    break
                }
            }
            if rest.first == "\"" {
                rest = rest.dropFirst()
                term.text = String(rest.prefix { $0 != "\"" })
                // Until the closing quote is typed, treat the phrase as unfinished.
                term.isQuoted = rest.count > term.text.count
                rest = rest.dropFirst(term.text.count + 1)
            } else {
                term.text = String(rest.prefix { !$0.isWhitespace })
                rest = rest.dropFirst(term.text.count)
            }
            // `tag:` with nothing after it is still being typed.
            if !term.text.isEmpty { terms.append(term) }
        }
        self.terms = terms
    }

    public var isEmpty: Bool { terms.isEmpty }

    /// The words to look for inside a note, for showing where it matched.
    public var bodyText: [String] {
        terms.filter { !$0.isExcluded && ($0.field == .any || $0.field == .body) }.map(\.text)
    }
}

/// Finds where a note matched.
public enum SearchMatch {
    public static let comparison: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]

    public static func first(of words: [String], in text: String) -> Range<String.Index>? {
        words.compactMap { text.range(of: $0, options: comparison) }.min { $0.lowerBound < $1.lowerBound }
    }

    /// A line or two of text around the first match, or nil if only the title or tags matched.
    public static func excerpt(of text: String, around words: [String]) -> String? {
        guard let match = first(of: words, in: text) else { return nil }
        let start = text.index(match.lowerBound, offsetBy: -30, limitedBy: text.startIndex) ?? text.startIndex
        let end = text.index(match.upperBound, offsetBy: 160, limitedBy: text.endIndex) ?? text.endIndex
        let line = text[start..<end].split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return (start == text.startIndex ? "" : "…") + line
    }
}

/// Runs searches on its own connection, so they never wait for indexing.
public actor NoteSearcher {
    private let file: URL
    private var index: NoteIndex?
    private var openedFile: UInt64?

    public init(store: NoteStore, indexFile: URL? = nil) {
        file = indexFile ?? NoteIndex.location(for: store.root)
    }

    /// Notes whose title matches come first. Otherwise the order of the list is kept.
    public func search(_ query: SearchQuery, in snapshot: LibrarySnapshot, area: NotePath.Area) -> [NoteSummary] {
        var found = area == .library ? snapshot.library : snapshot.trash
        var titleMatches = Set<NotePath>()
        for term in query.terms {
            if Task.isCancelled { return [] }
            let matches = matcher(for: term, among: found, area: area)
            found = found.filter { matches($0) != term.isExcluded }
            if term.field == .any, !term.isExcluded {
                titleMatches.formUnion(found.lazy.filter { Self.contains($0.title, term.text) }.map(\.path))
            }
        }
        guard !titleMatches.isEmpty else { return found }
        return found.filter { titleMatches.contains($0.path) } + found.filter { !titleMatches.contains($0.path) }
    }

    private func matcher(
        for term: SearchQuery.Term, among notes: [NoteSummary], area: NotePath.Area
    ) -> (NoteSummary) -> Bool {
        let text = term.text
        switch term.field {
        case .any:
            let bodies = bodyMatches(term, area: area)
            return { note in
                bodies.contains(note.path.relativePath) || Self.contains(note.title, text)
                    || note.tags.contains { Self.contains($0, text) }
            }
        case .body:
            let bodies = bodyMatches(term, area: area)
            return { bodies.contains($0.path.relativePath) }
        case .title:
            return { Self.contains($0.title, text) }
        case .tag:
            // Once a whole tag is typed, `tag:app` shouldn't also find "apple".
            let isWhole = notes.contains { $0.tags.contains { Self.isSame($0, text) } }
            return { $0.tags.contains { isWhole ? Self.isSame($0, text) : Self.startsWith($0, text) } }
        case .book:
            func isWhole(_ notebook: NotebookPath) -> Bool {
                Self.isSame(notebook.relativePath, text) || notebook.components.contains { Self.isSame($0, text) }
            }
            let hasWhole = notes.contains { isWhole($0.path.notebook) }
            return { hasWhole ? isWhole($0.path.notebook) : Self.contains($0.path.notebook.relativePath, text) }
        case .status:
            let wanted = text.lowercased().filter(\.isLetter)
            return { $0.status.rawValue.lowercased().hasPrefix(wanted) }
        }
    }

    private func bodyMatches(_ term: SearchQuery.Term, area: NotePath.Area) -> Set<String> {
        guard term.text.contains(where: { $0.isLetter || $0.isNumber }) else { return [] }
        do {
            // A rebuilt index is a new file, and the old one would keep giving old answers.
            let current = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.systemFileNumber] as? UInt64
            if index == nil || current != openedFile {
                index = try NoteIndex(readingFrom: file)
                openedFile = current
            }
            return try index!.paths(withBody: term.text, allowsUnfinishedWord: !term.isQuoted, area: area)
        } catch {
            // Titles and tags still match. The connection is reopened for the next search.
            index = nil
            return []
        }
    }

    private static func contains(_ text: String, _ part: String) -> Bool {
        text.range(of: part, options: SearchMatch.comparison) != nil
    }

    private static func startsWith(_ text: String, _ part: String) -> Bool {
        text.range(of: part, options: SearchMatch.comparison.union(.anchored)) != nil
    }

    private static func isSame(_ a: String, _ b: String) -> Bool {
        a.compare(b, options: SearchMatch.comparison) == .orderedSame
    }
}
