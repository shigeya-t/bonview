import BonDriver
#if canImport(Darwin)
import Foundation
#else
import FoundationEssentials
#endif

/// The settings file 「設定を書き出す…」 writes and 「設定ファイルから読み込む…」 reads back, shared by the
/// macOS, iOS and Android apps: the servers, each one's channel list and the display settings, not
/// the programme guide. The format is described in `android/…/SettingsBackup.kt`, the Android app's
/// reader and writer; keep the two in step.
///
/// Reading is lenient, as there: unknown keys are ignored, malformed values dropped (the file may
/// have been edited or come from another version), and a server without an address is left out.
public struct SettingsFile: Encodable, Sendable {
    public static let format = "BonViewSettings"
    /// Grows only when an older reader would misread a new file.
    public static let version = 1
    /// Largest file read: many scanned servers make a few hundred KiB.
    public static let maxSize = 8 << 20
    /// More servers / list items than anyone has: the rest of a file claiming more is ignored.
    static let maxProfiles = 100
    static let maxItems = 10_000

    public var profiles: [Profile]
    public var currentProfile: UUID?
    public var preferences: Preferences

    public init(profiles: [Profile], currentProfile: UUID?, preferences: Preferences) {
        self.profiles = profiles
        self.currentProfile = currentProfile
        self.preferences = preferences
    }

    /// One server, in the form of the Apple apps' `ServerProfile`, plus its channel list.
    public struct Profile: Encodable, Sendable {
        public enum Kind: String, Codable, Sendable { case proxy, tunnel }

        public var id: UUID
        public var name: String
        public var kind: Kind
        /// Android writes only the one `kind` uses.
        public var config: ProxyConfig?
        public var tunnel: TunnelConfig?
        public var data: ProfileData
        /// The file has the `ProxyConfig` settings Android lacks (Wake on LAN, buffer size).
        private var hasAppleSettings = true

        public init(id: UUID, name: String, kind: Kind, config: ProxyConfig?, tunnel: TunnelConfig?, data: ProfileData) {
            self.id = id
            self.name = name
            self.kind = kind
            self.config = config
            self.tunnel = tunnel
            self.data = data
        }

        private enum CodingKeys: String, CodingKey { case id, name, kind, config, tunnel, data }

        /// The proxy settings to use when this server replaces one with `old`: what the file does
        /// not say (it came from Android) stays as it was.
        public func config(replacing old: ProxyConfig?) -> ProxyConfig {
            guard var c = config else { return old ?? ProxyConfig() }
            if !hasAppleSettings, let old {
                c.useMagicPacket = old.useMagicPacket
                c.magicPacketAddress = old.magicPacketAddress
                c.magicPacketPort = old.magicPacketPort
                c.macAddress = old.macAddress
                c.tsPacketBufSize = old.tsPacketBufSize
            }
            return c
        }

        /// As `config(replacing:)`, for the Tunnel settings.
        public func tunnel(replacing old: TunnelConfig?) -> TunnelConfig { tunnel ?? old ?? TunnelConfig() }
    }

    /// A server's channel list; the keys are the UserDefaults names without the ".<UUID>" suffix.
    public struct ProfileData: Codable, Sendable, Equatable {
        public var scan: [ScannedChannel] = []
        /// Entry IDs, "<space>-<ch>-<sid>".
        public var channelOrder: [String] = []
        public var hiddenChannels: [String] = []
        public var knownChannels: [String] = []
        /// "<space>-<ch>"
        public var lastChannel: String?
        /// "<space>-<ch>" → SID
        public var lastServices: [String: Int] = [:]

        public init() {}
    }

    /// Display settings under their UserDefaults names; nil = not in the file (another app's setting).
    public struct Preferences: Codable, Sendable, Equatable {
        public var showCaptions: Bool?
        public var captionStyle: String?
        public var epgAutoGrab: Bool?
        public var deinterlaceMode: String?
        public var volume: Double?
        /// iOS and Android.
        public var backgroundPlayback: Bool?
        /// macOS and iOS.
        public var hardwareDecoding: Bool?
        /// macOS.
        public var screenshotFormat: String?
        public var screenshotIncludesCaptions: Bool?

        public init() {}
    }

    // MARK: - Writing

    private enum CodingKeys: String, CodingKey { case format, version, profiles, currentProfile, preferences }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(Self.format, forKey: .format)
        try c.encode(Self.version, forKey: .version)
        try c.encode(profiles, forKey: .profiles)
        try c.encodeIfPresent(currentProfile, forKey: .currentProfile)
        try c.encode(preferences, forKey: .preferences)
    }

    public func encoded() throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try e.encode(self)
    }

    // MARK: - Reading

    public enum ReadError: Error, CustomStringConvertible {
        case notSettings, newerVersion, noServers
        public var description: String {
            switch self {
            case .notSettings: return "BonView の設定ファイルとして読めません"
            case .newerVersion: return "新しいバージョンの BonView で書き出された設定です。アプリを更新してください。"
            case .noServers: return "サーバーが含まれていません"
            }
        }
    }

    /// A settings file, or nil when `data` is not JSON (then it is read as an .ini). Throws when it
    /// is JSON this version can't use.
    public static func parse(_ data: Data) throws -> SettingsFile? {
        var data = data
        if data.starts(with: [0xEF, 0xBB, 0xBF]) { data = Data(data.dropFirst(3)) }  // UTF-8 BOM
        guard data.first(where: { ![0x20, 0x09, 0x0A, 0x0D].contains($0) }) == UInt8(ascii: "{") else { return nil }
        let decoder = JSONDecoder()
        guard let header = try? decoder.decode(Header.self, from: data), header.format == format, header.version >= 1 else {
            throw ReadError.notSettings
        }
        guard header.version <= version else { throw ReadError.newerVersion }
        guard let body = try? decoder.decode(Body.self, from: data) else { throw ReadError.notSettings }
        guard !body.file.profiles.isEmpty else { throw ReadError.noServers }
        return body.file
    }

    private struct Header: Decodable {
        var format: String
        var version: Int
    }

    private struct Body: Decodable {
        var file: SettingsFile

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            var profiles: [Profile] = []
            for p in c.list(Profile.self, .profiles, limit: maxProfiles) where !profiles.contains(where: { $0.id == p.id }) {
                profiles.append(p)
            }
            file = SettingsFile(profiles: profiles, currentProfile: c.value(UUID.self, .currentProfile),
                                preferences: c.value(Preferences.self, .preferences) ?? Preferences())
        }
    }
}

extension SettingsFile.Profile: Decodable {
    private enum ConfigKeys: String, CodingKey {
        case address, port, connectTimeout
        case bonDriver, channelLock, requestB25, useMagicPacket, magicPacketAddress, magicPacketPort, macAddress, tsPacketBufSize
        case origin, sendRecvTimeout
    }

    /// The range the apps' editors offer, in seconds.
    private static func timeout(_ v: Int?) -> Int { min(max(v ?? 5, 1), 120) }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = c.value(String.self, .name) ?? ""
        kind = c.value(Kind.self, .kind) ?? .proxy  // as `ServerProfile`: none before Tunnel support
        data = c.value(SettingsFile.ProfileData.self, .data) ?? SettingsFile.ProfileData()

        if let p = try? c.nestedContainer(keyedBy: ConfigKeys.self, forKey: .config) {
            let d = ProxyConfig()
            config = ProxyConfig(
                address: p.value(String.self, .address) ?? "", port: p.port(.port) ?? d.port,
                bonDriver: p.value(String.self, .bonDriver) ?? "",
                channelLock: UInt8(clamping: p.value(Int.self, .channelLock) ?? 0),
                connectTimeout: Self.timeout(p.value(Int.self, .connectTimeout)),
                useMagicPacket: p.value(Bool.self, .useMagicPacket) ?? false,
                magicPacketAddress: p.value(String.self, .magicPacketAddress),
                magicPacketPort: p.port(.magicPacketPort),
                macAddress: p.value([UInt8].self, .macAddress).flatMap { $0.count == 6 ? $0 : nil },
                tsPacketBufSize: p.value(Int.self, .tsPacketBufSize) ?? d.tsPacketBufSize,
                requestB25: p.value(Bool.self, .requestB25) ?? true)
            hasAppleSettings = p.contains(.useMagicPacket)
        }
        if let t = try? c.nestedContainer(keyedBy: ConfigKeys.self, forKey: .tunnel) {
            tunnel = TunnelConfig(
                address: t.value(String.self, .address) ?? "", port: t.port(.port) ?? TunnelConfig().port,
                origin: t.value(String.self, .origin) ?? "",
                connectTimeout: Self.timeout(t.value(Int.self, .connectTimeout)),
                sendRecvTimeout: Self.timeout(t.value(Int.self, .sendRecvTimeout)))
        }
        let address = (kind == .proxy ? config?.address : tunnel?.address) ?? ""
        guard !address.trimmingWhitespace().isEmpty else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "no address"))
        }
    }
}

extension SettingsFile.ProfileData {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let limit = SettingsFile.maxItems
        /// "1-2-3" → [1, 2, 3], nil unless there are `count` numbers.
        func numbers(_ s: String, _ count: ClosedRange<Int>) -> [UInt32]? {
            let parts = s.split(separator: "-", omittingEmptySubsequences: false)
            let n = parts.compactMap { UInt32($0) }
            return n.count == parts.count && count.contains(n.count) ? n : nil
        }
        func entries(_ key: CodingKeys) -> [String] {
            c.list(String.self, key, limit: limit).filter { numbers($0, 3...3) != nil }
        }
        scan = c.list(ScannedChannel.self, .scan, limit: limit)
        channelOrder = entries(.channelOrder)
        hiddenChannels = entries(.hiddenChannels)
        knownChannels = entries(.knownChannels)
        // A third part (Android keeps the service there) is dropped: it is in `lastServices`.
        lastChannel = c.value(String.self, .lastChannel).flatMap { numbers($0, 2...3) }.map { "\($0[0])-\($0[1])" }
        let services = c.value([String: Lossy<Int>].self, .lastServices) ?? [:]
        for (key, sid) in services.prefix(limit) {
            if let sid = sid.value, (1...0xFFFF).contains(sid), numbers(key, 2...2) != nil { lastServices[key] = sid }
        }
    }
}

extension SettingsFile.Preferences {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        showCaptions = c.value(Bool.self, .showCaptions)
        captionStyle = c.value(String.self, .captionStyle)
        epgAutoGrab = c.value(Bool.self, .epgAutoGrab)
        deinterlaceMode = c.value(String.self, .deinterlaceMode)
        volume = c.value(Double.self, .volume).map { min(max($0, 0), 1) }
        backgroundPlayback = c.value(Bool.self, .backgroundPlayback)
        hardwareDecoding = c.value(Bool.self, .hardwareDecoding)
        screenshotFormat = c.value(String.self, .screenshotFormat)
        screenshotIncludesCaptions = c.value(Bool.self, .screenshotIncludesCaptions)
    }
}

/// A value that may be malformed, so that one bad element doesn't lose the whole list.
private struct Lossy<T: Decodable>: Decodable {
    var value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

private extension KeyedDecodingContainer {
    /// nil when missing, null or malformed.
    func value<T: Decodable>(_ type: T.Type, _ key: Key) -> T? { try? decode(T.self, forKey: key) }

    func port(_ key: Key) -> UInt16? { value(UInt16.self, key).flatMap { $0 == 0 ? nil : $0 } }

    /// The well-formed elements among the first `limit`.
    func list<T: Decodable>(_ type: T.Type, _ key: Key, limit: Int) -> [T] {
        (value([Lossy<T>].self, key) ?? []).prefix(limit).compactMap(\.value)
    }
}
