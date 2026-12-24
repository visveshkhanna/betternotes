import AppKit
import BetterNotesCore

@MainActor
private func item(
    _ title: String, _ action: Selector?, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = .command, tag: Int = 0
) -> NSMenuItem {
    let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
    item.keyEquivalentModifierMask = modifiers
    item.tag = tag
    return item
}

@MainActor
func makeStatusItems() -> [NSMenuItem] {
    NoteStatus.allCases.enumerated().map { index, value in
        let choice = item(value.label, #selector(MainWindowController.setStatus(_:)), "\(index)", [.command, .control], tag: index)
        choice.image = value.image
        return choice
    }
}

@MainActor
func makeSortItems() -> [NSMenuItem] {
    ListOrder.allCases.map { item($0.label, #selector(MainWindowController.sortNotes(_:)), tag: $0.rawValue) }
}

/// The Note menu's contents, also shown when right-clicking a note.
@MainActor
func makeNoteItems(moveMenu: NSMenuDelegate) -> [NSMenuItem] {
    let status = item("Status", nil)
    status.submenu = NSMenu()
    status.submenu?.items = makeStatusItems()
    let move = item("Move to", nil)
    move.submenu = NSMenu()
    move.submenu?.delegate = moveMenu
    return [
        item("Pin", #selector(MainWindowController.togglePin(_:)), "p", [.command, .control]),
        status,
        item("Edit Tags", #selector(MainWindowController.editTags(_:)), "t", [.command, .shift]),
        move,
        item("Duplicate", #selector(MainWindowController.duplicateNote(_:)), "d"),
        .separator(),
        item("Show in Finder", #selector(MainWindowController.showInFinder(_:)), "r", [.command, .shift]),
        .separator(),
        // Not ⌘⌫, which deletes to the start of the line while writing.
        item("Move to Trash", #selector(MainWindowController.trashNote(_:)), "\u{8}", [.command, .shift]),
        item("Restore from Trash", #selector(MainWindowController.restoreNote(_:))),
    ]
}

@MainActor
func makeSidebarMenu() -> NSMenu {
    let menu = NSMenu()
    menu.items = [
        item("New Notebook", #selector(MainWindowController.newNotebook(_:))),
        item("New Notebook Inside", #selector(MainWindowController.newNotebookInside(_:))),
        .separator(),
        item("Rename", #selector(MainWindowController.renameNotebook(_:))),
        item("Move to Trash…", #selector(MainWindowController.trashNotebook(_:))),
    ]
    return menu
}

@MainActor
func makeMainMenu(moveMenu: NSMenuDelegate) -> NSMenu {
    let main = NSMenu()

    func add(_ title: String, _ items: [NSMenuItem]) -> NSMenu {
        let menu = NSMenu(title: title)
        menu.items = items
        let holder = NSMenuItem()
        holder.submenu = menu
        main.addItem(holder)
        return menu
    }
    _ = add("BetterNotes", [
        item("About BetterNotes", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
        .separator(),
        item("Settings…", #selector(AppDelegate.showSettings(_:)), ","),
        .separator(),
        item("Hide BetterNotes", #selector(NSApplication.hide(_:)), "h"),
        item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
        item("Show All", #selector(NSApplication.unhideAllApplications(_:))),
        .separator(),
        item("Quit BetterNotes", #selector(NSApplication.terminate(_:)), "q"),
    ])
    _ = add("File", [
        item("New Note", #selector(MainWindowController.newNote(_:)), "n"),
        item("New Notebook", #selector(MainWindowController.newNotebook(_:)), "n", [.command, .shift]),
        .separator(),
        item("Save", #selector(MainWindowController.saveNote(_:)), "s"),
        item("Close Window", #selector(NSWindow.performClose(_:)), "w"),
        .separator(),
        item("Empty Trash…", #selector(MainWindowController.emptyTrash(_:))),
    ])
    _ = add("Edit", [
        item("Undo", Selector(("undo:")), "z"),
        item("Redo", Selector(("redo:")), "z", [.command, .shift]),
        .separator(),
        item("Cut", #selector(NSText.cut(_:)), "x"),
        item("Copy", #selector(NSText.copy(_:)), "c"),
        item("Paste", #selector(NSText.paste(_:)), "v"),
        item("Select All", #selector(NSText.selectAll(_:)), "a"),
        .separator(),
        item("Search All Notes", #selector(MainWindowController.searchNotes(_:)), "f", [.command, .shift]),
        item("Find in Note…", #selector(NSTextView.performFindPanelAction(_:)), "f", tag: NSTextFinder.Action.showFindInterface.rawValue),
        item("Find Next", #selector(NSTextView.performFindPanelAction(_:)), "g", tag: NSTextFinder.Action.nextMatch.rawValue),
        item("Find Previous", #selector(NSTextView.performFindPanelAction(_:)), "g", [.command, .shift],
             tag: NSTextFinder.Action.previousMatch.rawValue),
        .separator(),
        item("Check Spelling While Typing", #selector(NSTextView.toggleContinuousSpellChecking(_:))),
    ])
    // ⌘+ needs Shift on most keyboards, so ⌘= works too without taking up space in the menu.
    let biggerWithoutShift = item("Bigger Text", #selector(AppDelegate.biggerText(_:)), "=")
    biggerWithoutShift.isHidden = true
    biggerWithoutShift.allowsKeyEquivalentWhenHidden = true
    func heading(_ title: String, _ level: Int) -> NSMenuItem {
        item(title, #selector(NoteTextView.setHeading(_:)), "\(level)", [.command, .option], tag: level)
    }
    _ = add("Format", [
        item("Bold", #selector(NoteTextView.toggleStrong(_:)), "b"),
        item("Italic", #selector(NoteTextView.toggleEmphasis(_:)), "i"),
        item("Strikethrough", #selector(NoteTextView.toggleStrikethrough(_:)), "x", [.command, .shift]),
        item("Code", #selector(NoteTextView.toggleCode(_:)), "e"),
        item("Link", #selector(NoteTextView.insertLink(_:)), "k"),
        .separator(),
        heading("Heading 1", 1), heading("Heading 2", 2), heading("Heading 3", 3), heading("Plain Text", 0),
        .separator(),
        item("Tick or Untick Task", #selector(NoteTextView.toggleTask(_:)), "\r"),
    ])
    _ = add("Note", makeNoteItems(moveMenu: moveMenu))
    _ = add("Go", [
        item("Back", #selector(MainWindowController.goBack(_:)), "["),
        item("Forward", #selector(MainWindowController.goForward(_:)), "]"),
        .separator(),
        item("Quick Open…", #selector(MainWindowController.quickOpen(_:)), "p"),
        item("Go to Heading…", #selector(MainWindowController.quickOpenHeadings(_:)), "o", [.command, .shift]),
        item("Run a Command…", #selector(MainWindowController.quickOpenCommands(_:)), "k", [.command, .shift]),
    ])
    let sort = item("Sort Notes By", nil)
    sort.submenu = NSMenu(title: "Sort Notes By")
    sort.submenu?.items = makeSortItems()
    _ = add("View", [
        item("Preview", #selector(MainWindowController.togglePreview(_:)), "p", [.command, .shift]),
        item("Editor and Preview Side by Side", #selector(MainWindowController.toggleSideBySide(_:)), "p", [.command, .option]),
        item("Focus on Writing", #selector(MainWindowController.toggleFocus(_:)), "d", [.command, .shift]),
        .separator(),
        sort,
        .separator(),
        item("Bigger Text", #selector(AppDelegate.biggerText(_:)), "+"),
        biggerWithoutShift,
        item("Smaller Text", #selector(AppDelegate.smallerText(_:)), "-"),
        item("Standard Text Size", #selector(AppDelegate.standardText(_:)), "0"),
        .separator(),
        item("Show or Hide Sidebar", #selector(NSSplitViewController.toggleSidebar(_:)), "s", [.command, .control]),
    ])
    let window = add("Window", [
        item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
        item("Zoom", #selector(NSWindow.performZoom(_:))),
    ])
    NSApp.windowsMenu = window
    NSApp.helpMenu = add("Help", [
        item("Search and Shortcut Help", #selector(AppDelegate.showHelp(_:)), "?"),
        item("Add Sample Notes", #selector(MainWindowController.addSampleNotes(_:))),
    ])
    return main
}
