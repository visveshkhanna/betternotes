import AppKit

final class SettingsWindowController: NSWindowController {
    var onChooseFolder: (URL) -> Void = { _ in }
    var onTextSize: (Int) -> Void = { _ in }

    private let folder = NSTextField(labelWithString: "")
    private let size = NSTextField(labelWithString: "")
    private let stepper = NSStepper()

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 170), styleMask: [.titled, .closable],
            backing: .buffered, defer: false)
        window.title = "Settings"
        window.isReleasedWhenClosed = false
        super.init(window: window)

        folder.lineBreakMode = .byTruncatingMiddle
        folder.isSelectable = true
        folder.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        stepper.minValue = Double(Theme.textSizes.lowerBound)
        stepper.maxValue = Double(Theme.textSizes.upperBound)
        stepper.valueWraps = false
        stepper.target = self
        stepper.action = #selector(sizeChanged(_:))
        stepper.setAccessibilityLabel("Text size")

        let choose = NSButton(title: "Change…", target: self, action: #selector(chooseFolder(_:)))
        let note = NSTextField(wrappingLabelWithString: "Changing the folder doesn't move any notes. To keep them, move the folder in Finder first.")
        note.font = .systemFont(ofSize: 11)
        note.textColor = .secondaryLabelColor
        let grid = NSGridView(views: [
            [NSTextField(labelWithString: "Notes folder:"), NSStackView(views: [folder, choose])],
            [NSGridCell.emptyContentView, note],
            [NSTextField(labelWithString: "Text size:"), NSStackView(views: [size, stepper])],
        ])
        grid.rowSpacing = 10
        grid.columnSpacing = 10
        grid.rowAlignment = .firstBaseline
        grid.column(at: 0).xPlacement = .trailing
        grid.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(grid)
        window.contentView = content
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            grid.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            grid.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            grid.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -20),
            content.widthAnchor.constraint(equalToConstant: 500),
        ])
        window.center()
    }

    required init?(coder: NSCoder) { fatalError("Built in code") }

    func show() {
        refresh()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    func refresh() {
        folder.stringValue = (NotesFolder.configured.url.path as NSString).abbreviatingWithTildeInPath
        folder.toolTip = folder.stringValue
        size.stringValue = "\(Theme.textSize) pt"
        stepper.integerValue = Theme.textSize
    }

    @objc private func sizeChanged(_ sender: Any?) { onTextSize(stepper.integerValue) }

    @objc private func chooseFolder(_ sender: Any?) {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = NotesFolder.configured.url
        panel.prompt = "Use This Folder"
        panel.beginSheetModal(for: window) { [weak self] response in
            if response == .OK, let folder = panel.url { self?.onChooseFolder(folder) }
        }
    }
}
