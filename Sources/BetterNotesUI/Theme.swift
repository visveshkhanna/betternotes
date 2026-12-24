import AppKit
import BetterNotesCore
import Synchronization

enum Theme {
    static let page = color(light: 0xFCFBF7, dark: 0x1D1C1A)
    static let ink = color(light: 0x26241F, dark: 0xE4E1D9)
    static let bannerFill = color(light: 0xFBEBC8, dark: 0x453716)
    static let pin = color(light: 0xB4541E, dark: 0xE58B52)

    nonisolated(unsafe) static let titleFont: NSFont = {
        let base = NSFont.systemFont(ofSize: 28, weight: .semibold)
        return base.fontDescriptor.withDesign(.serif).flatMap { NSFont(descriptor: $0, size: 28) } ?? base
    }()

    static let faint = color(light: 0xA9A498, dark: 0x6F6B62)
    static let link = color(light: 0x1F6F8B, dark: 0x7CC0D6)
    static let codeFill = color(light: 0xF2EFE6, dark: 0x282622)
    static let selection = color(light: 0xEBE5D6, dark: 0x35322C)
    static let rule = color(light: 0xDAD5C8, dark: 0x45423B)
    static let code = color(light: 0x8A3B12, dark: 0xE3A27C)

    static let lineHeight: CGFloat = 1.25

    // MARK: Text size

    static let standardTextSize = 15
    static let textSizes = 11...26
    private static let size = Atomic<Int>(standardTextSize)

    /// Atomic, because the preview is rendered on another thread.
    static var textSize: Int {
        get { size.load(ordering: .relaxed) }
        set { size.store(min(max(newValue, textSizes.lowerBound), textSizes.upperBound), ordering: .relaxed) }
    }

    static var bodySize: CGFloat { CGFloat(textSize) }

    /// A size designed for 15-point text, scaled to the current text size.
    static func scaled(_ size: CGFloat) -> CGFloat { (size * bodySize / CGFloat(standardTextSize)).rounded() }

    static var bodyAttributes: [NSAttributedString.Key: Any] {
        [.font: Fonts.font(size: bodySize, traits: []), .foregroundColor: ink, .paragraphStyle: bodyParagraph]
    }

    /// Never changed after it's made, so any thread can read it.
    nonisolated(unsafe) private static let bodyParagraph: NSParagraphStyle = {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineHeightMultiple = lineHeight
        return paragraph.copy() as! NSParagraphStyle
    }()

    /// The widest a line of text gets. Longer lines are hard to read.
    static let textWidth: CGFloat = 720
    static let sideMargin: CGFloat = 40

    private static func color(light: Int, dark: Int) -> NSColor {
        func rgb(_ value: Int) -> NSColor {
            NSColor(srgbRed: CGFloat(value >> 16 & 0xFF) / 255, green: CGFloat(value >> 8 & 0xFF) / 255,
                    blue: CGFloat(value & 0xFF) / 255, alpha: 1)
        }
        let (light, dark) = (rgb(light), rgb(dark))
        return NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light }
    }
}

extension NoteStatus {
    var label: String {
        switch self {
        case .none: "No Status"
        case .active: "Active"
        case .onHold: "On Hold"
        case .completed: "Completed"
        case .dropped: "Dropped"
        }
    }

    /// Each status has its own shape as well as colour.
    var image: NSImage? {
        let (symbol, color): (String, NSColor) = switch self {
        case .none: ("circle.dashed", .tertiaryLabelColor)
        case .active: ("circle.lefthalf.filled", .systemBlue)
        case .onHold: ("pause.circle.fill", .systemOrange)
        case .completed: ("checkmark.circle.fill", .systemGreen)
        case .dropped: ("xmark.circle.fill", .systemGray)
        }
        return NSImage(systemSymbolName: symbol, accessibilityDescription: label)?
            .withSymbolConfiguration(.init(hierarchicalColor: color))
    }
}

/// Shown where there is nothing to list or edit.
final class EmptyLabel: NSTextField {
    convenience init(_ text: String = "") {
        self.init(wrappingLabelWithString: text)
        alignment = .center
        textColor = .secondaryLabelColor
        isSelectable = false
    }

    func center(in view: NSView) {
        translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(self)
        NSLayoutConstraint.activate([
            centerXAnchor.constraint(equalTo: view.centerXAnchor),
            centerYAnchor.constraint(equalTo: view.centerYAnchor),
            widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -40),
        ])
    }
}
