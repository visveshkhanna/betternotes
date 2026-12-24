import AppKit
import BetterNotesCore

/// Getting around: Quick Open, Back and Forward.
extension MainWindowController {
    // MARK: Back and Forward

    @objc func goBack(_ sender: Any?) { step(-1) }
    @objc func goForward(_ sender: Any?) { step(1) }

    func exists(_ path: NotePath) -> Bool { library.snapshot.notes[path] != nil }

    private func step(_ direction: Int) {
        guard let path = history.next(direction, where: exists) else { return NSSound.beep() }
        let before = history
        history.move(direction, where: exists)
        go(to: path)
        if selected != path { history = before }
    }

    /// The side buttons on a mouse, as in a browser.
    override func otherMouseDown(with event: NSEvent) {
        switch event.buttonNumber {
        case 3: step(-1)
        case 4: step(1)
        default: super.otherMouseDown(with: event)
        }
    }

    /// The trackpad's "swipe between pages" gesture, when it's set to use three fingers.
    override func swipe(with event: NSEvent) {
        if event.deltaX != 0 { step(event.deltaX > 0 ? -1 : 1) } else { super.swipe(with: event) }
    }

    // MARK: Quick Open

    @objc func quickOpen(_ sender: Any?) { openQuickly(typed: "") }
    @objc func quickOpenHeadings(_ sender: Any?) { openQuickly(typed: "#") }
    @objc func quickOpenCommands(_ sender: Any?) { openQuickly(typed: ">") }

    private func openQuickly(typed: String) {
        guard let window, quickOpenPanel == nil, window.attachedSheet == nil else { return }
        let panel = QuickOpenPanel(quickItems(), typed: typed)
        panel.onClose = { [weak self] in
            self?.quickOpenPanel = nil
            self?.window?.makeKey()
        }
        panel.onChoose = { [weak self] in self?.choose($0) }
        quickOpenPanel = panel
        panel.show(over: window)
    }

    private func quickItems() -> QuickItems {
        let snapshot = library.snapshot
        func item(_ note: NoteSummary) -> QuickItem {
            QuickItem(
                target: .note(note.path), title: FuzzyText(note.title),
                detail: note.path.notebook.components.joined(separator: " › "), image: Self.noteImage)
        }
        let recent = history.recent.compactMap { snapshot.notes[$0] }.filter { $0.path.area == .library }
        let isRecent = Set(recent.map(\.path))
        var items = QuickItems(openNote: selected)
        items.notes = (recent + snapshot.library.filter { !isRecent.contains($0.path) }).map(item)

        func place(_ place: SidebarItem, _ kind: String) -> QuickItem {
            QuickItem(target: .place(place), title: FuzzyText(place.name), detail: kind, image: place.image)
        }
        items.places = snapshot.notebooks.sorted { $0.relativePath < $1.relativePath }.map { place(.notebook($0), "Notebook") }
            + snapshot.tags.map { place(.tag($0), "Tag") }
            + NoteStatus.allCases.filter { $0 != .none && snapshot.statuses.contains($0) }.map { place(.status($0), "Status") }
            + [place(.allNotes, ""), place(.trash, "")]

        if selected != nil {
            let headings = MarkdownEditing.headings(in: editor.textView.string as NSString)
            items.headings = headings.enumerated().map { number, heading in
                QuickItem(
                    target: .heading(heading, number: number, of: headings.count),
                    title: FuzzyText(heading.title), detail: "Heading \(heading.level)",
                    image: NSImage(systemSymbolName: "number", accessibilityDescription: nil))
            }
        }
        items.commands = NSApp.mainMenu.map { $0.items.flatMap { menuCommands(in: $0.submenu, prefix: "") } } ?? []
        return items
    }

    private static let noteImage = NSImage(systemSymbolName: "note.text", accessibilityDescription: nil)

    /// Every menu command that would work right now.
    func menuCommands(in menu: NSMenu?, prefix: String) -> [QuickItem] {
        guard let menu, menu !== NSApp.servicesMenu else { return [] }
        menu.delegate?.menuNeedsUpdate?(menu)
        return menu.items.flatMap { item -> [QuickItem] in
            if item.isHidden || item.isSeparatorItem { return [] }
            if let submenu = item.submenu { return menuCommands(in: submenu, prefix: item.title + ": ") }
            guard let action = item.action, !Self.quickActions.contains(action), wouldWork(item, action) else { return [] }
            return [QuickItem(
                target: .command(item), title: FuzzyText(prefix + item.title), detail: item.shortcut,
                image: item.image ?? NSImage(systemSymbolName: "command", accessibilityDescription: nil))]
        }
    }

    /// Asks whatever would handle the command, starting from where the keyboard is in this window.
    private func wouldWork(_ item: NSMenuItem, _ action: Selector) -> Bool {
        var handler: NSResponder? = window?.firstResponder
        while let candidate = handler, !candidate.responds(to: action) { handler = candidate.nextResponder }
        let target: Any? = handler ?? NSApp.target(forAction: action, to: item.target, from: item)
        return (target as? any NSMenuItemValidation)?.validateMenuItem(item) ?? (target != nil)
    }

    private static let quickActions = [
        #selector(quickOpen(_:)), #selector(quickOpenHeadings(_:)), #selector(quickOpenCommands(_:)),
    ]

    func choose(_ target: QuickItem.Target) {
        switch target {
        case .note(let path): go(to: path)
        case .place(let item): show(item)
        case .heading(let heading, let number, let count): editor.reveal(heading, number: number, of: count)
        case .search(let text): showSearch(text)
        case .command(let item):
            guard let action = item.action else { return }
            // As if chosen from the menu while this window had the keyboard.
            if window?.firstResponder?.tryToPerform(action, with: item) != true {
                NSApp.sendAction(action, to: item.target, from: item)
            }
        }
    }

    private func showSearch(_ text: String) {
        if sidebar.selection == .trash { sidebar.select(.allNotes) }
        searchNotes(nil)
        list.searchField.stringValue = text
        list.onSearch(text)
    }
}

extension NSMenuItem {
    /// The shortcut as menus write it, for example ⇧⌘P.
    var shortcut: String {
        guard !keyEquivalent.isEmpty else { return "" }
        let flags = keyEquivalentModifierMask
        let marks: [(NSEvent.ModifierFlags, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        let key = ["\r": "↩", "\u{8}": "⌫"][keyEquivalent] ?? keyEquivalent.uppercased()
        return marks.filter { flags.contains($0.0) }.map(\.1).joined() + key
    }
}
