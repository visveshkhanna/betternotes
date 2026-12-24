import AppKit

/// Plain text that looks like a button under the pointer. Clicking it opens a menu, whose delegate can fill it at that moment.
final class MenuButton: NSButton {
    let choices = NSMenu()

    convenience init(symbol: String, label: String) {
        self.init(title: "", target: nil, action: nil)
        target = self
        action = #selector(openMenu(_:))
        bezelStyle = .accessoryBarAction
        showsBorderOnlyWhileMouseInside = true
        font = .systemFont(ofSize: 12)
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        symbolConfiguration = .init(pointSize: 11, weight: .regular)
        contentTintColor = .secondaryLabelColor
        imagePosition = .imageLeading
        imageHugsTitle = true
        lineBreakMode = .byTruncatingMiddle
        setAccessibilityLabel(label)
        setButtonType(.momentaryChange)
    }

    @objc private func openMenu(_ sender: Any?) {
        choices.popUp(positioning: nil, at: NSPoint(x: 0, y: isFlipped ? bounds.maxY + 4 : -4), in: self)
    }
}
