import Foundation
import ServiceManagement

/// The launch agent that runs `BonView --update-epg --if-due` every hour (and at login) while the
/// app is not open. Its plist is `Contents/Library/LaunchAgents/<bundle id>.update-epg.plist`,
/// written by scripts/bundle.sh; registered and removed with SMAppService.
enum EPGUpdateAgent {
    enum State: Equatable {
        /// Not a bundled app (`swift run`) or the plist is missing.
        case unavailable
        case off
        case on
        /// Registered, but background items of BonView are turned off in System Settings.
        case needsApproval
    }

    private static var plistName: String? {
        guard let id = Bundle.main.bundleIdentifier else { return nil }
        let name = "\(id).update-epg.plist"
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/Library/LaunchAgents/\(name)")
        return FileManager.default.fileExists(atPath: url.path) ? name : nil
    }

    private static var service: SMAppService? {
        plistName.map { SMAppService.agent(plistName: $0) }
    }

    static var state: State {
        guard let service else { return .unavailable }
        switch service.status {
        case .enabled: return .on
        case .requiresApproval: return .needsApproval
        case .notRegistered, .notFound: return .off
        @unknown default: return .off
        }
    }

    /// Register or remove the agent. Throws SMAppService's error.
    static func setEnabled(_ on: Bool) throws {
        guard let service else { return }
        if on {
            try service.register()
        } else {
            try service.unregister()
        }
    }

    static func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
