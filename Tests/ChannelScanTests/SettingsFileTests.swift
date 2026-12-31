import BonDriver
@testable import ChannelScan
import Foundation
import Testing

/// The settings file all the apps write and read (`SettingsFile`; on Android `android/…/SettingsBackup.kt`).
@Suite struct SettingsFileTests {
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

    private func parse(_ json: String) throws -> SettingsFile {
        try #require(try SettingsFile.parse(Data(json.utf8)))
    }

    @Test func readsAndroidFile() throws {
        let file = try parse(Self.android)
        #expect(file.currentProfile == UUID(uuidString: "11111111-1111-1111-1111-11111111111A"))
        #expect(file.profiles.count == 2)

        let proxy = file.profiles[0]
        #expect(proxy.kind == .proxy && proxy.name == "テスト")
        #expect(proxy.config == ProxyConfig(address: "192.168.0.10", port: 1192, bonDriver: "BonDriver_Mock.dll"))
        #expect(proxy.data.scan.first?.services.first?.name == "デモテレビ")
        #expect(proxy.data.scan.first?.remoteControlKeyID == 1)
        #expect(proxy.data.channelOrder == ["0-1-1032", "0-0-1024"])
        #expect(proxy.data.hiddenChannels == ["0-0-1024"])
        #expect(proxy.data.knownChannels == ["0-0-1024", "0-1-1032"])
        #expect(proxy.data.lastChannel == "0-0")
        #expect(proxy.data.lastServices == ["0-0": 1024])

        let tunnel = file.profiles[1]
        #expect(tunnel.kind == .tunnel && tunnel.config == nil)
        #expect(tunnel.tunnel == TunnelConfig(address: "192.168.0.11", port: 1193, origin: "PT-T", connectTimeout: 5, sendRecvTimeout: 7))
        #expect(tunnel.data == SettingsFile.ProfileData())

        // The raw values the Apple apps store (CaptionStyle, DeinterlaceMode).
        var p = SettingsFile.Preferences()
        p.showCaptions = true
        p.captionStyle = "broadcast"
        p.backgroundPlayback = true
        p.deinterlaceMode = "fieldRate"
        p.volume = 1
        p.epgAutoGrab = false
        #expect(file.preferences == p)
    }

    /// Android has no Wake on LAN: importing its file keeps what the server here has.
    @Test func androidFileKeepsAppleOnlySettings() throws {
        let old = ProxyConfig(address: "192.168.0.99", useMagicPacket: true, magicPacketAddress: "192.168.0.255",
                              magicPacketPort: 9, macAddress: [1, 2, 3, 4, 5, 6], tsPacketBufSize: 300_000)
        let file = try parse(Self.android)
        let new = file.profiles[0].config(replacing: old)
        #expect(new.address == "192.168.0.10" && new.bonDriver == "BonDriver_Mock.dll")
        #expect(new.useMagicPacket && new.macAddress == [1, 2, 3, 4, 5, 6])
        #expect(new.magicPacketAddress == "192.168.0.255" && new.magicPacketPort == 9 && new.tsPacketBufSize == 300_000)
        // The settings of the other kind of server, which Android leaves out.
        #expect(file.profiles[1].config(replacing: old) == old)
        #expect(file.profiles[0].tunnel(replacing: nil) == TunnelConfig())

        // An Apple file does say it: off there means off here.
        let apple = SettingsFile(profiles: [.init(id: UUID(), name: "", kind: .proxy, config: ProxyConfig(address: "192.168.0.10"),
                                                  tunnel: nil, data: .init())],
                                 currentProfile: nil, preferences: .init())
        let read = try #require(try SettingsFile.parse(try apple.encoded()))
        #expect(!read.profiles[0].config(replacing: old).useMagicPacket)
    }

    static func appleFile() -> SettingsFile {
        var data = SettingsFile.ProfileData()
        data.scan = [ScannedChannel(space: 0, channel: 3, channelName: "a", spaceName: "地デジ", transportStreamID: 1, originalNetworkID: 2,
                                    services: [ScannedService(serviceID: 3, name: "S/1", serviceType: 1, isOneSeg: false)])]
        data.channelOrder = ["0-3-3"]
        data.hiddenChannels = ["0-3-4"]
        data.knownChannels = ["0-3-3", "0-3-4"]
        data.lastChannel = "0-3"
        data.lastServices = ["0-3": 3]
        var prefs = SettingsFile.Preferences()
        prefs.showCaptions = false
        prefs.captionStyle = "simple"
        prefs.volume = 0.25
        prefs.hardwareDecoding = false
        prefs.screenshotFormat = "jpeg"
        let id = UUID()
        return SettingsFile(profiles: [
            .init(id: id, name: "テスト", kind: .proxy,
                  config: ProxyConfig(address: "192.168.0.10", bonDriver: "BonDriver_Mock.dll", channelLock: 255, connectTimeout: 9,
                                      useMagicPacket: true, macAddress: [1, 2, 3, 4, 5, 6], requestB25: false),
                  tunnel: TunnelConfig(), data: data),
            .init(id: UUID(), name: "", kind: .tunnel, config: ProxyConfig(), tunnel: TunnelConfig(address: "192.168.0.11", origin: "PT-T"),
                  data: .init()),
        ], currentProfile: id, preferences: prefs)
    }

    @Test func roundTrip() throws {
        let file = Self.appleFile()
        let read = try #require(try SettingsFile.parse(try file.encoded()))
        #expect(read.currentProfile == file.currentProfile && read.preferences == file.preferences)
        #expect(read.profiles.count == file.profiles.count)
        for (a, b) in zip(read.profiles, file.profiles) {
            #expect(a.id == b.id && a.name == b.name && a.kind == b.kind)
            #expect(a.config == b.config && a.tunnel == b.tunnel && a.data == b.data)
        }
    }

    /// What the Apple apps write has everything SettingsBackup.kt reads, under the same names and types.
    @Test func appleFileHasWhatAndroidReads() throws {
        let o = try #require(JSONSerialization.jsonObject(with: try Self.appleFile().encoded()) as? [String: Any])
        #expect(o["format"] as? String == "BonViewSettings" && o["version"] as? Int == 1)
        let profiles = try #require(o["profiles"] as? [[String: Any]])
        #expect(o["currentProfile"] as? String == profiles[0]["id"] as? String)

        #expect(profiles[0]["kind"] as? String == "proxy" && profiles[0]["name"] as? String == "テスト")
        let c = try #require(profiles[0]["config"] as? [String: Any])
        #expect(c["address"] as? String == "192.168.0.10" && c["port"] as? Int == 1192)
        #expect(c["bonDriver"] as? String == "BonDriver_Mock.dll" && c["channelLock"] as? Int == 255)
        #expect(c["connectTimeout"] as? Int == 9 && c["requestB25"] as? Bool == false)

        #expect(profiles[1]["kind"] as? String == "tunnel")
        let t = try #require(profiles[1]["tunnel"] as? [String: Any])
        #expect(t["address"] as? String == "192.168.0.11" && t["port"] as? Int == 1193 && t["origin"] as? String == "PT-T")
        #expect(t["connectTimeout"] as? Int == 5 && t["sendRecvTimeout"] as? Int == 5)

        let d = try #require(profiles[0]["data"] as? [String: Any])
        #expect(d["channelOrder"] as? [String] == ["0-3-3"] && d["hiddenChannels"] as? [String] == ["0-3-4"])
        #expect(d["knownChannels"] as? [String] == ["0-3-3", "0-3-4"])
        #expect(d["lastChannel"] as? String == "0-3" && d["lastServices"] as? [String: Int] == ["0-3": 3])
        // Channels.kt `ScannedChannel.parse`
        let s = try #require((d["scan"] as? [[String: Any]])?.first)
        #expect(s["space"] as? Int == 0 && s["channel"] as? Int == 3 && s["transportStreamID"] as? Int == 1)
        #expect(s["channelName"] as? String == "a" && s["spaceName"] as? String == "地デジ" && s["originalNetworkID"] as? Int == 2)
        let service = try #require((s["services"] as? [[String: Any]])?.first)
        #expect(service["serviceID"] as? Int == 3 && service["name"] as? String == "S/1")
        #expect(service["serviceType"] as? Int == 1 && service["isOneSeg"] as? Bool == false)

        let p = try #require(o["preferences"] as? [String: Any])
        #expect(p["showCaptions"] as? Bool == false && p["captionStyle"] as? String == "simple" && p["volume"] as? Double == 0.25)
        #expect(p["backgroundPlayback"] == nil)  // not a setting of the app that wrote it: left alone by the reader
    }

    @Test func dropsMalformedValues() throws {
        let file = try parse("""
        \u{FEFF}
        {"format": "BonViewSettings", "version": 1, "future": {"x": 1}, "currentProfile": 5,
         "profiles": [
           {"id": "not a UUID", "kind": "proxy", "config": {"address": "192.168.0.10"}},
           {"id": "11111111-1111-1111-1111-111111111111", "kind": "proxy", "config": {"address": " "}},
           {"id": "11111111-1111-1111-1111-111111111111", "kind": "tunnel", "config": {"address": "192.168.0.10"}},
           7,
           {"id": "22222222-2222-2222-2222-22222222222b", "config":
              {"address": "192.168.0.10", "port": 70000, "channelLock": 999, "connectTimeout": 0, "macAddress": [1, 2]},
            "data": {"scan": [{"space": -1}, {"space": 1, "channel": 2, "channelName": "", "spaceName": "", "transportStreamID": 3, "services": []}],
                     "channelOrder": ["1-2-3", "1-2", "x-2-3", "1--3", 4], "hiddenChannels": "1-2-3",
                     "lastChannel": "1-2-1024", "lastServices": {"1-2": 1024, "1-3": 70000, "1": 5, "1-4": "a"}}},
           {"id": "22222222-2222-2222-2222-22222222222B", "name": "duplicate", "config": {"address": "192.168.0.12"}}
         ],
         "preferences": {"showCaptions": "yes", "volume": 7, "captionStyle": "simple"}}
        """)
        let p = try #require(file.profiles.first)
        #expect(file.profiles.count == 1 && file.currentProfile == nil)
        #expect(p.kind == .proxy && p.name == "")
        #expect(p.config == ProxyConfig(address: "192.168.0.10", port: 1192, channelLock: 255, connectTimeout: 1))
        #expect(p.data.scan.map(\.id) == ["1-2"])
        #expect(p.data.channelOrder == ["1-2-3"] && p.data.hiddenChannels.isEmpty)
        #expect(p.data.lastChannel == "1-2" && p.data.lastServices == ["1-2": 1024])
        #expect(file.preferences.showCaptions == nil && file.preferences.volume == 1 && file.preferences.captionStyle == "simple")
    }

    @Test func otherFiles() throws {
        // An .ini goes on to the .ini reader.
        #expect(try SettingsFile.parse(Data("[OPTION]\nADDRESS=192.168.0.10\n".utf8)) == nil)
        #expect(try SettingsFile.parse(Data()) == nil)
        func error(_ json: String) -> SettingsFile.ReadError? {
            do { _ = try SettingsFile.parse(Data(json.utf8)); return nil } catch { return error as? SettingsFile.ReadError }
        }
        #expect(error(#"{"format": "Other", "version": 1}"#) == .notSettings)
        #expect(error(String(Self.android.prefix(400))) == .notSettings)  // cut off
        #expect(error(#"{"format": "BonViewSettings", "version": 2, "profiles": 1}"#) == .newerVersion)
        #expect(error(#"{"format": "BonViewSettings", "version": 1, "profiles": []}"#) == .noServers)
    }
}
