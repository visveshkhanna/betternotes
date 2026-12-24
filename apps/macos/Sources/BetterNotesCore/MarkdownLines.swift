import Foundation

/// Whether a line starts inside a fenced code block, and which fence opened it.
public struct FenceState: Equatable, Sendable {
    public static let none = FenceState(marker: 0, length: 0)
    let marker: UInt16
    let length: Int
    public var isCode: Bool { marker != 0 }

    /// The state after a line, and whether the line itself is a fence.
    func after(_ line: some Collection<UInt16>) -> (state: FenceState, isFence: Bool) {
        let content = line.drop { $0 == 0x20 || $0 == 0x09 }
        guard let first = content.first, first == 0x60 || first == 0x7E else { return (self, false) }
        let length = content.prefix { $0 == first }.count
        let rest = content.dropFirst(length)
        if isCode {
            let closes = first == marker && length >= self.length
                && rest.allSatisfy { $0 == 0x20 || $0 == 0x09 || $0 == 0x0A || $0 == 0x0D }
            return closes ? (.none, true) : (self, false)
        }
        // "```code```" on one line is inline code.
        guard length >= 3, first == 0x7E || !rest.contains(0x60) else { return (self, false) }
        return (FenceState(marker: first, length: length), true)
    }
}

/// Where each line starts and whether it's inside a code block, kept up to date edit by edit.
/// Positions are UTF-16 offsets, as in `NSString`.
public struct MarkdownLines: Equatable, Sendable {
    private var starts = [0]
    private var states = [FenceState.none]

    public init() {}

    public init(_ text: NSString) {
        _ = edited(text, range: NSRange(location: 0, length: text.length), change: text.length)
    }

    /// The state at the start of the line containing `location`.
    public func state(at location: Int) -> FenceState { states[line(at: location)] }

    /// Updates after an edit. `range` is the new text's range and `change` is how much longer the text became.
    /// Returns the lines after the edit that moved into or out of a code block, if any.
    public mutating func edited(_ text: NSString, range: NSRange, change: Int) -> NSRange? {
        let first = line(at: range.location)
        let last = line(at: NSMaxRange(range) - change)
        let regionStart = starts[first]
        let regionEnd = last + 1 < starts.count ? starts[last + 1] + change : text.length

        var characters = [UInt16](repeating: 0, count: regionEnd - regionStart)
        text.getCharacters(&characters, range: NSRange(location: regionStart, length: characters.count))
        var newStarts = [regionStart]
        var newStates = [states[first]]
        var lineStart = 0
        while let newline = characters[lineStart...].firstIndex(of: 0x0A) {
            let next = newline + 1
            // The start of the line after the region is already in the list.
            if regionStart + next == regionEnd, last + 1 < starts.count { break }
            newStates.append(newStates.last!.after(characters[lineStart..<next]).state)
            newStarts.append(regionStart + next)
            lineStart = next
        }
        var state = newStates.last!.after(characters[lineStart...]).state

        if change != 0 {
            for index in (last + 1)..<max(starts.count, last + 1) { starts[index] += change }
        }
        starts.replaceSubrange(first...last, with: newStarts)
        states.replaceSubrange(first...last, with: newStates)

        // Carry a changed state forward until it meets one that was already right.
        let firstAfter = first + newStarts.count
        var index = firstAfter
        while index < starts.count, states[index] != state {
            states[index] = state
            let end = index + 1 < starts.count ? starts[index + 1] : text.length
            // Long lines can't be fences, so a short look is enough.
            var line = [UInt16](repeating: 0, count: min(end - starts[index], 1000))
            text.getCharacters(&line, range: NSRange(location: starts[index], length: line.count))
            state = state.after(line).state
            index += 1
        }
        guard index > firstAfter else { return nil }
        let end = index < starts.count ? starts[index] : text.length
        return NSRange(location: starts[firstAfter], length: end - starts[firstAfter])
    }

    private func line(at location: Int) -> Int {
        var low = 0, high = starts.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if starts[middle] <= location { low = middle } else { high = middle - 1 }
        }
        return low
    }
}
