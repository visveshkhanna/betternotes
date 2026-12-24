import Foundation

/// Text prepared for matching against a few typed letters. Preparing is the slow part, so keep these while typing.
public struct FuzzyText: Sendable {
    public let text: String
    /// One per character, without case or accents.
    private let keys: [UInt32]

    public init(_ text: String) {
        self.text = text
        keys = Self.keys(text)
    }

    private static func keys(_ text: String) -> [UInt32] {
        if text.utf8.allSatisfy({ $0 < 0x80 && $0 != 0x0D }) {
            return text.utf8.map { UInt32((0x41...0x5A).contains($0) ? $0 + 0x20 : $0) }
        }
        return text.map {
            String($0).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).unicodeScalars.first?.value ?? 0
        }
    }

    /// What was typed. Every word has to match, in any order.
    public struct Query: Sendable {
        fileprivate let words: [[UInt32]]
        public init(_ text: String) { words = text.split(whereSeparator: \.isWhitespace).map { FuzzyText.keys(String($0)) } }
        public var isEmpty: Bool { words.isEmpty }
    }

    /// Higher is better: the start of the text, then the start of a word, then anywhere, then scattered letters.
    public func score(_ query: Query) -> Int? {
        var total = 0
        for word in query.words {
            if let start = position(of: word) {
                total += start == 0 ? 100 : isWordStart(start) ? 80 : 60
            } else if let places = scattered(word) {
                let gaps = places.last! - places[0] + 1 - places.count
                total += max(5, 40 - gaps)
            } else {
                return nil
            }
        }
        // Between equal matches, the shorter text is more likely to be the one meant.
        return total * 10 - min(keys.count, 90) / 10
    }

    /// The characters that matched, for highlighting.
    public func matches(_ query: Query) -> IndexSet {
        var found = IndexSet()
        for word in query.words {
            if let start = position(of: word) {
                found.insert(integersIn: start..<start + word.count)
            } else {
                scattered(word)?.forEach { found.insert($0) }
            }
        }
        return found
    }

    private func isWordStart(_ index: Int) -> Bool {
        index == 0 || !Self.isWord(keys[index - 1])
    }

    private static func isWord(_ key: UInt32) -> Bool {
        (0x30...0x39).contains(key) || (0x61...0x7A).contains(key) || key >= 0x80
    }

    /// Where the word appears whole, preferring the start of a word.
    private func position(of word: [UInt32]) -> Int? {
        guard !word.isEmpty, word.count <= keys.count else { return nil }
        return keys.withUnsafeBufferPointer { keys in
            var inside: Int?
            for start in 0...(keys.count - word.count) where keys[start] == word[0] {
                var length = 1
                while length < word.count, keys[start + length] == word[length] { length += 1 }
                guard length == word.count else { continue }
                if start == 0 || !Self.isWord(keys[start - 1]) { return start }
                if inside == nil { inside = start }
            }
            return inside
        }
    }

    /// The word's letters in order with others between them, as in "mlst" for "Milestones".
    /// Has to begin where a word does, and needs three letters, or nearly everything would match.
    private func scattered(_ word: [UInt32]) -> [Int]? {
        guard word.count > 2, word.count <= keys.count else { return nil }
        var next = 0
        for key in keys where next < word.count && key == word[next] { next += 1 }
        guard next == word.count else { return nil }
        // Going back from the end of the first match finds the tightest one that ends there.
        var places: [Int] = []
        var index = 0
        next = 0
        while next < word.count {
            if keys[index] == word[next] { next += 1 }
            index += 1
        }
        while next > 0 {
            index -= 1
            if keys[index] == word[next - 1] {
                places.append(index)
                next -= 1
            }
        }
        return isWordStart(places.last!) ? places.reversed() : nil
    }
}
