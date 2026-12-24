import Foundation

/// The version line in the menu-bar dropdown, read from the app bundle's Info.plist.
enum AppVersion {
    static func menuTitle(info: [String: Any]? = Bundle.main.infoDictionary) -> String {
        guard let version = info?["CFBundleShortVersionString"] as? String, !version.isEmpty else {
            // The bare SwiftPM binary has no Info.plist.
            return "Development build"
        }
        return "Version \(version)"
    }
}
