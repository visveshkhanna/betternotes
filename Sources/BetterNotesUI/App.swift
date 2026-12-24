import AppKit
import BetterNotesCore

@MainActor
public func runBetterNotes() {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    withExtendedLifetime(delegate) { app.run() }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var window: MainWindowController?

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = makeMainMenu()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let window = MainWindowController(library: LibraryModel(folder: .configured), remembersLayout: true)
        self.window = window
        window.showWindow(nil)
        NSApp.activate()
        window.start()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        window?.start()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { window?.showWindow(nil) }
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
}

struct NotesFolder {
    let url: URL
    /// Only the standard folder is created when missing. A chosen one may be on a disk
    /// that isn't connected, where creating it would hide the problem.
    let createIfMissing: Bool

    /// Set with `defaults write local.betternotes.app notesFolder <path>`, or `-notesFolder <path>` at launch.
    static var configured: NotesFolder {
        if let path = UserDefaults.standard.string(forKey: "notesFolder"), !path.isEmpty {
            return NotesFolder(url: URL(fileURLWithPath: (path as NSString).expandingTildeInPath), createIfMissing: false)
        }
        return NotesFolder(url: .documentsDirectory.appending(path: "BetterNotes"), createIfMissing: true)
    }
}
