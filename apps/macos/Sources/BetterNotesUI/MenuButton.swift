import AppKit

/// Text with a small arrow that opens a menu. The menu's delegate can fill it at that moment.
final class MenuButton: NSButton {
    let choices = NSMenu()

    /// What is chosen now, or what the menu does.
    var text = "" { didSet { showText() } }

    /// Longer text is shortened. Squeezing the button instead would cost it its padding and arrow.
    var maxTextWidth = CGFloat.infinity { didSet { if maxTextWidth != oldValue { showText() } } }

    private static let textFont = NSFont.systemFont(ofSize: 12)

    private func showText() {
        var color = Theme.support
        effectiveAppearance.performAsCurrentDrawingAppearance {
            color = NSColor(cgColor: Theme.support.cgColor) ?? color
        }
        let arrow = NSTextAttachment()
        arrow.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 8, weight: .semibold).applying(.init(paletteColors: [color])))
        // A set size keeps the arrow from making the line taller and moving the text.
        if let size = arrow.image?.size { arrow.bounds = NSRect(x: 0, y: 1, width: size.width, height: size.height) }
        let title = NSMutableAttributedString(string: shortened + " ", attributes: [
            .font: Self.textFont, .foregroundColor: Theme.support,
        ])
        title.append(NSAttributedString(attachment: arrow))
        attributedTitle = title
        setAccessibilityValue(text)
    }

    /// A path gives up its first parts, because the last one says where you are.
    private var shortened: String {
        func fits(_ text: String) -> Bool {
            (text as NSString).size(withAttributes: [.font: Self.textFont]).width <= maxTextWidth
        }
        guard !fits(text) else { return text }
        let parts = text.components(separatedBy: Self.separator)
        for dropped in 1..<max(parts.count, 1) {
            let candidate = (["…"] + parts[dropped...]).joined(separator: Self.separator)
            if fits(candidate) { return candidate }
        }
        var last = parts[parts.count - 1]
        while last.count > 1, !fits(last + "…") { last.removeLast() }
        return last + "…"
    }

    static let separator = " › "

    // The arrow's colour is fixed when its image is made.
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        showText()
    }

    convenience init(symbol: String, label: String) {
        self.init(title: "", target: nil, action: nil)
        target = self
        action = #selector(openMenu(_:))
        bezelStyle = .accessoryBarAction
        showsBorderOnlyWhileMouseInside = true
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        symbolConfiguration = .init(pointSize: 11, weight: .regular)
        contentTintColor = Theme.support
        imagePosition = .imageLeading
        imageHugsTitle = true
        setButtonType(.momentaryPushIn)
        setAccessibilityRole(.popUpButton)
        setAccessibilityLabel(label)
    }

    @objc private func openMenu(_ sender: Any?) {
        choices.popUp(positioning: nil, at: NSPoint(x: 0, y: isFlipped ? bounds.maxY + 4 : -4), in: self)
    }
}
