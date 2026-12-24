import BetterNotesCore
import Foundation

enum ListOrder: Int, CaseIterable {
    case edited, created, title

    var label: String {
        switch self {
        case .edited: "Last Edited"
        case .created: "Date Created"
        case .title: "Title"
        }
    }

    /// Pinned notes always come first.
    fileprivate func isBefore(_ a: NoteSummary, _ b: NoteSummary) -> Bool {
        if a.pinned != b.pinned { return a.pinned }
        switch self {
        case .edited: if a.modified != b.modified { return a.modified > b.modified }
        case .created: if a.created != b.created { return a.created > b.created }
        case .title:
            let order = a.title.localizedStandardCompare(b.title)
            if order != .orderedSame { return order == .orderedAscending }
        }
        return a.path.relativePath < b.path.relativePath
    }
}

/// Keeps notes in the chosen order. After a save only the changed notes are placed again.
struct SortedNotes {
    private var notes: [NoteSummary] = []
    private var order = ListOrder.edited
    private var revision = -1

    /// `source` is already ordered by when notes were edited.
    mutating func sorted(_ source: [NoteSummary], revision: Int, by order: ListOrder) -> [NoteSummary] {
        guard order != .edited else {
            notes = []
            self.revision = -1
            return source
        }
        if revision == self.revision, order == self.order { return notes }
        var new = Set(source.map(ObjectIdentifier.init))
        var kept = order == self.order ? notes.filter { new.remove(ObjectIdentifier($0)) != nil } : []
        let added = kept.isEmpty ? source : source.filter { new.contains(ObjectIdentifier($0)) }
        if added.count > 20 {
            kept = (kept + added).sorted(by: order.isBefore)
        } else {
            for note in added {
                var low = 0, high = kept.count
                while low < high {
                    let middle = (low + high) / 2
                    if order.isBefore(kept[middle], note) { low = middle + 1 } else { high = middle }
                }
                kept.insert(note, at: low)
            }
        }
        (notes, self.order, self.revision) = (kept, order, revision)
        return kept
    }
}
