import Foundation
import Testing
@testable import BetterNotesCore

@Suite struct AppIdentityTests {
    @Test func settingsMoveOnceAndNeverReplaceNewerOnes() {
        let old = "betternotes-test-old-\(UUID().uuidString)", new = "betternotes-test-new-\(UUID().uuidString)"
        let defaults = UserDefaults.standard
        defer { for name in [old, new] { defaults.removePersistentDomain(forName: name) } }

        AppIdentity.copySettings(from: old, to: new)
        #expect(defaults.persistentDomain(forName: new)?.isEmpty != false)

        defaults.setPersistentDomain(["textSize": 17], forName: old)
        AppIdentity.copySettings(from: old, to: new)
        #expect(defaults.persistentDomain(forName: new)?["textSize"] as? Int == 17)

        defaults.setPersistentDomain(["textSize": 20], forName: new)
        AppIdentity.copySettings(from: old, to: new)
        #expect(defaults.persistentDomain(forName: new)?["textSize"] as? Int == 20)
    }

    @Test func matchesTheBundle() throws {
        let plist = URL(fileURLWithPath: #filePath).appending(path: "../../../Resources/Info.plist").standardizedFileURL
        let info = try PropertyListSerialization.propertyList(from: Data(contentsOf: plist), format: nil) as? [String: Any]
        #expect(info?["CFBundleIdentifier"] as? String == AppIdentity.bundleID)
    }
}
