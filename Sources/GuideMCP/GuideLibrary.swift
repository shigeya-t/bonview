import ChannelScan
import Foundation
import TSCore

/// Read-only view of what the BonView app saved: servers, channel scans (with the user's order and
/// hidden entries) and programme guide files. Never writes anything.
///
/// The app keeps its settings in UserDefaults (domain `io.github.shigeya-t.BonView`, see AGENTS.md
/// "Persisted settings") and the guide in `~/Library/Application Support/BonView/EPG/<uuid>.json`.
public final class GuideLibrary {
    public static let appDefaultsDomain = "io.github.shigeya-t.BonView"

    public static var defaultEPGDirectory: URL {
        URL.applicationSupportDirectory.appendingPathComponent("BonView/EPG")
    }

    /// The app's defaults. Inside BonView.app (Contents/MacOS) the main bundle is the app itself,
    /// whose domain is `.standard`; a suite with one's own bundle identifier is not allowed.
    public static func appDefaults(domain: String = appDefaultsDomain) -> UserDefaults {
        if Bundle.main.bundleIdentifier == domain { return .standard }
        return UserDefaults(suiteName: domain) ?? .standard
    }

    let defaults: UserDefaults
    let epgDirectory: URL
    private var cache: [UUID: (modified: Date?, store: Result<EPGStore, GuideError>)] = [:]

    public init(defaults: UserDefaults, epgDirectory: URL = GuideLibrary.defaultEPGDirectory) {
        self.defaults = defaults
        self.epgDirectory = epgDirectory
    }

    // MARK: Servers

    public struct Server {
        public var id: UUID
        public var name: String
    }

    /// Only what is needed to name a server: addresses are never read.
    private struct StoredProfile: Decodable {
        struct Proxy: Decodable { var bonDriver: String? }
        struct Tunnel: Decodable { var origin: String? }
        var id: UUID
        var name: String?
        var kind: String?
        var config: Proxy?
        var tunnel: Tunnel?

        var displayName: String {
            if let n = name?.trimmingCharacters(in: .whitespaces), !n.isEmpty { return n }
            if kind == "tunnel", let o = tunnel?.origin, !o.isEmpty { return "BonDriver_\(o)" }
            if let d = config?.bonDriver, !d.isEmpty { return d }
            return "サーバー \(id.uuidString.prefix(8))"
        }
    }

    public func servers() -> [Server] {
        guard let data = defaults.data(forKey: "profiles"),
              let list = try? JSONDecoder().decode([StoredProfile].self, from: data) else { return [] }
        return list.map { Server(id: $0.id, name: $0.displayName) }
    }

    public var currentServerID: UUID? {
        defaults.string(forKey: "currentProfile").flatMap(UUID.init(uuidString:))
    }

    /// The last full grab, by this Mac or (shared through iCloud) another device.
    public func lastGrab(for server: UUID) -> Date? {
        ["epgLastGrab.", "epgSharedLastGrab."].compactMap { defaults.object(forKey: $0 + server.uuidString) as? Date }.max()
    }

    // MARK: Channels

    /// One service of a scanned channel, as in the app's channel list.
    public struct Channel {
        public var channel: ScannedChannel
        public var service: ScannedService
        public var hidden: Bool

        /// Same as the app's entry ID: "<space>-<channel>-<service id>".
        public var id: String { "\(channel.id)-\(service.serviceID)" }
        public var name: String { service.displayName }
        public var number: Int? { channel.threeDigitNumber(for: service) }
        public var numberText: String? { number.map { String(format: "%03d", $0) } }

        public var network: String {
            switch channel.originalNetworkID {
            case 4?: return "BS"
            case 6?, 7?: return "CS"
            case let onid? where onid >= 0x7880: return "地デジ"
            default: return channel.spaceName
            }
        }
    }

    /// Viewable services of the last channel scan, in the user's order.
    public func channels(for server: UUID, includeHidden: Bool = false) -> [Channel] {
        guard let data = defaults.data(forKey: "scan.\(server)"),
              let scanned = try? JSONDecoder().decode([ScannedChannel].self, from: data) else { return [] }
        let hidden = Set(defaults.stringArray(forKey: "hiddenChannels.\(server)") ?? [])
        let order = defaults.stringArray(forKey: "channelOrder.\(server)") ?? []
        let all = scanned.flatMap { ch in
            ch.services.filter(\.isViewable).map { Channel(channel: ch, service: $0, hidden: false) }
        }
        return ChannelListOrder.sorted(all, order: order, id: \.id)
            .map { var c = $0; c.hidden = hidden.contains(c.id); return c }
            .filter { includeHidden || !$0.hidden }
    }

    // MARK: Guide

    public func epgURL(for server: UUID) -> URL {
        epgDirectory.appendingPathComponent("\(server.uuidString).json")
    }

    public func guideFileDate(for server: UUID) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: epgURL(for: server).path))?[.modificationDate] as? Date
    }

    /// The saved guide, re-read when the file changed (the app saves it every few minutes).
    public func store(for server: UUID) throws(GuideError) -> EPGStore {
        let modified = guideFileDate(for: server)
        if let c = cache[server], c.modified == modified { return try c.store.get() }
        let result: Result<EPGStore, GuideError>
        if modified == nil {
            result = .failure(.noGuide)
        } else {
            do {
                let data = try Data(contentsOf: epgURL(for: server))
                result = .success(try JSONDecoder().decode(EPGStore.self, from: data))
            } catch is EPGStore.StaleData {
                result = .failure(.staleGuide)
            } catch {
                result = .failure(.unreadable(String(describing: error)))
            }
        }
        cache[server] = (modified, result)
        return try result.get()
    }
}

public enum GuideError: Error, Equatable, CustomStringConvertible {
    case noGuide
    case staleGuide
    case unreadable(String)

    public var description: String {
        switch self {
        case .noGuide:
            return "番組表のデータがありません。BonView でこのサーバーに接続し、番組表を取得してください"
        case .staleGuide:
            return "保存されている番組表は古い形式です。BonView でこのサーバーに接続すると取得し直されます"
        case .unreadable(let e):
            return "番組表のファイルを読めませんでした: \(e)"
        }
    }
}
