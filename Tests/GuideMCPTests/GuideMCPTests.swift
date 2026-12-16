import ChannelScan
import Foundation
@testable import GuideMCP
import Testing
import TSCore

/// A saved app state: one server with a terrestrial channel (main service + same-name sub-channel,
/// hidden) and a BS channel, and a guide file around 2026-12-02 12:00 JST.
private final class Fixture {
    let domain = "test.bonview-mcp.\(UUID().uuidString)"
    let defaults: UserDefaults
    let dir: URL
    let server = UUID()
    static let now = ISO8601DateFormatter().date(from: "2026-12-02T12:00:00+09:00")!
    let tools: GuideTools

    static let terrestrial = ScannedChannel(
        space: 0, channel: 0, channelName: "13ch", spaceName: "UHF", transportStreamID: 0x7FE8, originalNetworkID: 0x7FE8,
        remoteControlKeyID: 1, services: [ScannedService(serviceID: 1024, name: "テスト総合", serviceType: 1, isOneSeg: false),
                                          ScannedService(serviceID: 1025, name: "テスト総合", serviceType: 1, isOneSeg: false),
                                          ScannedService(serviceID: 1432, name: "ワンセグ", serviceType: 1, isOneSeg: true)])
    static let bs = ScannedChannel(
        space: 1, channel: 0, channelName: "BS01/TS0", spaceName: "BS", transportStreamID: 0x4010, originalNetworkID: 4,
        services: [ScannedService(serviceID: 101, name: "ＢＳテスト", serviceType: 1, isOneSeg: false)])

    init(writeGuide: Bool = true) throws {
        defaults = UserDefaults(suiteName: domain)!
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(domain)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let profiles = #"[{"id":"\#(server.uuidString)","name":"地デジ (テスト)","kind":"proxy","config":{"address":"192.168.0.10","port":1192,"bonDriver":"BonDriver_X.dll"}}]"#
        defaults.set(Data(profiles.utf8), forKey: "profiles")
        defaults.set(server.uuidString, forKey: "currentProfile")
        defaults.set(try JSONEncoder().encode([Self.terrestrial, Self.bs]), forKey: "scan.\(server)")
        defaults.set(["0-0-1025"], forKey: "hiddenChannels.\(server)")
        defaults.set(["1-0-101"], forKey: "channelOrder.\(server)") // BS first

        if writeGuide {
            var store = EPGStore()
            let t = Self.now
            let k1 = EPGServiceKey(originalNetworkID: 0x7FE8, transportStreamID: 0x7FE8, serviceID: 1024)
            let k2 = EPGServiceKey(originalNetworkID: 4, transportStreamID: 0x4010, serviceID: 101)
            store.insert(EventInfo(serviceID: 1024, eventID: 1, start: t.addingTimeInterval(-1800), duration: 3600,
                                   title: "お昼のニュース", text: "今日の出来事", genre: 0), for: k1)
            var drama = EventInfo(serviceID: 1024, eventID: 2, start: t.addingTimeInterval(1800), duration: 3600,
                                  title: "連続ドラマ　第１話", text: "あらすじ", extended: [ExtendedEventItem(heading: "出演者", text: "山田太郎")], genre: 3)
            drama.audioComponents = [AudioComponent(componentTag: 0x10, componentType: 0x03, isMainComponent: true, languages: ["jpn"])]
            store.insert(drama, for: k1)
            store.insert(EventInfo(serviceID: 101, eventID: 7, start: t.addingTimeInterval(-3600), duration: 7200,
                                   title: "名作映画", text: " 　", genre: 6), for: k2)
            store.insert(EventInfo(serviceID: 101, eventID: 8, start: t.addingTimeInterval(24 * 3600), duration: 3600,
                                   title: "ドラマ再放送", text: "山田太郎 主演", genre: 3), for: k2)
            try JSONEncoder().encode(store).write(to: dir.appendingPathComponent("\(server.uuidString).json"))
        }
        tools = GuideTools(library: GuideLibrary(defaults: defaults, epgDirectory: dir), now: { Self.now })
    }

    deinit {
        defaults.removePersistentDomain(forName: domain)
        try? FileManager.default.removeItem(at: dir)
    }
}

private func titles(_ list: Any?) -> [String] {
    (list as? [[String: Any]] ?? []).compactMap { $0["title"] as? String }
}

@Suite struct GuideMCPTests {
    @Test func listsServersWithoutAddresses() throws {
        let f = try Fixture()
        let r = f.tools.listServers()
        let servers = r["servers"] as! [[String: Any]]
        #expect(servers.count == 1)
        #expect(servers[0]["name"] as? String == "地デジ (テスト)")
        #expect(servers[0]["current"] as? Bool == true)
        #expect(servers[0]["channels"] as? Int == 2)
        #expect((servers[0]["guide"] as? [String: Any])?["events"] as? Int == 4)
        #expect(r["now"] as? String == "2026-12-02T12:00:00+09:00")
        let json = String(decoding: try JSONSerialization.data(withJSONObject: r), as: UTF8.self)
        #expect(!json.contains("192.168"))
    }

    @Test func lastGrabIncludesOtherDevices() throws {
        let f = try Fixture()
        #expect(f.tools.library.lastGrab(for: f.server) == nil)
        let own = Fixture.now.addingTimeInterval(-7 * 86400)
        f.defaults.set(own, forKey: "epgLastGrab.\(f.server)")
        #expect(f.tools.library.lastGrab(for: f.server) == own)
        // Another device grabbed it later (shared through iCloud): the newer one counts.
        let shared = Fixture.now.addingTimeInterval(-3600)
        f.defaults.set(shared, forKey: "epgSharedLastGrab.\(f.server)")
        #expect(f.tools.library.lastGrab(for: f.server) == shared)
        f.defaults.set(own.addingTimeInterval(-60), forKey: "epgSharedLastGrab.\(f.server)")
        #expect(f.tools.library.lastGrab(for: f.server) == own)
    }

    @Test func channelsFollowUserOrderAndHideSubChannels() throws {
        let f = try Fixture()
        let visible = try f.tools.listChannels([:])["channels"] as! [[String: Any]]
        #expect(visible.map { $0["id"] as! String } == ["1-0-101", "0-0-1024"])
        #expect(visible.map { $0["number"] as? String } == ["101", "011"])
        #expect(visible.map { $0["network"] as? String } == ["BS", "地デジ"])
        #expect((visible[1]["now"] as? [String: Any])?["title"] as? String == "お昼のニュース")
        let all = try f.tools.listChannels(["include_hidden": true])["channels"] as! [[String: Any]]
        #expect(all.count == 3)
        #expect(all.last?["hidden"] as? Bool == true)
    }

    @Test func whatsOnGivesCurrentAndNext() throws {
        let f = try Fixture()
        let list = try f.tools.whatsOn([:])["channels"] as! [[String: Any]]
        let terr = list.first { $0["id"] as? String == "0-0-1024" }!
        #expect((terr["now"] as? [String: Any])?["title"] as? String == "お昼のニュース")
        #expect((terr["now"] as? [String: Any])?["genre"] as? String == "ニュース/報道")
        #expect((terr["next"] as? [String: Any])?["start"] as? String == "2026-12-02T12:30:00+09:00")
        let bs = list.first { $0["id"] as? String == "1-0-101" }!
        #expect((bs["now"] as? [String: Any])?["title"] as? String == "名作映画")
        #expect((bs["now"] as? [String: Any])?["description"] == nil) // blank text is left out
        let later = try f.tools.whatsOn(["at": "2026-12-03T12:30"])["channels"] as! [[String: Any]]
        #expect((later[0]["now"] as? [String: Any])?["title"] as? String == "ドラマ再放送")
    }

    @Test func scheduleByChannelAndBroadcastDay() throws {
        let f = try Fixture()
        for query in ["011", "テスト総合", "ﾃｽﾄ総合", "地デジ11", "0-0-1024"] {
            let r = try f.tools.schedule(["channel": query])
            let ch = (r["channels"] as! [[String: Any]])[0]
            #expect(ch["id"] as? String == "0-0-1024", "\(query)")
            #expect(titles(ch["events"]) == ["お昼のニュース", "連続ドラマ　第１話"])
        }
        let day = try f.tools.schedule(["channel": "BS101", "date": "tomorrow"])
        #expect(day["from"] as? String == "2026-12-03T04:00:00+09:00")
        #expect(titles((day["channels"] as! [[String: Any]])[0]["events"]) == ["ドラマ再放送"])
        // All channels: three hours by default, no descriptions.
        let all = try f.tools.schedule([:])
        #expect(all["to"] as? String == "2026-12-02T15:00:00+09:00")
        let first = ((all["channels"] as! [[String: Any]])[1]["events"] as! [[String: Any]])[0]
        #expect(first["description"] == nil)
        let empty = try f.tools.schedule(["date": "2026-12-20"])
        #expect(empty["note"] != nil)
    }

    @Test func searchMatchesTitleDescriptionAndDetails() throws {
        let f = try Fixture()
        let r = try f.tools.search(["query": "山田太郎"])
        #expect(r["count"] as? Int == 2)
        #expect(titles(r["results"]) == ["連続ドラマ　第１話", "ドラマ再放送"])
        #expect(titles(try f.tools.search(["query": "山田太郎", "title_only": true])["results"]).isEmpty)
        #expect(titles(try f.tools.search(["query": "第1話 ドラマ"])["results"]) == ["連続ドラマ　第１話"]) // NFKC, AND
        #expect(titles(try f.tools.search(["genre": "映画"])["results"]) == ["名作映画"])
        #expect(titles(try f.tools.search(["genre": "ドラマ", "channel": "BS101"])["results"]) == ["ドラマ再放送"])
        #expect(try f.tools.search(["query": "ドラマ", "limit": 1])["truncated"] as? Bool == true)
        #expect(throws: ToolError.self) { try f.tools.search([:]) }
    }

    @Test func programDetails() throws {
        let f = try Fixture()
        let p = try f.tools.program(["channel": "011", "event_id": 2])
        #expect(p["title"] as? String == "連続ドラマ　第１話")
        #expect(p["minutes"] as? Int == 60)
        #expect((p["details"] as? [[String: Any]])?.first?["text"] as? String == "山田太郎")
        #expect((p["audio"] as? [[String: Any]])?.first?["type"] as? String == "ステレオ")
        #expect(throws: ToolError.self) { try f.tools.program(["channel": "011", "event_id": 99]) }
        // Numbers Int cannot hold are refused, not a crash.
        for bad: Any in [Double.nan, Double.infinity, 1e30, "nan", "-inf", "1e300"] {
            #expect(throws: ToolError.self) { try f.tools.program(["channel": "011", "event_id": bad]) }
            #expect(try f.tools.search(["query": "ドラマ", "limit": bad])["count"] as? Int == 2)
        }
    }

    @Test func errorsAreExplained() throws {
        let f = try Fixture(writeGuide: false)
        #expect(throws: GuideError.noGuide) { try f.tools.whatsOn([:]) }
        #expect(throws: ToolError.self) { try f.tools.schedule(["channel": "999"]) }
        #expect(throws: ToolError.self) { try f.tools.schedule(["channel": "NHK"]) }
        #expect(throws: ToolError.self) { try f.tools.schedule(["server": "存在しない"]) }
        #expect(throws: ToolError.self) { try f.tools.whatsOn(["at": "明日の夜"]) }
    }

    @Test func mcpProtocol() throws {
        let f = try Fixture()
        let server = MCPServer(tools: f.tools, version: "test")
        func call(_ json: String) throws -> [String: Any] {
            let line = try #require(server.handle(line: json))
            return try JSONSerialization.jsonObject(with: Data(line.utf8)) as! [String: Any]
        }
        let initialize = try call(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"t","version":"1"}}}"#)
        let info = initialize["result"] as! [String: Any]
        #expect(info["protocolVersion"] as? String == "2025-06-18")
        #expect(server.handle(line: #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#) == nil)

        let list = try call(#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#)
        let names = ((list["result"] as! [String: Any])["tools"] as! [[String: Any]]).map { $0["name"] as! String }
        #expect(names == GuideTools.names)

        let ok = try call(#"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"whats_on","arguments":{}}}"#)
        let okResult = ok["result"] as! [String: Any]
        #expect(okResult["isError"] as? Bool == false)
        let text = ((okResult["content"] as! [[String: Any]])[0]["text"] as! String)
        #expect(text.contains("お昼のニュース"))

        let bad = try call(#"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"get_schedule","arguments":{"channel":"999"}}}"#)
        #expect((bad["result"] as! [String: Any])["isError"] as? Bool == true)

        let unknown = try call(#"{"jsonrpc":"2.0","id":"x","method":"nope"}"#)
        #expect((unknown["error"] as! [String: Any])["code"] as? Int == -32601)
        #expect(unknown["id"] as? String == "x")
        let garbage = try call("{oops")
        #expect((garbage["error"] as! [String: Any])["code"] as? Int == -32700)
    }
}

@Suite struct MCPInputLimitTests {
    @Test func batchesAndLinesAreBounded() throws {
        let f = try Fixture()
        let server = MCPServer(tools: f.tools, version: "test")
        let ping = #"{"jsonrpc":"2.0","id":1,"method":"ping"}"#
        let ok = try #require(server.handle(line: "[" + Array(repeating: ping, count: MCPServer.maxBatch).joined(separator: ",") + "]"))
        #expect((try JSONSerialization.jsonObject(with: Data(ok.utf8)) as? [Any])?.count == MCPServer.maxBatch)
        let tooMany = try #require(server.handle(line: "[" + Array(repeating: ping, count: MCPServer.maxBatch + 1).joined(separator: ",") + "]"))
        #expect(tooMany.contains("-32600"))
        let long = try #require(server.handle(line: String(repeating: " ", count: MCPServer.maxLineLength + 1)))
        #expect(long.contains("too large"))
    }

    @Test func lineReaderSkipsOverlongLines() throws {
        let pipe = Pipe()
        let writer = pipe.fileHandleForWriting
        let input = "short\r\n" + String(repeating: "x", count: 300_000) + "\nafter\n" + String(repeating: "y", count: 50) + "\nlast"
        Thread.detachNewThread {
            try? writer.write(contentsOf: Data(input.utf8))
            try? writer.close()
        }
        let reader = LineReader(fd: pipe.fileHandleForReading.fileDescriptor, maxLength: 100)
        var lines: [String?] = []
        while let line = reader.next() { lines.append(line) }
        #expect(lines == ["short", nil, "after", String(repeating: "y", count: 50), "last"])
    }
}
