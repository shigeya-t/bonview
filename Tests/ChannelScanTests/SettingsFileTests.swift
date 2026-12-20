import BonDriver
@testable import ChannelScan
import Foundation
import Testing

/// The settings file the Android app writes (「設定を書き出す…」, `android/…/SettingsBackup.kt`) is meant
/// to be read by the Apple apps too: everything in it must decode with their types. `Profile` mirrors
/// how `Shared/ServerProfile.swift` decodes a `ServerProfile` (that type lives in the app target).
@Suite struct SettingsFileTests {
    struct Profile: Decodable {
        enum Kind: String, Decodable { case proxy, tunnel }
        var id: UUID
        var name: String
        var kind: Kind
        var config: ProxyConfig?
        var tunnel: TunnelConfig?
        var data: ProfileData

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(UUID.self, forKey: .id)
            name = try c.decode(String.self, forKey: .name)
            kind = try c.decodeIfPresent(Kind.self, forKey: .kind) ?? .proxy
            config = try c.decodeIfPresent(ProxyConfig.self, forKey: .config)
            tunnel = try c.decodeIfPresent(TunnelConfig.self, forKey: .tunnel)
            data = try c.decode(ProfileData.self, forKey: .data)
        }

        private enum CodingKeys: String, CodingKey { case id, name, kind, config, tunnel, data }
    }

    struct ProfileData: Decodable {
        var scan: [ScannedChannel]
        var channelOrder: [String]
        var hiddenChannels: [String]
        var knownChannels: [String]
        var lastChannel: String?
        var lastServices: [String: Int]
    }

    struct File: Decodable {
        var format: String
        var version: Int
        var profiles: [Profile]
        var currentProfile: UUID?
        var preferences: [String: Preference]
    }

    enum Preference: Decodable, Equatable {
        case bool(Bool), number(Double), string(String)
        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let b = try? c.decode(Bool.self) { self = .bool(b) }
            else if let d = try? c.decode(Double.self) { self = .number(d) }
            else { self = .string(try c.decode(String.self)) }
        }
    }

    /// As SettingsBackup.kt writes it (lower-case UUIDs; scan entries as the native code encodes them).
    static let android = """
    {
      "format": "BonViewSettings",
      "version": 1,
      "profiles": [
        {
          "id": "11111111-1111-1111-1111-11111111111a",
          "name": "テスト",
          "kind": "proxy",
          "config": {"address": "192.168.0.10", "port": 1192, "bonDriver": "BonDriver_Mock.dll",
                     "channelLock": 0, "connectTimeout": 5, "requestB25": true},
          "data": {
            "scan": [{"channel": 0, "space": 0, "transportStreamID": 32736, "spaceName": "Mock",
                      "originalNetworkID": 32736, "channelName": "a", "remoteControlKeyID": 1,
                      "services": [{"serviceID": 1024, "name": "デモテレビ", "isOneSeg": false, "serviceType": 1}]}],
            "channelOrder": ["0-1-1032", "0-0-1024"],
            "hiddenChannels": ["0-0-1024"],
            "knownChannels": ["0-0-1024", "0-1-1032"],
            "lastChannel": "0-0",
            "lastServices": {"0-0": 1024}
          }
        },
        {
          "id": "22222222-2222-2222-2222-22222222222b",
          "name": "",
          "kind": "tunnel",
          "tunnel": {"address": "192.168.0.11", "port": 1193, "origin": "PT-T", "connectTimeout": 5, "sendRecvTimeout": 7},
          "data": {"scan": [], "channelOrder": [], "hiddenChannels": [], "knownChannels": [], "lastServices": {}}
        }
      ],
      "currentProfile": "11111111-1111-1111-1111-11111111111a",
      "preferences": {"showCaptions": true, "captionStyle": "broadcast", "backgroundPlayback": true,
                      "deinterlaceMode": "fieldRate", "volume": 1, "epgAutoGrab": false}
    }
    """

    @Test func androidFileDecodesWithAppleTypes() throws {
        let file = try JSONDecoder().decode(File.self, from: Data(Self.android.utf8))
        #expect(file.format == "BonViewSettings" && file.version == 1)
        #expect(file.currentProfile == UUID(uuidString: "11111111-1111-1111-1111-11111111111A"))

        let proxy = file.profiles[0]
        #expect(proxy.kind == .proxy && proxy.name == "テスト")
        #expect(proxy.config?.address == "192.168.0.10" && proxy.config?.port == 1192)
        #expect(proxy.config?.bonDriver == "BonDriver_Mock.dll" && proxy.config?.requestB25 == true)
        #expect(proxy.config?.useMagicPacket == false)  // not in Android's file: the Apple default
        #expect(proxy.data.scan.first?.services.first?.name == "デモテレビ")
        #expect(proxy.data.scan.first?.remoteControlKeyID == 1)
        #expect(proxy.data.channelOrder == ["0-1-1032", "0-0-1024"])
        #expect(proxy.data.hiddenChannels == ["0-0-1024"])
        // Preferences.lastChannel reads exactly "<space>-<ch>".
        #expect(proxy.data.lastChannel?.split(separator: "-").compactMap { UInt32($0) }.count == 2)
        #expect(proxy.data.lastServices == ["0-0": 1024])

        let tunnel = file.profiles[1]
        #expect(tunnel.kind == .tunnel && tunnel.config == nil)
        #expect(tunnel.tunnel?.origin == "PT-T" && tunnel.tunnel?.sendRecvTimeout == 7)

        // The raw values the Apple apps store (CaptionStyle, DeinterlaceMode).
        #expect(file.preferences["captionStyle"] == .string("broadcast"))
        #expect(file.preferences["deinterlaceMode"] == .string("fieldRate"))
        #expect(file.preferences["volume"] == .number(1))
    }

    /// The other way: a profile as the Apple apps encode it (upper-case UUID, both configs, Wake on LAN
    /// fields) has everything SettingsBackup.kt reads, under the same names.
    @Test func appleProfileHasWhatAndroidReads() throws {
        var config = ProxyConfig()
        config.address = "192.168.0.10"
        config.bonDriver = "BonDriver_Mock.dll"
        let encoded = try JSONEncoder().encode(config)
        let o = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        for key in ["address", "port", "bonDriver", "channelLock", "connectTimeout", "requestB25"] {
            #expect(o[key] != nil, "ProxyConfig lacks \(key)")
        }
        let t = try #require(JSONSerialization.jsonObject(with: try JSONEncoder().encode(TunnelConfig())) as? [String: Any])
        for key in ["address", "port", "origin", "connectTimeout", "sendRecvTimeout"] {
            #expect(t[key] != nil, "TunnelConfig lacks \(key)")
        }
        let scan = ScannedChannel(space: 0, channel: 0, channelName: "a", spaceName: "Mock", transportStreamID: 1,
                                  originalNetworkID: 2, services: [ScannedService(serviceID: 3, name: "S", serviceType: 1, isOneSeg: false)])
        let s = try #require(JSONSerialization.jsonObject(with: try JSONEncoder().encode(scan)) as? [String: Any])
        for key in ["space", "channel", "channelName", "spaceName", "transportStreamID", "services"] {
            #expect(s[key] != nil, "ScannedChannel lacks \(key)")
        }
    }
}
