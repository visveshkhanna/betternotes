import BetterNotesCore

/// The notes that were opened, for Back and Forward and for the top of Quick Open.
struct NoteHistory {
    private static let limit = 100

    private var trail: [NotePath] = []
    private var position = -1
    /// Every note opened, the latest first.
    private(set) var recent: [NotePath] = []

    var current: NotePath? { trail.indices.contains(position) ? trail[position] : nil }

    mutating func visit(_ path: NotePath) {
        recent.removeAll { $0 == path }
        recent.insert(path, at: 0)
        if recent.count > Self.limit { recent.removeLast() }
        guard path != current else { return }
        // Opening a note after going back starts a new trail from there, as in a browser.
        trail.removeSubrange((position + 1)...)
        trail.append(path)
        if trail.count > Self.limit { trail.removeFirst() }
        position = trail.count - 1
    }

    /// The nearest earlier (-1) or later (1) note that still exists.
    func next(_ step: Int, where exists: (NotePath) -> Bool) -> NotePath? { index(step, where: exists).map { trail[$0] } }

    mutating func move(_ step: Int, where exists: (NotePath) -> Bool) {
        if let index = index(step, where: exists) { position = index }
    }

    private func index(_ step: Int, where exists: (NotePath) -> Bool) -> Int? {
        var index = position + step
        while trail.indices.contains(index) {
            if trail[index] != current, exists(trail[index]) { return index }
            index += step
        }
        return nil
    }

    /// Follows notes that got a new path.
    mutating func update(_ newPath: (NotePath) -> NotePath) {
        trail = trail.map(newPath)
        recent = recent.map(newPath)
    }
}
