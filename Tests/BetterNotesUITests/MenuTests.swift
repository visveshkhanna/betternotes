import AppKit
import Testing
@testable import BetterNotesUI

@MainActor
@Suite(.serialized) struct MenuTests {
    final class NoMenu: NSObject, NSMenuDelegate {}

    private func allItems(_ menu: NSMenu) -> [NSMenuItem] {
        menu.items.flatMap { [$0] + ($0.submenu.map(allItems) ?? []) }
    }

    @Test func everyCommandHasSomethingThatHandlesIt() {
        _ = NSApplication.shared
        let handlers: [AnyClass] = [
            NSApplication.self, AppDelegate.self, MainWindowController.self, NSWindow.self, NoteTextView.self,
            NSSplitViewController.self,
        ]
        let delegate = NoMenu()
        for item in allItems(makeMainMenu(moveMenu: delegate)) {
            guard let action = item.action, item.submenu == nil, !["undo:", "redo:"].contains(NSStringFromSelector(action)) else { continue }
            #expect(handlers.contains { $0.instancesRespond(to: action) }, "\(item.title)")
        }
    }

    @Test func noTwoCommandsShareAShortcut() {
        _ = NSApplication.shared
        let delegate = NoMenu()
        var used: [String: String] = [:]
        for item in allItems(makeMainMenu(moveMenu: delegate)) where !item.keyEquivalent.isEmpty {
            let key = "\(item.keyEquivalentModifierMask.rawValue) \(item.keyEquivalent.lowercased())"
            #expect(used[key] == nil, "\(item.title) and \(used[key] ?? "")")
            used[key] = item.title
        }
    }

    @Test func textSizeStaysInRangeAndScales() {
        defer { Theme.textSize = Theme.standardTextSize }
        Theme.textSize = 500
        #expect(Theme.textSize == Theme.textSizes.upperBound)
        Theme.textSize = 20
        let heading = MarkdownRenderer.render("# Big").text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        #expect(heading?.pointSize == 35)
    }
}
