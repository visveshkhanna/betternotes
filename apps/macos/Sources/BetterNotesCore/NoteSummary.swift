import Foundation

/// Tells whether a file may have changed, without reading it.
public struct FileSignature: Equatable, Sendable {
    public let fileNumber: UInt64
    let size: Int64
    let modifiedSeconds: Int
    let modifiedNanoseconds: Int
    let changedSeconds: Int
    let changedNanoseconds: Int
}

extension FileSignature {
    init(_ info: stat) {
        self.init(
            fileNumber: info.st_ino, size: info.st_size,
            modifiedSeconds: info.st_mtimespec.tv_sec, modifiedNanoseconds: info.st_mtimespec.tv_nsec,
            changedSeconds: info.st_ctimespec.tv_sec, changedNanoseconds: info.st_ctimespec.tv_nsec)
    }
}

/// What the note list needs to know about a note.
///
/// A class, because lists of thousands are copied and compared often and most entries never change.
public final class NoteSummary: Equatable, Sendable {
    public let path: NotePath
    public let title: String
    public let preview: String
    public let tags: [String]
    public let status: NoteStatus
    public let pinned: Bool
    public let created: Date
    public let modified: Date
    public let tasksDone: Int
    public let tasksTotal: Int
    public let signature: FileSignature

    init(
        path: NotePath, title: String, preview: String, tags: [String], status: NoteStatus, pinned: Bool,
        created: Date, modified: Date, tasksDone: Int, tasksTotal: Int, signature: FileSignature
    ) {
        self.path = path
        self.title = title
        self.preview = preview
        self.tags = tags
        self.status = status
        self.pinned = pinned
        self.created = created
        self.modified = modified
        self.tasksDone = tasksDone
        self.tasksTotal = tasksTotal
        self.signature = signature
    }

    /// `text` is nil when the file can't be read as text. It is still listed, so it doesn't seem lost.
    convenience init(path: NotePath, text: String?, info: stat) {
        let document = NoteDocument(text: text ?? "")
        let digest = BodyDigest(document.body)
        self.init(
            path: path,
            title: document.header.title ?? path.stem,
            preview: text == nil ? "Can't be read as text" : digest.preview,
            tags: document.header.tags,
            status: document.header.status,
            pinned: document.header.pinned,
            created: document.header.created ?? Date(timeIntervalSince1970: Double(info.st_birthtimespec.tv_sec)),
            modified: Date(timeIntervalSince1970:
                Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1_000_000_000),
            tasksDone: digest.tasksDone,
            tasksTotal: digest.tasksTotal,
            signature: FileSignature(info))
    }

    public static func == (a: NoteSummary, b: NoteSummary) -> Bool {
        a === b || (a.path == b.path && a.signature == b.signature && a.title == b.title)
    }
}

/// The preview line and task counts, gathered in one pass over the body.
struct BodyDigest: Equatable {
    private(set) var preview = ""
    private(set) var tasksDone = 0
    private(set) var tasksTotal = 0

    init(_ body: String) {
        var fence: (marker: UInt8, length: Int)?
        for line in body.utf8.split(separator: UInt8(ascii: "\n")) {
            let content = line.drop { $0 == 0x20 || $0 == 0x09 }
            guard let first = content.first else { continue }

            if first == UInt8(ascii: "`") || first == UInt8(ascii: "~") {
                let length = content.prefix { $0 == first }.count
                if let open = fence {
                    if first == open.marker, length >= open.length { fence = nil }
                    continue
                } else if length >= 3 {
                    fence = (first, length)
                    continue
                }
            }
            if fence == nil, let done = Self.task(content) {
                tasksTotal += 1
                if done { tasksDone += 1 }
            }
            if preview.utf8.count < 160 { appendToPreview(content) }
        }
    }

    /// Whether the task is done, or nil if the line isn't a task.
    private static func task(_ line: Substring.UTF8View) -> Bool? {
        var rest = line
        let first = rest.first!
        if first == UInt8(ascii: "-") || first == UInt8(ascii: "*") || first == UInt8(ascii: "+") {
            rest = rest.dropFirst()
        } else {
            let digits = rest.prefix { (0x30...0x39).contains($0) }.count
            guard (1...9).contains(digits) else { return nil }
            rest = rest.dropFirst(digits)
            guard rest.first == UInt8(ascii: ".") || rest.first == UInt8(ascii: ")") else { return nil }
            rest = rest.dropFirst()
        }
        guard rest.first == 0x20 else { return nil }
        let box = Array(rest.drop { $0 == 0x20 }.prefix(4))
        guard box.count >= 3, box[0] == UInt8(ascii: "["), box[2] == UInt8(ascii: "]"),
              box.count == 3 || box[3] == 0x20 || box[3] == 0x0D else { return nil }
        switch box[1] {
        case 0x20: return false
        case UInt8(ascii: "x"), UInt8(ascii: "X"): return true
        default: return nil
        }
    }

    private mutating func appendToPreview(_ line: Substring.UTF8View) {
        var text = String(Substring(line.prefix(400)))
            .trimmingCharacters(in: CharacterSet(charactersIn: "#>*_`~-+ \t\r"))
        if ["[ ] ", "[x] ", "[X] "].contains(text.prefix(4)) { text.removeFirst(4) }
        guard !text.isEmpty else { return }
        preview += (preview.isEmpty ? "" : " ") + text.prefix(200)
    }
}
