#if os(Android)
import CoreSupport
import Dispatch
import FoundationEssentials
import TSCore

/// The programme guide of the connected server: kept in memory, saved as
/// `<files>/EPG/<profile>.json` (`EPGStore`'s Codable form, as in the Apple apps) and queried by
/// the app as JSON. Everything runs on `queue`.
final class GuideStore: @unchecked Sendable {
    let queue = DispatchQueue(label: "bonview.guide")
    private let directory: String
    private var epg = EPGStore()
    private var _profile: String?
    private var dirty = false
    private var lastSave = monotonicSeconds()
    /// Changed since the app was last told (`takeChange`).
    private var changed = false
    private var lastPublish = 0.0

    /// Keep this long after a programme ended.
    static let keepPast: TimeInterval = 3 * 3600
    /// Save at least this often while data comes in.
    static let saveInterval = 300.0
    /// Tell the app about new data at most this often (it re-reads the guide on screen).
    static let publishInterval = 5.0

    init(directory: String) {
        self.directory = directory
    }

    var profile: String? { queue.sync { _profile } }

    private func path(_ profile: String) -> String? {
        // A UUID from the app; anything else must not become a path.
        guard !profile.isEmpty, profile.utf8.allSatisfy({ $0 == UInt8(ascii: "-") || (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) })
        else { return nil }
        return "\(directory)/\(profile).json"
    }

    /// Switch to `profile`'s guide (saving the current one first).
    func load(profile: String?) {
        queue.async { [self] in
            saveNow()
            _profile = profile
            epg = EPGStore()
            dirty = false
            changed = true
            lastPublish = 0
            guard let profile, let path = path(profile),
                  let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else { return }
            do {
                var store = try JSONDecoder().decode(EPGStore.self, from: data)
                store.prune(before: Date().addingTimeInterval(-Self.keepPast))
                epg = store
            } catch is EPGStore.StaleData {
                // Saved by an older text decoder: drop it, the next grab fills it again.
                try? FileManager.default.removeItem(atPath: path)
            } catch {}
        }
    }

    /// Queue only.
    func merge(_ updates: EPGStore) {
        guard !updates.isEmpty else { return }
        epg.merge(updates)
        dirty = true
        changed = true
    }

    /// Queue only: true when the app should be told now.
    func takeChange() -> Bool {
        let now = monotonicSeconds()
        guard changed, now - lastPublish >= Self.publishInterval else { return false }
        changed = false
        lastPublish = now
        return true
    }

    /// Queue only.
    var lastEnd: Date? { epg.dateRange?.upperBound }

    /// Queue only: save when something changed a while ago.
    func saveIfDue() {
        if dirty, monotonicSeconds() - lastSave >= Self.saveInterval { saveNow() }
    }

    func save() {
        queue.async { [self] in saveNow() }
    }

    private func saveNow() {
        lastSave = monotonicSeconds()
        guard dirty, let profile = _profile, let path = path(profile) else { return }
        dirty = false
        write(epg, to: path)
    }

    private func write(_ store: EPGStore, to path: String) {
        var store = store
        store.prune(before: Date().addingTimeInterval(-Self.keepPast))
        guard let data = try? JSONEncoder().encode(store) else { return }
        try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        try? data.write(to: URL(fileURLWithPath: path), options: .atomic)
    }

    /// Grab data per profile not merged yet (`mergeGrab` / `flushGrab`).
    private var grabPending: [String: EPGStore] = [:]

    /// Queue only: data a guide grab collected for `profile`. Kept in memory when that is the
    /// guide shown (it may have changed since the grab started), else held for `flushGrab`.
    func mergeGrab(_ updates: EPGStore, profile: String?) {
        guard !updates.isEmpty else { return }
        if let profile, profile != _profile {
            grabPending[profile, default: EPGStore()].merge(updates)
        } else {
            merge(updates)
        }
    }

    /// Queue only: write what the grab collected for other profiles into their guide files (as
    /// the Apple apps do), then save the current one.
    func flushGrab() {
        let pending = grabPending
        grabPending = [:]
        for (profile, updates) in pending {
            if profile == _profile { merge(updates); continue }
            guard let path = path(profile) else { continue }
            var store = updates
            if let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
               var saved = try? JSONDecoder().decode(EPGStore.self, from: data) {
                // An unreadable or stale file is replaced.
                saved.merge(updates)
                store = saved
            }
            write(store, to: path)
        }
        saveNow()
    }

    func clear() {
        queue.async { [self] in
            epg = EPGStore()
            dirty = false
            changed = true
            lastPublish = 0
            if let profile = _profile, let path = path(profile) {
                try? FileManager.default.removeItem(atPath: path)
            }
        }
    }

    // MARK: - Queries

    /// `services`: the channel list entries to look up. Events overlapping `from`…`to` (Unix
    /// seconds) of each, in order; with `eventID`, only that event, with its extended items; with
    /// `search` and / or `genre`, only the events matching them (`EPGSearch`); with `limit` too,
    /// only the first that many of them by start time over all services (`EPGStore.search`).
    struct Query: Decodable {
        struct Service: Decodable {
            var onid: UInt16?
            var tsid: UInt16
            var sid: UInt16
        }
        var services: [Service]
        var from: Double
        var to: Double
        var eventID: UInt16?
        var search: String?
        var genre: UInt8?
        var limit: Int?
    }

    struct Reply: Encodable {
        struct Event: Encodable {
            var id: UInt16
            var start: Double
            var duration: Double
            var title: String
            var text: String
            var genre: UInt8?
            var extended: [Item]?
        }
        struct Item: Encodable {
            var heading: String
            var text: String
        }
        /// One list per requested service.
        var services: [[Event]]
    }

    func query(_ json: [UInt8]) -> [UInt8]? {
        guard let q = try? JSONDecoder().decode(Query.self, from: Data(json)) else { return nil }
        let from = Date(timeIntervalSince1970: q.from), to = Date(timeIntervalSince1970: q.to)
        let search = EPGSearch(query: q.search ?? "", genre: q.genre)
        func event(_ ev: EventInfo) -> Reply.Event? {
            guard let start = ev.start, let duration = ev.duration else { return nil }
            return .init(id: ev.eventID, start: start.timeIntervalSince1970, duration: duration,
                         title: ev.title, text: ev.text, genre: ev.genre,
                         extended: q.eventID == nil ? nil : ev.extended.map { .init(heading: $0.heading, text: $0.text) })
        }
        let reply: Reply = queue.sync {
            let keys = q.services.map { epg.key(originalNetworkID: $0.onid, transportStreamID: $0.tsid, serviceID: $0.sid) }
            if let limit = q.limit, !search.isEmpty {
                // Only the first hits leave the store: a common word can match thousands of events.
                var lists = [[Reply.Event]](repeating: [], count: keys.count)
                for hit in epg.search(search, services: keys, from: from, limit: min(max(limit, 0), 5000))
                where hit.event.start! < to {
                    if let e = event(hit.event) { lists[hit.service].append(e) }
                }
                return Reply(services: lists)
            }
            return Reply(services: keys.map { key in
                guard let key else { return [] }
                return epg.events(for: key, from: from, to: to).compactMap { ev in
                    if let id = q.eventID, ev.eventID != id { return nil }
                    if !search.isEmpty, !search.matches(ev) { return nil }
                    return event(ev)
                }
            })
        }
        return (try? JSONEncoder().encode(reply)).map { Array($0) }
    }
}
#endif
