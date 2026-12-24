import Foundation

public enum AppIdentity {
    /// Must match CFBundleIdentifier in Resources/Info.plist.
    public static let bundleID = "dev.visvesh.betternotes"
    static let earlierBundleID = "local.betternotes.app"

    /// Copies the settings saved under the app's earlier identifier, unless there are newer ones.
    public static func adoptEarlierSettings() {
        copySettings(from: earlierBundleID, to: bundleID)
    }

    static func copySettings(from old: String, to new: String) {
        let defaults = UserDefaults.standard
        guard defaults.persistentDomain(forName: new)?.isEmpty != false,
              let settings = defaults.persistentDomain(forName: old), !settings.isEmpty else { return }
        defaults.setPersistentDomain(settings, forName: new)
    }
}
