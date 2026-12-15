import Foundation
import TSCore

/// An error the caller can fix (unknown channel, bad date…): returned to the client as a tool
/// result with `isError`, not as a JSON-RPC error.
public struct ToolError: Error, CustomStringConvertible {
    public var description: String
    public init(_ message: String) { description = message }
}

/// The programme guide tools. Results are JSON objects ([String: Any]); times are ISO 8601 in JST.
public final class GuideTools {
    let library: GuideLibrary
    let now: () -> Date

    public init(library: GuideLibrary, now: @escaping () -> Date = Date.init) {
        self.library = library
        self.now = now
    }

    // MARK: Definitions

    public static let names = ["list_servers", "list_channels", "whats_on", "get_schedule", "search_programs", "get_program"]

    public var definitions: [[String: Any]] {
        let server: [String: Any] = ["type": "string", "description": "サーバー名または ID (list_servers)。省略時は BonView で最後に選んだサーバー"]
        let channel: [String: Any] = ["type": "string", "description": "チャンネル: 3 桁番号 (\"081\", \"BS101\")、局名 (\"NHK総合\")、または list_channels の id"]
        let time: (String) -> [String: Any] = { ["type": "string", "description": $0] }
        let readOnly: [String: Any] = ["readOnlyHint": true, "openWorldHint": false]
        func tool(_ name: String, _ title: String, _ description: String, _ properties: [String: Any], required: [String] = []) -> [String: Any] {
            ["name": name, "title": title, "description": description, "annotations": readOnly,
             "inputSchema": ["type": "object", "properties": properties, "required": required, "additionalProperties": false]]
        }
        return [
            tool("list_servers", "サーバー一覧",
                 "BonView に登録されたサーバー (チューナー) と、保存されている番組表の期間・件数を返す。現在時刻 (JST) も返す。",
                 [:]),
            tool("list_channels", "チャンネル一覧",
                 "チャンネルスキャン結果のチャンネル (サービス) をアプリのチャンネル一覧と同じ順で返す。各チャンネルの放送中の番組も付く。",
                 ["server": server, "include_hidden": ["type": "boolean", "description": "非表示にしたチャンネル (サブチャンネルなど) も含める"]]),
            tool("whats_on", "放送中の番組",
                 "全チャンネルの指定時刻 (省略時は現在) に放送中の番組と次の番組を返す。",
                 ["server": server, "at": time("時刻。ISO 8601 (\"2026-12-02T21:00\"、オフセットなしは JST) または \"now\"")]),
            tool("get_schedule", "番組表",
                 "番組表を返す。channel を指定するとそのチャンネルの番組、省略すると全チャンネル。期間は date (放送日: 04:00〜翌 04:00) か from/to/hours で指定。省略時は channel ありなら今から 24 時間、なしなら 3 時間。",
                 ["server": server, "channel": channel,
                  "date": time("放送日 \"YYYY-MM-DD\"、\"today\" または \"tomorrow\""),
                  "from": time("開始時刻 (ISO 8601、オフセットなしは JST、\"now\" 可)"),
                  "to": time("終了時刻 (ISO 8601)"),
                  "hours": ["type": "number", "description": "from からの時間数 (to の代わり)"],
                  "include_description": ["type": "boolean", "description": "番組概要も含める (既定: channel 指定時 true、全チャンネル時 false)"]]),
            tool("search_programs", "番組検索",
                 "番組名・概要・詳細情報からキーワードで番組を検索する (空白区切りは AND、全角半角・大文字小文字を区別しない)。既定では今以降の全期間。",
                 ["server": server,
                  "query": ["type": "string", "description": "キーワード (省略時は genre / channel だけで絞り込む)"],
                  "genre": ["type": "string", "description": "ジャンル: " + Self.genreNames.joined(separator: "、")],
                  "channel": channel,
                  "from": time("この時刻以降に終わる番組 (既定: 現在)"),
                  "to": time("この時刻より前に始まる番組"),
                  "title_only": ["type": "boolean", "description": "番組名だけを検索する"],
                  "limit": ["type": "integer", "description": "最大件数 (既定 50、最大 500)"]]),
            tool("get_program", "番組詳細",
                 "1 番組の詳細 (概要、出演者などの詳細情報、ジャンル、音声) を返す。event_id は番組表・検索結果のもの。",
                 ["server": server, "channel": channel, "event_id": ["type": "integer", "description": "番組の event_id"]],
                 required: ["channel", "event_id"]),
        ]
    }

    // MARK: Dispatch

    public func call(_ name: String, arguments a: [String: Any]) throws -> [String: Any] {
        switch name {
        case "list_servers": return listServers()
        case "list_channels": return try listChannels(a)
        case "whats_on": return try whatsOn(a)
        case "get_schedule": return try schedule(a)
        case "search_programs": return try search(a)
        case "get_program": return try program(a)
        default: throw ToolError("不明なツールです: \(name)")
        }
    }

    // MARK: Tools

    func listServers() -> [String: Any] {
        let current = library.currentServerID
        let list: [[String: Any]] = library.servers().map { s in
            var o: [String: Any] = ["id": s.id.uuidString, "name": s.name, "current": s.id == current,
                                    "channels": library.channels(for: s.id).count]
            var guide: [String: Any] = [:]
            do {
                let store = try library.store(for: s.id)
                guide["events"] = store.eventCount
                if let r = store.dateRange {
                    guide["from"] = Self.iso(r.lowerBound)
                    guide["to"] = Self.iso(r.upperBound)
                }
            } catch {
                guide["error"] = String(describing: error)
            }
            guide["saved_at"] = library.guideFileDate(for: s.id).map(Self.iso)
            guide["last_full_grab"] = library.lastGrab(for: s.id).map(Self.iso)
            o["guide"] = guide.compactValues()
            return o
        }
        return ["now": Self.iso(now()), "servers": list]
    }

    func listChannels(_ a: [String: Any]) throws -> [String: Any] {
        let server = try resolveServer(a)
        let channels = library.channels(for: server.id, includeHidden: a.bool("include_hidden") ?? false)
        guard !channels.isEmpty else { throw ToolError(noChannels(server)) }
        let store = try? library.store(for: server.id)
        let at = now()
        let list: [[String: Any]] = channels.map { ch in
            var o = channelJSON(ch)
            if ch.hidden { o["hidden"] = true }
            if let store, let ev = event(in: store, ch, at: at) { o["now"] = eventJSON(ev, description: false) }
            return o
        }
        return ["server": server.name, "now": Self.iso(at), "channels": list]
    }

    func whatsOn(_ a: [String: Any]) throws -> [String: Any] {
        let server = try resolveServer(a)
        let at = try a.string("at").map(parseTime) ?? now()
        let channels = library.channels(for: server.id)
        guard !channels.isEmpty else { throw ToolError(noChannels(server)) }
        let store = try library.store(for: server.id)
        let list: [[String: Any]] = channels.map { ch in
            var o = channelJSON(ch)
            guard let key = key(in: store, ch) else { o["note"] = "番組表データなし"; return o }
            let evs = store.events(for: key, from: at, to: at.addingTimeInterval(24 * 3600))
            let current = evs.first { $0.start! <= at }
            if let current { o["now"] = eventJSON(current, description: true) }
            if let next = evs.first(where: { $0.start! > at }) { o["next"] = eventJSON(next, description: false) }
            return o
        }
        return ["server": server.name, "at": Self.iso(at), "channels": list]
    }

    func schedule(_ a: [String: Any]) throws -> [String: Any] {
        let server = try resolveServer(a)
        let channels: [GuideLibrary.Channel]
        if let c = a.string("channel") {
            channels = [try resolveChannel(c, server: server)]
        } else {
            channels = library.channels(for: server.id)
            guard !channels.isEmpty else { throw ToolError(noChannels(server)) }
        }
        let store = try library.store(for: server.id)
        let single = channels.count == 1
        let (from, to) = try window(a, defaultHours: single ? 24 : 3)
        let description = a.bool("include_description") ?? single
        var total = 0
        let list: [[String: Any]] = channels.map { ch in
            var o = channelJSON(ch)
            let evs = key(in: store, ch).map { store.events(for: $0, from: from, to: to) } ?? []
            total += evs.count
            o["events"] = evs.map { eventJSON($0, description: description) }
            return o
        }
        var result: [String: Any] = ["server": server.name, "from": Self.iso(from), "to": Self.iso(to), "channels": list]
        if total == 0, let r = store.dateRange {
            result["note"] = "この期間の番組はありません。番組表のデータは \(Self.iso(r.lowerBound)) 〜 \(Self.iso(r.upperBound)) です"
        }
        return result
    }

    func search(_ a: [String: Any]) throws -> [String: Any] {
        let server = try resolveServer(a)
        let store = try library.store(for: server.id)
        let terms = (a.string("query") ?? "").split(whereSeparator: \.isWhitespace).map { Self.normalize(String($0)) }
        let genre = try a.string("genre").map(parseGenre)
        guard !terms.isEmpty || genre != nil || a.string("channel") != nil else {
            throw ToolError("query、genre、channel のいずれかを指定してください")
        }
        let channels = try a.string("channel").map { [try resolveChannel($0, server: server)] } ?? library.channels(for: server.id)
        let from = try a.string("from").map(parseTime) ?? now()
        let to = try a.string("to").map(parseTime) ?? .distantFuture
        let titleOnly = a.bool("title_only") ?? false
        let limit = min(max(a.int("limit") ?? 50, 1), 500)

        var hits: [(GuideLibrary.Channel, EventInfo)] = []
        for ch in channels {
            guard let key = key(in: store, ch) else { continue }
            for ev in store.events(for: key, from: from, to: to) {
                if let genre, ev.genre != genre { continue }
                if !terms.isEmpty {
                    var text = ev.title
                    if !titleOnly { text += "\n" + ev.text + ev.extended.map { "\n\($0.heading)\n\($0.text)" }.joined() }
                    let haystack = Self.normalize(text)
                    guard terms.allSatisfy(haystack.contains) else { continue }
                }
                hits.append((ch, ev))
            }
        }
        hits.sort { ($0.1.start!, $0.0.number ?? .max) < ($1.1.start!, $1.0.number ?? .max) }
        let results: [[String: Any]] = hits.prefix(limit).map { ch, ev in
            var o = eventJSON(ev, description: true)
            o["channel"] = channelJSON(ch)
            return o
        }
        return ["server": server.name, "count": hits.count, "truncated": hits.count > limit, "results": results]
    }

    func program(_ a: [String: Any]) throws -> [String: Any] {
        let server = try resolveServer(a)
        guard let c = a.string("channel") else { throw ToolError("channel を指定してください") }
        guard let id = a.int("event_id") else { throw ToolError("event_id を指定してください") }
        let ch = try resolveChannel(c, server: server)
        let store = try library.store(for: server.id)
        guard let key = key(in: store, ch),
              let ev = store.events(for: key, from: .distantPast, to: .distantFuture).first(where: { Int($0.eventID) == id }) else {
            throw ToolError("\(ch.name) に event_id \(id) の番組はありません (終了した番組は番組表から消えます)")
        }
        var o = eventJSON(ev, description: true)
        o["channel"] = channelJSON(ch)
        if !ev.extended.isEmpty {
            o["details"] = ev.extended.map { ["heading": $0.heading, "text": $0.text] }
        }
        if !ev.audioComponents.isEmpty {
            o["audio"] = ev.audioComponents.map { c -> [String: Any] in
                let d: [String: Any?] = ["type": Self.audioTypeName(c.componentType),
                                         "languages": c.languages.map(AudioComponent.languageName),
                                         "label": c.text.isEmpty ? nil : c.text]
                return d.compactValues()
            }
        }
        return o
    }

    // MARK: Resolution

    private func resolveServer(_ a: [String: Any]) throws -> GuideLibrary.Server {
        let servers = library.servers()
        guard !servers.isEmpty else { throw ToolError("BonView にサーバーが登録されていません") }
        guard let q = a.string("server") else {
            return servers.first { $0.id == library.currentServerID } ?? servers[0]
        }
        if let id = UUID(uuidString: q), let s = servers.first(where: { $0.id == id }) { return s }
        let n = Self.normalize(q)
        if let s = servers.first(where: { Self.normalize($0.name) == n }) { return s }
        let partial = servers.filter { Self.normalize($0.name).contains(n) }
        if partial.count == 1 { return partial[0] }
        throw ToolError("サーバー「\(q)」が見つかりません。候補: " + servers.map(\.name).joined(separator: "、"))
    }

    func resolveChannel(_ query: String, server: GuideLibrary.Server) throws -> GuideLibrary.Channel {
        let all = library.channels(for: server.id, includeHidden: true)
        guard !all.isEmpty else { throw ToolError(noChannels(server)) }
        if let c = all.first(where: { $0.id == query }) { return c }

        var q = Self.normalize(query).replacingOccurrences(of: " ", with: "")
        var network: String?
        for (prefix, net) in [("bs", "BS"), ("cs", "CS"), ("地デジ", "地デジ"), ("地上", "地デジ")] where q.hasPrefix(prefix) {
            if Int(q.dropFirst(prefix.count)) != nil { network = net; q.removeFirst(prefix.count) }
        }
        let candidates: [GuideLibrary.Channel]
        if let n = Int(q) {
            candidates = all.filter { $0.number == n && (network == nil || $0.network == network) }
        } else {
            let exact = all.filter { Self.normalize($0.name).replacingOccurrences(of: " ", with: "") == q }
            candidates = exact.isEmpty ? all.filter { Self.normalize($0.name).replacingOccurrences(of: " ", with: "").contains(q) } : exact
        }
        // Prefer what the channel list shows; same-name sub-channels are usually hidden.
        let visible = candidates.filter { !$0.hidden }
        let pool = visible.isEmpty ? candidates : visible
        if pool.count == 1 || (!pool.isEmpty && Set(pool.map(\.name)).count == 1) { return pool[0] }
        if pool.isEmpty { throw ToolError("チャンネル「\(query)」が見つかりません。list_channels で確認してください") }
        let names = pool.prefix(20).map { c in [c.network, c.numberText, c.name, "(id \(c.id))"].compactMap { $0 }.joined(separator: " ") }
        throw ToolError("チャンネル「\(query)」に複数が該当します。id で指定してください: " + names.joined(separator: "、"))
    }

    private func key(in store: EPGStore, _ ch: GuideLibrary.Channel) -> EPGServiceKey? {
        store.key(originalNetworkID: ch.channel.originalNetworkID, transportStreamID: ch.channel.transportStreamID,
                  serviceID: ch.service.serviceID)
    }

    private func event(in store: EPGStore, _ ch: GuideLibrary.Channel, at date: Date) -> EventInfo? {
        key(in: store, ch).flatMap { store.event(for: $0, at: date) }
    }

    private func noChannels(_ s: GuideLibrary.Server) -> String {
        "「\(s.name)」のチャンネルスキャン結果がありません。BonView でチャンネルスキャンを行ってください"
    }

    // MARK: Time

    static let tokyo = TimeZone(identifier: "Asia/Tokyo")!

    private static let isoFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = tokyo
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ssxxx"
        return f
    }()

    static func iso(_ d: Date) -> String { isoFormatter.string(from: d) }

    private static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = tokyo
        return c
    }

    /// ISO 8601 with or without seconds / offset ("T" or a space); no offset means JST. Also "now".
    func parseTime(_ s: String) throws -> Date {
        let t = s.trimmingCharacters(in: .whitespaces)
        if t.lowercased() == "now" { return now() }
        let iso = ISO8601DateFormatter()
        for opts: ISO8601DateFormatter.Options in [[.withInternetDateTime], [.withInternetDateTime, .withFractionalSeconds]] {
            iso.formatOptions = opts
            if let d = iso.date(from: t) { return d }
        }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = Self.tokyo
        for format in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy-MM-dd"] {
            f.dateFormat = format
            if let d = f.date(from: t) { return d }
        }
        throw ToolError("時刻「\(s)」を解釈できません (例: \"2026-12-02T21:00\")")
    }

    /// 04:00 JST of a broadcast day ("YYYY-MM-DD", "today", "tomorrow").
    func broadcastDayStart(_ s: String) throws -> Date {
        let cal = Self.calendar
        let day: Date
        switch s.lowercased() {
        case "today", "今日", "tomorrow", "明日":
            // Before 04:00 still belongs to the previous broadcast day.
            let today = cal.startOfDay(for: now().addingTimeInterval(-4 * 3600))
            day = ["tomorrow", "明日"].contains(s.lowercased()) ? cal.date(byAdding: .day, value: 1, to: today)! : today
        default:
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.calendar = cal
            f.timeZone = Self.tokyo
            f.dateFormat = "yyyy-MM-dd"
            guard let d = f.date(from: s.trimmingCharacters(in: .whitespaces)) else {
                throw ToolError("date「\(s)」を解釈できません (例: \"2026-12-02\")")
            }
            day = d
        }
        return day.addingTimeInterval(4 * 3600)
    }

    private func window(_ a: [String: Any], defaultHours: Double) throws -> (Date, Date) {
        if let d = a.string("date") {
            let start = try broadcastDayStart(d)
            return (start, start.addingTimeInterval(24 * 3600))
        }
        let from = try a.string("from").map(parseTime) ?? now()
        let to = try a.string("to").map(parseTime) ?? from.addingTimeInterval(min(max(a.double("hours") ?? defaultHours, 0.25), 24 * 8) * 3600)
        guard to > from else { throw ToolError("to は from より後にしてください") }
        return (from, to)
    }

    // MARK: Formatting

    /// ARIB STD-B10 content_nibble_level_1 (same as the app's 番組表).
    static let genreNames = ["ニュース/報道", "スポーツ", "情報/ワイドショー", "ドラマ", "音楽", "バラエティ", "映画", "アニメ/特撮",
                             "ドキュメンタリー/教養", "劇場/公演", "趣味/教育", "福祉"]

    private func parseGenre(_ s: String) throws -> UInt8 {
        let n = Self.normalize(s)
        if let i = Int(n), i >= 0, i < Self.genreNames.count { return UInt8(i) }
        if let i = Self.genreNames.firstIndex(where: { Self.normalize($0).contains(n) || n.contains(Self.normalize($0)) }) { return UInt8(i) }
        // "アニメ" / "ドキュメンタリー" etc.: any part of a "A/B" name.
        if let i = Self.genreNames.firstIndex(where: { $0.split(separator: "/").contains { n.contains(Self.normalize(String($0))) } }) {
            return UInt8(i)
        }
        throw ToolError("ジャンル「\(s)」が不明です。次のいずれか: " + Self.genreNames.joined(separator: "、"))
    }

    static func audioTypeName(_ t: UInt8) -> String {
        switch t {
        case 0x01: return "モノラル"
        case 0x02: return "二か国語 (デュアルモノ)"
        case 0x03: return "ステレオ"
        case 0x07: return "3/1"
        case 0x08: return "3/2"
        case 0x09: return "5.1ch"
        default: return String(format: "0x%02X", t)
        }
    }

    private func channelJSON(_ c: GuideLibrary.Channel) -> [String: Any] {
        let d: [String: Any?] = ["id": c.id, "name": c.name, "network": c.network, "number": c.numberText]
        return d.compactValues()
    }

    private func eventJSON(_ ev: EventInfo, description: Bool) -> [String: Any] {
        var o: [String: Any] = ["event_id": Int(ev.eventID), "title": ev.title]
        if let s = ev.start { o["start"] = Self.iso(s) }
        if let e = ev.end { o["end"] = Self.iso(e) }
        if let d = ev.duration { o["minutes"] = Int((d / 60).rounded()) }
        if let g = ev.genre, Int(g) < Self.genreNames.count { o["genre"] = Self.genreNames[Int(g)] }
        // Some stations send a lone space (half- or full-width) for "no description".
        let text = ev.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if description, !text.isEmpty { o["description"] = text }
        return o
    }

    /// NFKC (full-width → half-width) and lower case, for matching.
    static func normalize(_ s: String) -> String {
        s.precomposedStringWithCompatibilityMapping.lowercased()
    }
}

extension Dictionary where Key == String, Value == Any? {
    func compactValues() -> [String: Any] { compactMapValues { $0 } }
}

extension Dictionary where Key == String, Value == Any {
    func compactValues() -> [String: Any] { filter { !($0.value is NSNull) } }

    func string(_ k: String) -> String? {
        switch self[k] {
        case let s as String: return s.trimmingCharacters(in: .whitespaces).isEmpty ? nil : s
        case let n as NSNumber: return n.stringValue
        default: return nil
        }
    }

    func bool(_ k: String) -> Bool? {
        switch self[k] {
        case let b as Bool: return b
        case let s as String: return ["true", "1", "yes"].contains(s.lowercased())
        default: return nil
        }
    }

    func double(_ k: String) -> Double? {
        switch self[k] {
        case let n as NSNumber: return n.doubleValue
        case let s as String: return Double(s)
        default: return nil
        }
    }

    /// nil for NaN, infinities and values out of `Int`'s range (`Int(_: Double)` would trap).
    func int(_ k: String) -> Int? {
        guard let d = double(k), d.isFinite, d > -9.0e18, d < 9.0e18 else { return nil }
        return Int(d)
    }
}
