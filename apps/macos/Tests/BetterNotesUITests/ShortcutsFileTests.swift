import AppKit
import Testing
@testable import BetterNotesUI

/// The website lists shortcuts from this file, so it must match the menus.
@MainActor
@Suite struct ShortcutsFileTests {
    private struct Section: Codable, Equatable {
        var menu: String
        var items: [Item]
    }

    private struct Item: Codable, Equatable {
        var title: String
        var keys: String
    }

    private final class NoMenu: NSObject, NSMenuDelegate {}

    private func keys(of item: NSMenuItem) -> String {
        let symbols: [(NSEvent.ModifierFlags, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        let modifiers = symbols.filter { item.keyEquivalentModifierMask.contains($0.0) }.map(\.1).joined()
        let key = ["\r": "↩", "\u{8}": "⌫"][item.keyEquivalent] ?? item.keyEquivalent.uppercased()
        return modifiers + key
    }

    private func items(in menu: NSMenu, under parent: String = "") -> [Item] {
        menu.items.filter { !$0.isHidden }.flatMap { item in
            if let submenu = item.submenu { return items(in: submenu, under: item.title + ": ") }
            return item.keyEquivalent.isEmpty ? [] : [Item(title: parent + item.title, keys: keys(of: item))]
        }
    }

    @Test func matchesTheMenus() throws {
        _ = NSApplication.shared
        let delegate = NoMenu()
        let sections = makeMainMenu(moveMenu: delegate).items.compactMap(\.submenu)
            .map { Section(menu: $0.title, items: items(in: $0)) }
            .filter { !$0.items.isEmpty }
        #expect(sections.count > 5)

        let file = URL(fileURLWithPath: #filePath).appending(path: "../../../../docs/shortcuts.json").standardizedFileURL
        if ProcessInfo.processInfo.environment["UPDATE_SHORTCUTS"] != nil {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            try (encoder.encode(sections) + Data("\n".utf8)).write(to: file)
        }
        let saved = try JSONDecoder().decode([Section].self, from: Data(contentsOf: file))
        #expect(saved == sections, "Run UPDATE_SHORTCUTS=1 scripts/test --filter ShortcutsFile")
    }
}
