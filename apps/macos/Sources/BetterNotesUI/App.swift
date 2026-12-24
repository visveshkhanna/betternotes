import AppKit
import BetterNotesCore

@MainActor
public func runBetterNotes() {
    AppIdentity.adoptEarlierSettings()
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    withExtendedLifetime(delegate) { app.run() }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var window: MainWindowController?
    private var settings: SettingsWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let size = UserDefaults.standard.integer(forKey: "textSize")
        if size > 0 { Theme.textSize = size }
        openLibrary()
        NSApp.activate()
    }

    private func openLibrary() {
        let window = MainWindowController(library: LibraryModel(folder: .configured), remembersLayout: true)
        self.window = window
        NSApp.mainMenu = makeMainMenu(moveMenu: window)
        window.showWindow(nil)
        window.start()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        window?.start()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if window?.window?.isVisible != true { window?.showWindow(nil) }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let window, !window.editor.prepareToLeave() else { return .terminateNow }
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = "Your last changes couldn't be saved"
        alert.informativeText = "If you quit now, they will be lost."
        alert.addButton(withTitle: "Keep Editing")
        alert.addButton(withTitle: "Quit Without Saving").hasDestructiveAction = true
        return alert.runModal() == .alertFirstButtonReturn ? .terminateCancel : .terminateNow
    }

    // MARK: Settings

    @objc func showSettings(_ sender: Any?) {
        let settings = settings ?? SettingsWindowController()
        self.settings = settings
        settings.onChooseFolder = { [weak self] in self?.useFolder($0) }
        settings.onTextSize = { [weak self] in self?.setTextSize($0) }
        settings.show()
    }

    /// Switches to another notes folder. Nothing is moved or copied.
    private func useFolder(_ folder: URL) {
        guard folder.standardizedFileURL != NotesFolder.configured.url.standardizedFileURL else { return }
        guard let old = window, old.editor.prepareToLeave() else { return NSSound.beep() }
        UserDefaults.standard.set(folder.path, forKey: "notesFolder")
        // Free the name, so the new window can remember its size and place.
        old.window?.setFrameAutosaveName("")
        old.close()
        openLibrary()
        settings?.show()
    }

    @objc func biggerText(_ sender: Any?) { setTextSize(Theme.textSize + 1) }
    @objc func smallerText(_ sender: Any?) { setTextSize(Theme.textSize - 1) }
    @objc func standardText(_ sender: Any?) { setTextSize(Theme.standardTextSize) }

    private func setTextSize(_ size: Int) {
        Theme.textSize = size
        UserDefaults.standard.set(Theme.textSize, forKey: "textSize")
        window?.editor.textSizeChanged()
        settings?.refresh()
    }

    @objc func showHelp(_ sender: Any?) {
        let alert = NSAlert()
        alert.messageText = "Search and shortcuts"
        alert.informativeText = """
        Search looks in titles, text and tags. Narrow it with:
        tag:travel   status:active   book:Work   title:plan   body:kyoto
        "exact words"   -tag:done to leave something out

        ⌘P  Go to any note, notebook or tag. Type > for commands, # for headings
        ⌘[  Back          ⌘]  Forward          ⇧⌘D  Focus on writing
        ⌘N  New note          ⇧⌘N  New notebook          ⌘D  Duplicate
        ⇧⌘F  Search all notes          ⌘F  Find in this note
        ⇧⌘P  Preview          ⌥⌘P  Side by side
        ⌘↩  Tick a task          ⌘K  Link          ⌘-click  Open a link
        ⇧⌘T  Edit tags          ⌃⌘P  Pin          ⌃⌘0–4  Status
        ⇧⌘⌫  Move the note to the trash
        ⌘-click or ⇧-click in the list to change several notes at once
        """
        alert.runModal()
    }
}

struct NotesFolder {
    let url: URL
    /// Only the standard folder is created when missing. A chosen one may be on a disk
    /// that isn't connected, where creating it would hide the problem.
    let createIfMissing: Bool

    /// Chosen in Settings, or given at launch with `-notesFolder <path>`.
    static var configured: NotesFolder {
        if let path = UserDefaults.standard.string(forKey: "notesFolder"), !path.isEmpty {
            return NotesFolder(url: URL(fileURLWithPath: (path as NSString).expandingTildeInPath), createIfMissing: false)
        }
        return NotesFolder(url: .documentsDirectory.appending(path: "BetterNotes"), createIfMissing: true)
    }
}
