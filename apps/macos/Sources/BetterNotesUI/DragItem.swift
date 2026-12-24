import AppKit
import BetterNotesCore

/// What can be dragged onto the sidebar.
enum DragItem: Equatable {
    case note(NotePath)
    case notebook(NotebookPath)

    static let noteType = NSPasteboard.PasteboardType("dev.visvesh.betternotes.note")
    static let notebookType = NSPasteboard.PasteboardType("dev.visvesh.betternotes.notebook")

    /// With a file, the note can also be dropped into Finder or another app.
    func pasteboardItem(file: URL? = nil) -> NSPasteboardItem {
        let item = NSPasteboardItem()
        switch self {
        case .note(let path):
            // Only notes in the library can be moved between notebooks.
            if path.area == .library { item.setString(path.relativePath, forType: Self.noteType) }
        case .notebook(let path):
            item.setString(path.relativePath, forType: Self.notebookType)
        }
        if let file { item.setString(file.absoluteString, forType: .fileURL) }
        return item
    }

    /// Everything being dragged. Only notes can be dragged several at a time.
    static func all(on pasteboard: NSPasteboard) -> [DragItem] {
        (pasteboard.pasteboardItems ?? []).compactMap(DragItem.init)
    }

    private init?(_ pasteboard: NSPasteboardItem) {
        if let text = pasteboard.string(forType: Self.noteType), let path = NotePath(text) {
            self = .note(path)
        } else if let text = pasteboard.string(forType: Self.notebookType),
                  let path = NotebookPath(components: text.split(separator: "/").map(String.init)) {
            self = .notebook(path)
        } else {
            return nil
        }
    }
}
