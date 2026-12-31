import ChannelScan
import BonDriver
import Foundation
import MediaCore

/// One selectable "BonDriver" entry (the driver list): a remote tuner reached through
/// BonDriverProxy(Ex) or BonDriverTunnel.
struct ServerProfile: Codable, Identifiable, Hashable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case proxy
        case tunnel
        var id: Self { self }
        var label: String {
            switch self {
            case .proxy: return "BonDriverProxy(Ex)"
            case .tunnel: return "BonDriverTunnel"
            }
        }
    }

    var id = UUID()
    var name: String
    var kind: Kind = .proxy
    var config: ProxyConfig
    var tunnel = TunnelConfig()

    init(name: String, kind: Kind = .proxy, config: ProxyConfig = ProxyConfig(), tunnel: TunnelConfig = TunnelConfig()) {
        self.name = name
        self.kind = kind
        self.config = config
        self.tunnel = tunnel
    }

    // Profiles saved before Tunnel support have no `kind` / `tunnel`.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        kind = try c.decodeIfPresent(Kind.self, forKey: .kind) ?? .proxy
        config = try c.decodeIfPresent(ProxyConfig.self, forKey: .config) ?? ProxyConfig()
        tunnel = try c.decodeIfPresent(TunnelConfig.self, forKey: .tunnel) ?? TunnelConfig()
    }

    var address: String { kind == .proxy ? config.address : tunnel.address }
    var port: UInt16 { kind == .proxy ? config.port : tunnel.port }
    var driverName: String { kind == .proxy ? config.bonDriver : "BonDriver_\(TunnelConfig.normalizeOrigin(tunnel.origin)).dll" }

    var displayName: String {
        name.isEmpty ? "\(driverName) @ \(address)" : name
    }

    /// Blocking: connect and create the remote BonDriver.
    func makeDriver() throws -> BonDriver {
        switch kind {
        case .proxy: return try ProxyClient.connect(config: config)
        case .tunnel: return try TunnelClient.connect(config: tunnel)
        }
    }

    static let maxConfigSize = 256 * 1024

    struct ConfigFileTooLarge: Error, CustomStringConvertible {
        var description: String { "設定ファイルとしては大きすぎます" }
    }

    /// What 「設定ファイルから読み込む…」 found in a file.
    enum Imported {
        case server(ServerProfile)
        /// BonView's own settings file, written on any platform.
        case settings(SettingsFile)
    }

    /// A server from a BonDriver_Proxy.ini / .conf (Proxy) or BonDriver_*.ini (Tunnel) file, or the
    /// contents of a BonView settings file.
    static func imported(from url: URL) throws -> Imported {
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        // Read no more than a settings file may have, and accept an .ini only up to
        // `maxConfigSize` (as on Android): a real one is a few KB.
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: SettingsFile.maxSize + 1) ?? Data()
        guard data.count <= SettingsFile.maxSize else { throw ConfigFileTooLarge() }
        if let settings = try SettingsFile.parse(data) { return .settings(settings) }
        guard data.count <= maxConfigSize else { throw ConfigFileTooLarge() }
        // Windows .ini files are usually Shift_JIS.
        let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .shiftJIS) ?? ""
        let name = url.deletingPathExtension().lastPathComponent
        if TunnelConfig.looksLikeTunnelConfig(text) {
            // BonDriver_hoge.ini of BonDriver_Tunnel (origin defaults to the file name).
            return .server(ServerProfile(name: name, kind: .tunnel, tunnel: try TunnelConfig.parse(text, fileName: url.lastPathComponent)))
        }
        return .server(ServerProfile(name: name, kind: .proxy, config: try ProxyConfig.parse(text)))
    }

    static let sample = ServerProfile(name: "地デジ (PT3)", config: ProxyConfig(address: "192.168.0.10", port: 1192, bonDriver: "BonDriver_PT3-T.dll"),
                                      tunnel: TunnelConfig(address: "192.168.0.10", origin: "PT3-T"))
}

enum Preferences {
    private static let profilesKey = "profiles"
    private static let currentKey = "currentProfile"

    static func loadProfiles() -> [ServerProfile] {
        CloudSettings.start()
        guard let data = UserDefaults.standard.data(forKey: profilesKey),
              let list = try? JSONDecoder().decode([ServerProfile].self, from: data) else { return [] }
        return list
    }

    static func saveProfiles(_ list: [ServerProfile]) {
        if let data = try? encoder.encode(list) { set(data, forKey: profilesKey) }
    }

    /// Sorted keys: the same value always encodes to the same bytes, so a value that came from
    /// iCloud and is written back unchanged is not sent again.
    static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = .sortedKeys
        return e
    }

    static var currentProfileID: UUID? {
        get { UserDefaults.standard.string(forKey: currentKey).flatMap(UUID.init) }
        set { set(newValue?.uuidString, forKey: currentKey) }
    }

    static func lastChannel(for profile: UUID) -> (UInt32, UInt32)? {
        guard let s = UserDefaults.standard.string(forKey: "lastChannel.\(profile)") else { return nil }
        let parts = s.split(separator: "-").compactMap { UInt32($0) }
        return parts.count == 2 ? (parts[0], parts[1]) : nil
    }

    static func setLastChannel(_ ch: (UInt32, UInt32), for profile: UUID) {
        set("\(ch.0)-\(ch.1)", forKey: "lastChannel.\(profile)")
    }

    /// Last service per physical channel, one dictionary per profile ("<space>-<ch>" → SID).
    /// (Earlier versions used one `lastService.<profile>.<space>-<ch>` key per channel, which
    /// added up towards iCloud's 1,024-key limit; those are still read.)
    static func lastService(for profile: UUID, space: UInt32, channel: UInt32) -> UInt16? {
        let all = UserDefaults.standard.dictionary(forKey: "lastServices.\(profile)") as? [String: Int] ?? [:]
        let v = all["\(space)-\(channel)"] ?? UserDefaults.standard.integer(forKey: "lastService.\(profile).\(space)-\(channel)")
        return v > 0 ? UInt16(clamping: v) : nil
    }

    static func setLastService(_ sid: UInt16, for profile: UUID, space: UInt32, channel: UInt32) {
        let key = "lastServices.\(profile)"
        var all = UserDefaults.standard.dictionary(forKey: key) as? [String: Int] ?? [:]
        guard all["\(space)-\(channel)"] != Int(sid) else { return }
        all["\(space)-\(channel)"] = Int(sid)
        set(all, forKey: key)
    }

    /// Servers deleted on this device (local only, newest last). A merge with iCloud — turning sync
    /// back on, a new account — must not bring them back from the other devices' copy of the list.
    static let deletedProfilesKey = "deletedProfiles"
    private static let deletedProfilesLimit = 200

    static var deletedProfileIDs: Set<UUID> {
        Set((UserDefaults.standard.stringArray(forKey: deletedProfilesKey) ?? []).compactMap(UUID.init(uuidString:)))
    }

    static func recordDeletedProfiles(_ ids: Set<UUID>) {
        var list = UserDefaults.standard.stringArray(forKey: deletedProfilesKey) ?? []
        let new = ids.map(\.uuidString)
        list.removeAll { new.contains($0) }
        list += new.sorted()
        UserDefaults.standard.set(Array(list.suffix(deletedProfilesLimit)), forKey: deletedProfilesKey)
    }

    /// These servers were added again (from a settings file).
    static func forgetDeletedProfiles(_ ids: Set<UUID>) {
        guard let list = UserDefaults.standard.stringArray(forKey: deletedProfilesKey) else { return }
        let back = Set(ids.map(\.uuidString))
        UserDefaults.standard.set(list.filter { !back.contains($0) }, forKey: deletedProfilesKey)
    }

    /// Everything stored for a deleted profile (removals of synced keys reach iCloud too).
    static func removeData(for profile: UUID) {
        for prefix in ["scan.", "channelOrder.", "hiddenChannels.", "knownChannels.", "lastChannel.", "lastServices.", "epgLastGrab.", "epgSharedLastGrab."] {
            set(nil, forKey: prefix + profile.uuidString)
        }
        for key in UserDefaults.standard.dictionaryRepresentation().keys where key.hasPrefix("lastService.\(profile).") {
            UserDefaults.standard.removeObject(forKey: key)
        }
        AppModel.removeEPGFile(for: profile)
    }

    static func scanResult(for profile: UUID) -> [ScannedChannel] {
        guard let data = UserDefaults.standard.data(forKey: "scan.\(profile)"),
              let list = try? JSONDecoder().decode([ScannedChannel].self, from: data) else { return [] }
        return list
    }

    static func setScanResult(_ list: [ScannedChannel], for profile: UUID) {
        if list.isEmpty {
            set(nil, forKey: "scan.\(profile)")
        } else if let data = try? encoder.encode(list) {
            set(data, forKey: "scan.\(profile)")
        }
    }

    static func channelOrder(for profile: UUID) -> [String] {
        UserDefaults.standard.stringArray(forKey: "channelOrder.\(profile)") ?? []
    }

    static func setChannelOrder(_ ids: [String], for profile: UUID) {
        set(ids.isEmpty ? nil : ids, forKey: "channelOrder.\(profile)")
    }

    static func hiddenEntries(for profile: UUID) -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: "hiddenChannels.\(profile)") ?? [])
    }

    static func setHiddenEntries(_ ids: Set<String>, for profile: UUID) {
        set(ids.isEmpty ? nil : ids.sorted(), forKey: "hiddenChannels.\(profile)")
    }

    /// Entry IDs already seen by a scan (auto-hide applies only to new ones).
    static func knownEntries(for profile: UUID) -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: "knownChannels.\(profile)") ?? [])
    }

    static func setKnownEntries(_ ids: Set<String>, for profile: UUID) {
        set(ids.isEmpty ? nil : ids.sorted(), forKey: "knownChannels.\(profile)")
    }

    /// Write a setting (nil removes it); settings shared through iCloud are sent there too.
    static func set(_ value: Any?, forKey key: String) {
        if let value { UserDefaults.standard.set(value, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        CloudSettings.didSet(key)
    }

    static func double(_ key: String, default d: Double) -> Double {
        UserDefaults.standard.object(forKey: key) as? Double ?? d
    }

    static func bool(_ key: String, default d: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? d
    }

    /// `deinterlaceMode`, falling back to the older on/off `deinterlace` key (on = 59.94p).
    static var deinterlaceMode: DeinterlaceMode {
        if let raw = UserDefaults.standard.string(forKey: "deinterlaceMode"), let mode = DeinterlaceMode(rawValue: raw) {
            return mode
        }
        return bool("deinterlace", default: true) ? .fieldRate : .off
    }

    #if os(macOS)
    /// Where screenshots go: the saved folder, or ~/Pictures/BonView.
    static var screenshotFolder: URL {
        if let path = UserDefaults.standard.string(forKey: "screenshotFolder"), !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        let pictures = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures")
        return pictures.appendingPathComponent("BonView", isDirectory: true)
    }
    #endif
}
