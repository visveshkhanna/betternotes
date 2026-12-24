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

    /// Smaller and quieter text. Readable on every background here, including a focused selection (WCAG AA).
    static let support = color(light: 0x655E52, dark: 0xBDB7AA)
    /// Markdown's own characters and link addresses. Quiet, but part of the text, so just as readable on the page.
    static let marker = color(light: 0x70695E, dark: 0x99948A)
    /// Only for decoration, never for text.
    static let faint = color(light: 0xA9A498, dark: 0x6F6B62)
    static let link = color(light: 0x1F6F8B, dark: 0x7CC0D6)
    static let codeFill = color(light: 0xF2EFE6, dark: 0x282622)
    static let selection = color(light: 0xEBE5D6, dark: 0x3B372F)
    static let focusedSelection = color(light: 0xE3D8C0, dark: 0x504736)
    /// Behind the note list: a shade away from the page.
    static let list = color(light: 0xF6F3EB, dark: 0x232220)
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
        let (symbol, colors): (String, [NSColor]) = switch self {
        case .none: ("circle.dashed", [Theme.support])
        case .active: ("circle.lefthalf.filled", [.systemBlue])
        case .onHold: ("pause.circle.fill", [.white, .systemOrange])
        case .completed: ("checkmark.circle.fill", [.white, .systemGreen])
        case .dropped: ("xmark.circle.fill", [.white, .systemGray])
        }
        return NSImage(systemSymbolName: symbol, accessibilityDescription: label)?
            .withSymbolConfiguration(.init(paletteColors: colors))
    }
}

/// Shown where there is nothing to list or edit: what's missing, and what to do about it.
final class EmptyView: NSStackView {
    private let icon = NSImageView()
    private let title = NSTextField(wrappingLabelWithString: "")
    private let hint = NSTextField(wrappingLabelWithString: "")
    let button = NSButton(title: "", target: nil, action: #selector(MainWindowController.newNote(_:)))

    var text: String { title.stringValue }

    init() {
        super.init(frame: .zero)
        orientation = .vertical
        spacing = 6
        icon.symbolConfiguration = .init(pointSize: 26, weight: .light)
        icon.contentTintColor = Theme.faint
        title.font = .systemFont(ofSize: 13, weight: .medium)
        title.textColor = Theme.support
        hint.font = .systemFont(ofSize: 12)
        hint.textColor = Theme.support
        for label in [title, hint] {
            label.alignment = .center
            label.isSelectable = false
        }
        setViews([icon, title, hint, button], in: .center)
        setCustomSpacing(14, after: hint)
        setCustomSpacing(10, after: icon)
    }

    required init?(coder: NSCoder) { fatalError("Built in code") }

    func show(_ title: String, hint: String = "", symbol: String? = nil, newNote: String? = nil) {
        button.title = newNote ?? ""
        button.isHidden = newNote == nil
        self.title.stringValue = title
        self.hint.stringValue = hint
        self.hint.isHidden = hint.isEmpty
        icon.image = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
        icon.isHidden = icon.image == nil
    }

    func center(in view: NSView) {
        translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(self)
        NSLayoutConstraint.activate([
            centerXAnchor.constraint(equalTo: view.centerXAnchor),
            centerYAnchor.constraint(equalTo: view.centerYAnchor),
            widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -48),
            widthAnchor.constraint(lessThanOrEqualToConstant: 320),
        ])
    }
}

/// Selected rows in the app's own colours, a little stronger in the list that has the keyboard.
final class SelectionRow: NSTableRowView {
    var inset = NSSize.zero
    /// For a list steered from a text field, which never has the keyboard itself.
    var alwaysMarked = false

    override func drawSelection(in dirtyRect: NSRect) {
        let area = bounds.insetBy(dx: inset.width, dy: inset.height)
        (hasKeyboard ? Theme.focusedSelection : Theme.selection).setFill()
        NSBezierPath(roundedRect: area, xRadius: 8, yRadius: 8).fill()
        guard hasKeyboard || alwaysMarked else { return }
        // The two fills are close, so a bar shows where the keyboard is.
        Theme.pin.setFill()
        let height = min(area.height - 12, 28)
        let bar = NSRect(x: area.minX + 3, y: area.midY - height / 2, width: 3, height: height)
        NSBezierPath(roundedRect: bar, xRadius: 1.5, yRadius: 1.5).fill()
    }

    private var hasKeyboard = false
    /// Text keeps its normal colours, because the highlight is pale.
    override var isEmphasized: Bool {
        get { false }
        set {
            hasKeyboard = newValue
            needsDisplay = true
        }
    }
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
}

/// A plain background in one of the theme's colours, which follows light and dark mode.
final class ColorView: NSView {
    private let color: NSColor
    init(_ color: NSColor) {
        self.color = color
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { fatalError("Built in code") }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { layer?.backgroundColor = color.cgColor }
}
