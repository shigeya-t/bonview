import CoreSupport
#if canImport(Darwin)
import Foundation
#else
import Dispatch
import FoundationEssentials
#endif

public typealias EPGServiceKey = ProgramCache.ServiceKey

// MARK: - Store

/// Programme guide data: events per service, from EIT schedule (and present/following).
///
/// Events are keyed by event ID; inserting an event removes other events of the same service
/// whose time overlaps it (rescheduled / replaced programmes).
public struct EPGStore: Sendable, Equatable {
    private var services: [EPGServiceKey: [UInt16: EventInfo]] = [:]
    /// Extended items received before their basic event (extended tables cycle separately).
    private var pendingExtended = PendingExtended()

    /// The pending extended items, counted as they are added and removed: the limit is checked on
    /// every item, so counting them then would make a flood quadratic.
    private struct PendingExtended: Sendable, Equatable {
        private(set) var byService: [EPGServiceKey: [UInt16: [ExtendedEventItem]]] = [:]
        private(set) var count = 0

        var isEmpty: Bool { byService.isEmpty }

        subscript(key: EPGServiceKey, id: UInt16) -> [ExtendedEventItem]? {
            get { byService[key]?[id] }
            set {
                // Taken out while changed, so the list is not copied (see `insert`).
                var list = byService.removeValue(forKey: key) ?? [:]
                let old = newValue.map { list.updateValue($0, forKey: id) } ?? list.removeValue(forKey: id)
                count += (newValue == nil ? 0 : 1) - (old == nil ? 0 : 1)
                if !list.isEmpty { byService[key] = list }
            }
        }

        mutating func removeAll() {
            byService.removeAll()
            count = 0
        }
    }

    public init() {}

    public var isEmpty: Bool { services.isEmpty && pendingExtended.isEmpty }
    public var eventCount: Int { services.values.reduce(0) { $0 + $1.count } }

    public mutating func apply(_ eit: EIT) {
        let key = EPGServiceKey(originalNetworkID: eit.originalNetworkID, transportStreamID: eit.transportStreamID, serviceID: eit.serviceID)
        if eit.isSchedule && !eit.isBasicSchedule {
            for ev in eit.events where !ev.extended.isEmpty { setExtended(ev.extended, eventID: ev.eventID, for: key) }
        } else {
            insert(eit.events, for: key)
        }
    }

    public mutating func insert(_ ev: EventInfo, for key: EPGServiceKey) {
        insert(CollectionOfOne(ev), for: key)
    }

    /// The time an event of a service takes: the overlap check runs over these instead of the events
    /// themselves (copying an `EventInfo` retains its strings and arrays).
    private struct Span {
        var start: Date
        var end: Date
        var id: UInt16
    }

    /// Insert events of one service, in order: the same as inserting them one by one, but the list
    /// is taken out of `services` once and the spans are built once.
    private mutating func insert<S: Sequence>(_ events: S, for key: EPGServiceKey) where S.Element == EventInfo {
        // Untrusted input: a stream naming endless services would grow the guide (and its file).
        guard services[key] != nil || services.count < Self.maxServices else { return }
        // Take the list out while changing it: `var list = services[key]` would keep a second
        // reference and copy the whole dictionary on every insert.
        var list = services.removeValue(forKey: key) ?? [:]
        defer { if !list.isEmpty { services[key] = list } }
        var spans: [Span]? = nil // built on the first event that changes something
        for ev in events { insert(ev, into: &list, spans: &spans, for: key) }
    }

    private mutating func insert(_ ev: EventInfo, into list: inout [UInt16: EventInfo], spans: inout [Span]?, for key: EPGServiceKey) {
        guard let start = ev.start, let duration = ev.duration, duration > 0 else { return }
        let old = list[ev.eventID]
        var e = ev
        if e.extended.isEmpty { e.extended = old?.extended ?? pendingExtended[key, ev.eventID] ?? [] }
        if e.genre == nil { e.genre = old?.genre }
        if e.text.isEmpty, let t = old?.text, e.title == old?.title { e.text = t }
        if pendingExtended[key, ev.eventID] != nil { pendingExtended[key, ev.eventID] = nil }
        if old == e { return }
        let end = start.addingTimeInterval(duration)
        var current = spans ?? list.compactMap { id, other in
            guard let s = other.start, let oe = other.end else { return nil }
            return Span(start: s, end: oe, id: id)
        }
        spans = nil // keep `current` uniquely referenced, or every change would copy it
        // Other events whose time overlaps go; this event's own old span is replaced.
        current.removeAll { span in
            if span.id == e.eventID { return true }
            guard span.start < end && start < span.end else { return false }
            list[span.id] = nil
            return true
        }
        current.append(Span(start: start, end: end, id: e.eventID))
        spans = current
        list[e.eventID] = e
    }

    private mutating func setExtended(_ items: [ExtendedEventItem], eventID: UInt16, for key: EPGServiceKey) {
        if services[key]?[eventID] != nil {
            if services[key]![eventID]!.extended != items { services[key]![eventID]!.extended = items }
        } else {
            // Bounded on the way in too (untrusted input), not only when pruning.
            if pendingExtended[key, eventID] == nil, pendingExtended.count >= Self.maxPendingExtended {
                pendingExtended.removeAll()
            }
            pendingExtended[key, eventID] = items
        }
    }

    /// Add everything from `other` (newer data wins).
    public mutating func merge(_ other: EPGStore) {
        for (key, list) in other.services {
            insert(list.values.sorted(by: { ($0.start ?? .distantPast) < ($1.start ?? .distantPast) }), for: key)
        }
        for (key, list) in other.pendingExtended.byService {
            for (id, items) in list { setExtended(items, eventID: id, for: key) }
        }
    }

    /// Add a copy saved on another device. Unlike `merge`, the newer side is decided per service:
    /// the schedule that reaches further ahead was received later, so it wins where events overlap
    /// (an old copy must not bring back programmes that were rescheduled since); the other side
    /// only fills the gaps. On a tie this store wins, so merging the same data again changes nothing.
    public mutating func mergeShared(_ other: EPGStore) {
        for (key, theirs) in other.services {
            guard let ours = services.removeValue(forKey: key) else {
                if services.count < Self.maxServices { services[key] = theirs }
                continue
            }
            func horizon(_ list: [UInt16: EventInfo]) -> Date {
                list.values.compactMap(\.end).max() ?? .distantPast
            }
            let (base, winner) = horizon(theirs) > horizon(ours) ? (ours, theirs) : (theirs, ours)
            services[key] = base
            insert(winner.values.sorted(by: { ($0.start ?? .distantPast) < ($1.start ?? .distantPast) }), for: key)
        }
        for (key, list) in other.pendingExtended.byService {
            for (id, items) in list where services[key]?[id] == nil && pendingExtended[key, id] == nil {
                guard pendingExtended.count < Self.maxPendingExtended else { break }
                pendingExtended[key, id] = items
            }
        }
    }

    /// Resolve a service; `originalNetworkID` nil matches any network.
    public func key(originalNetworkID: UInt16?, transportStreamID: UInt16, serviceID: UInt16) -> EPGServiceKey? {
        if let onid = originalNetworkID {
            let k = EPGServiceKey(originalNetworkID: onid, transportStreamID: transportStreamID, serviceID: serviceID)
            return services[k] != nil ? k : nil
        }
        return services.keys.first { $0.transportStreamID == transportStreamID && $0.serviceID == serviceID }
    }

    /// Events of a service overlapping `from..<to`, by start time.
    public func events(for key: EPGServiceKey, from: Date, to: Date) -> [EventInfo] {
        guard let list = services[key] else { return [] }
        return list.values.filter { ev in
            guard let s = ev.start, let e = ev.end else { return false }
            return s < to && e > from
        }.sorted { $0.start! < $1.start! }
    }

    public func event(for key: EPGServiceKey, at date: Date) -> EventInfo? {
        services[key]?.values.first { ev in
            guard let s = ev.start, let e = ev.end else { return false }
            return s <= date && date < e
        }
    }

    /// Start of the first and end of the last event of all services.
    public var dateRange: ClosedRange<Date>? {
        var lo: Date?, hi: Date?
        for list in services.values {
            for ev in list.values {
                guard let s = ev.start, let e = ev.end else { continue }
                if lo.map({ s < $0 }) ?? true { lo = s }
                if hi.map({ e > $0 }) ?? true { hi = e }
            }
        }
        guard let lo, let hi, lo <= hi else { return nil }
        return lo...hi
    }

    /// Drop events that ended before `date`. Extended items still waiting for their basic event
    /// are kept (that event may arrive in the next cycle) unless there are implausibly many.
    public mutating func prune(before date: Date) {
        for (key, list) in services {
            let kept = list.filter { $0.value.end.map { $0 >= date } ?? false }
            services[key] = kept.isEmpty ? nil : kept
        }
        if pendingExtended.count > Self.maxPendingExtended { pendingExtended.removeAll() }
    }

    /// About two weeks of events for 50 services.
    static let maxPendingExtended = 50_000
    /// Services kept (one network carries a few hundred at most); others are ignored.
    static let maxServices = 4096
}

extension EPGStore: Codable {
    private struct Service: Codable {
        var key: EPGServiceKey
        var events: [EventInfo]
    }

    private enum CodingKeys: String, CodingKey { case decoderRevision, services }

    /// Thrown when the data was decoded by an older `ARIBString.decoderRevision` (or is in the
    /// original bare-array format): its text can't be re-decoded, so it should be fetched again.
    public struct StaleData: Error {}

    public init(from decoder: Decoder) throws {
        guard let c = try? decoder.container(keyedBy: CodingKeys.self),
              try c.decode(Int.self, forKey: .decoderRevision) == ARIBString.decoderRevision else { throw StaleData() }
        for s in try c.decode([Service].self, forKey: .services) where services.count < Self.maxServices {
            services[s.key] = Dictionary(s.events.map { ($0.eventID, $0) }, uniquingKeysWith: { _, b in b })
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        let list = services.map { Service(key: $0.key, events: $0.value.values.sorted { $0.eventID < $1.eventID }) }
            .sorted { ($0.key.originalNetworkID, $0.key.transportStreamID, $0.key.serviceID) < ($1.key.originalNetworkID, $1.key.transportStreamID, $1.key.serviceID) }
        try c.encode(ARIBString.decoderRevision, forKey: .decoderRevision)
        try c.encode(list, forKey: .services)
    }
}

// MARK: - Schedule completeness

/// Tracks which EIT schedule sections have been received, to tell when a service's basic
/// schedule (tables 0x50–0x57 actual / 0x60–0x67 other) is complete.
///
/// Each table holds 32 segments of 8 sections (3 hours each); a segment uses sections
/// `segment × 8 … segment_last_section_number`. Every segment up to `last_section_number` is
/// expected, except the past segments of the first table (0x50 / 0x60), which starts at 00:00
/// JST of the current day: terrestrial broadcasts send them as empty sections, but BS / CS do not
/// send them at all, so a BS service would never be complete (and a grab could never skip a BS
/// channel, though every BS transponder carries the whole network's schedule).
public struct EITScheduleProgress: Sendable {
    struct Table: Sendable {
        var version: UInt8
        var lastSection: UInt8
        var segmentLast: [UInt8: UInt8] = [:]
        var received: Set<UInt8> = []

        /// `firstSegment`: segments before it are not required.
        func isComplete(from firstSegment: Int) -> Bool {
            for seg in 0...(Int(lastSection) / 8) where seg >= firstSegment {
                guard let last = segmentLast[UInt8(seg)] else { return false }
                let first = seg * 8
                for n in first...max(first, Int(last)) where !received.contains(UInt8(n)) { return false }
            }
            return true
        }
    }

    struct Group: Sendable {
        var lastTableID: UInt8
        var tables: [UInt8: Table] = [:]

        func isComplete(base: UInt8, currentSegment: Int) -> Bool {
            guard lastTableID >= base else { return false }
            for t in base...lastTableID {
                guard let table = tables[t], table.isComplete(from: t == base ? currentSegment : 0) else { return false }
            }
            return true
        }
    }

    /// service → group base (0x50 / 0x60) → state
    private var groups: [EPGServiceKey: [UInt8: Group]] = [:]
    /// Untrusted input: services past this many are not tracked (a few hundred are broadcast).
    static let maxServices = 4096

    public init() {}

    /// Record a basic schedule section. Returns true if it had not been seen before.
    @discardableResult
    public mutating func record(_ eit: EIT) -> Bool {
        guard eit.isBasicSchedule else { return false }
        let key = EPGServiceKey(originalNetworkID: eit.originalNetworkID, transportStreamID: eit.transportStreamID, serviceID: eit.serviceID)
        guard groups[key] != nil || groups.count < Self.maxServices else { return false }
        let base = eit.tableID & 0xF0
        var group = groups[key]?[base] ?? Group(lastTableID: eit.tableID)
        group.lastTableID = min(max(eit.lastTableID, eit.tableID), base + 7)
        var table = group.tables[eit.tableID] ?? Table(version: eit.version, lastSection: eit.lastSectionNumber)
        if table.version != eit.version || table.lastSection != eit.lastSectionNumber {
            table = Table(version: eit.version, lastSection: eit.lastSectionNumber)
        }
        table.segmentLast[eit.sectionNumber / 8] = eit.segmentLastSectionNumber
        let new = table.received.insert(eit.sectionNumber).inserted
        group.tables[eit.tableID] = table
        groups[key, default: [:]][base] = group
        return new
    }

    /// The 3-hour segment of the first schedule table (from 00:00 JST of that day) that `date` is in.
    static func segment(at date: Date) -> Int {
        // Int64: seconds since 1970 outgrow a 32-bit Int in 2038, which a stream's date can reach.
        let seconds = (Int64(date.timeIntervalSince1970.rounded(.down)) + 9 * 3600) % 86_400
        return Int(seconds / 10_800)
    }

    /// Whether the actual or the other schedule of the service is complete. `now` (the broadcast
    /// time) lets the first table's past segments go missing; without it every segment is needed.
    public func isComplete(_ key: EPGServiceKey, now: Date? = nil) -> Bool {
        guard let g = groups[key] else { return false }
        let current = now.map(Self.segment(at:)) ?? 0
        return g.contains { $0.value.isComplete(base: $0.key, currentSegment: current) }
    }

    /// `originalNetworkID` nil matches any network.
    public func isComplete(originalNetworkID: UInt16?, transportStreamID: UInt16, serviceID: UInt16, now: Date? = nil) -> Bool {
        if let onid = originalNetworkID {
            return isComplete(EPGServiceKey(originalNetworkID: onid, transportStreamID: transportStreamID, serviceID: serviceID), now: now)
        }
        return groups.keys.contains { $0.transportStreamID == transportStreamID && $0.serviceID == serviceID && isComplete($0, now: now) }
    }
}

// MARK: - Collector

/// Collects EIT (p/f and schedule), TOT and broadcaster logos (CDT, SDT logo descriptors) from a TS. Thread-safe: `feed` may be called from
/// the driver's receive thread; parsing runs on a private serial queue. The results are behind a
/// lock, so reading them (every second from the main thread) never waits for that queue.
public final class EPGCollector: @unchecked Sendable {
    private let queue = DispatchQueue(label: "bonview.epg", qos: .utility)
    // Queue only.
    private var splitter = TSPacketSplitter()
    private var sections: [UInt16: SectionAssembler] = [:]
    private var lastCC: [UInt16: UInt8] = [:]
    private var seen: [SectionID: UInt32] = [:]
    /// PAT / PMT, to find the engineering service's logo carousel ESs (BS / CS logos).
    private var pmtPIDs: [UInt16: UInt16] = [:] // PID → program number
    private var carouselPIDsByProgram: [UInt16: Set<UInt16>] = [:]
    private var carouselPIDs: Set<UInt16> = []
    private var psiCRC: [UInt16: UInt32] = [:]
    /// Kept across `resetStream`: a carousel burst may be read over several visits.
    private var carousel = LogoCarouselAssembler()
    // Under `lock`.
    private let lock = Lock()
    private var updates = EPGStore()
    private var logoUpdates = LogoStore()
    private var progress = EITScheduleProgress()
    private var _actualTSID: UInt16?
    private var _time: Date?
    private var _lastNewSchedule: TimeInterval?
    private var _lastCarouselSection: TimeInterval?
    private var _carouselAssembling = false

    private struct SectionID: Hashable {
        var pid: UInt16, tableID: UInt8, serviceID: UInt16, tsid: UInt16, onid: UInt16, section: UInt8
    }
    /// Services seen on the H-EIT PID; their M-EIT / L-EIT copies are ignored.
    private var hEITServices: Set<EITServiceKey> = []
    /// Untrusted input: `seen` holds every EIT schedule section of the network (BS: about 100
    /// services × 16 tables × up to 256 sections, mostly far fewer); past this it starts over,
    /// which only costs re-parsing.
    static let maxSeenSections = 1 << 19
    static let maxHEITServices = 4096
    /// Bytes queued for `process`: past this, input is dropped (as `MediaPipeline.feed` does).
    static let maxPendingBytes = 32 << 20
    private let pendingLock = Lock()
    private var pendingBytes = 0

    private static let pids: Set<UInt16> = [0x0012, 0x0026, 0x0027, 0x0014, sdtPID, cdtPID]
    private static let sdtPID: UInt16 = 0x0011
    private static let cdtPID: UInt16 = 0x0029

    public init() {}

    public func feed(_ data: Data) {
        pendingLock.lock()
        guard pendingBytes <= Self.maxPendingBytes else { pendingLock.unlock(); return }
        pendingBytes += data.count
        pendingLock.unlock()
        queue.async {
            self.pendingLock.lock(); self.pendingBytes -= data.count; self.pendingLock.unlock()
            self.process(data)
        }
    }

    /// Events received since the last call.
    public func takeUpdates() -> EPGStore {
        lock.lock(); defer { lock.unlock() }
        let u = updates
        updates = EPGStore()
        return u
    }

    /// Logos and service → logo assignments received since the last call.
    public func takeLogoUpdates() -> LogoStore {
        lock.lock(); defer { lock.unlock() }
        let u = logoUpdates
        logoUpdates = LogoStore()
        return u
    }

    /// Forget the packet/section state (after a channel change). Schedule progress is kept.
    public func resetStream() {
        lock.lock()
        _actualTSID = nil
        _lastNewSchedule = nil
        _lastCarouselSection = nil
        lock.unlock()
        queue.async { [self] in
            splitter.reset()
            sections.removeAll()
            lastCC.removeAll()
            pmtPIDs.removeAll()
            carouselPIDsByProgram.removeAll()
            carouselPIDs.removeAll()
            psiCRC.removeAll()
            // Sections of the old stream processed before this point may have set these again.
            lock.lock()
            _actualTSID = nil
            _lastNewSchedule = nil
            _lastCarouselSection = nil
            lock.unlock()
        }
    }

    /// Forget everything, including the sections already seen and the collected events (the guide
    /// was cleared, or another server is used): what arrives next is collected again.
    /// Synchronous (unlike `resetStream`): data queued before the call is processed and dropped
    /// first, so none of it reaches `takeUpdates` afterwards (e.g. the previous server's guide).
    public func resetAll() {
        queue.sync {
            splitter.reset()
            sections.removeAll()
            lastCC.removeAll()
            seen.removeAll()
            hEITServices.removeAll()
            pmtPIDs.removeAll()
            carouselPIDsByProgram.removeAll()
            carouselPIDs.removeAll()
            psiCRC.removeAll()
            carousel = LogoCarouselAssembler()
            locked {
                updates = EPGStore()
                logoUpdates = LogoStore()
                progress = EITScheduleProgress()
                _actualTSID = nil
                _time = nil
                _lastNewSchedule = nil
                _lastCarouselSection = nil
                _carouselAssembling = false
            }
        }
    }

    /// Wait until everything fed so far has been processed.
    public func flush() { queue.sync {} }

    /// TSID of the stream, from EIT p/f actual.
    public var actualTransportStreamID: UInt16? { locked { _actualTSID } }
    public var broadcastTime: Date? { locked { _time } }
    /// When a basic schedule section not seen before last arrived (since `resetStream`), in
    /// `monotonicSeconds()` (unaffected by clock changes).
    public var lastNewScheduleSection: TimeInterval? { locked { _lastNewSchedule } }

    /// When a section of the logo carousel (BS / CS logos, see `LogoCarousel.swift`) last arrived
    /// (since `resetStream`), in `monotonicSeconds()`.
    public var lastCarouselSection: TimeInterval? { locked { _lastCarouselSection } }
    /// Logo modules of the carousel have been announced or partly received but are not complete.
    public var isAssemblingCarousel: Bool { locked { _carouselAssembling } }

    /// Judged at the broadcast time (TOT) when one was received, so past segments the broadcaster
    /// no longer sends are not waited for.
    public func isComplete(originalNetworkID: UInt16?, transportStreamID: UInt16, serviceID: UInt16) -> Bool {
        locked { progress.isComplete(originalNetworkID: originalNetworkID, transportStreamID: transportStreamID, serviceID: serviceID, now: _time) }
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        return body()
    }

    private func process(_ data: Data) {
        splitter.split(data) { p in
            guard !p.transportError, p.scramblingControl == 0, let payload = p.payload,
                  Self.pids.contains(p.pid) || p.pid == 0 || pmtPIDs[p.pid] != nil || carouselPIDs.contains(p.pid) else { return }
            if let last = lastCC[p.pid], !p.discontinuityIndicator {
                if last == p.continuityCounter { return } // duplicate packet: appending it twice breaks the section
                if (last + 1) & 0x0F != p.continuityCounter { sections[p.pid]?.reset() }
            }
            lastCC[p.pid] = p.continuityCounter
            var asm = sections.removeValue(forKey: p.pid) ?? SectionAssembler() // keep the buffer uniquely referenced
            asm.push(payload, unitStart: p.payloadUnitStart) { section($0, pid: p.pid) }
            sections[p.pid] = asm
        }
    }

    private func section(_ s: [UInt8], pid: UInt16) {
        switch s[0] {
        case 0x70, 0x73:
            if let t = TOT.time(s) { locked { _time = t } }
        case 0x42 where pid == Self.sdtPID, 0x46 where pid == Self.sdtPID:
            guard isNew(s, pid: pid), let sdt = SDT(s) else { return }
            locked {
                for svc in sdt.services {
                    guard let logo = svc.logo else { continue }
                    logoUpdates.setLogo(logo.logoID, originalNetworkID: sdt.originalNetworkID, serviceID: svc.serviceID)
                }
            }
        case 0x00 where pid == 0:
            guard isChangedPSI(s, pid: pid), let pat = PAT(s) else { return }
            pmtPIDs = Dictionary(pat.programs.map { ($0.pmtPID, $0.programNumber) }, uniquingKeysWith: { a, _ in a })
            let programs = Set(pat.programs.map(\.programNumber))
            carouselPIDsByProgram = carouselPIDsByProgram.filter { programs.contains($0.key) }
            carouselPIDs = carouselPIDsByProgram.values.reduce(into: []) { $0.formUnion($1) }
        case 0x02:
            guard let program = pmtPIDs[pid], isChangedPSI(s, pid: pid), let pmt = PMT(s), pmt.programNumber == program else { return }
            let found = Set(pmt.streams.filter(LogoCarouselES.isLogoCarousel).map(\.pid))
            carouselPIDsByProgram[program] = found.isEmpty ? nil : found
            carouselPIDs = carouselPIDsByProgram.values.reduce(into: []) { $0.formUnion($1) }
        case 0x3B where carouselPIDs.contains(pid), 0x3C where carouselPIDs.contains(pid):
            let logos = carousel.push(s)
            let assembling = carousel.isAssembling
            locked {
                _lastCarouselSection = monotonicSeconds()
                _carouselAssembling = assembling
                for l in logos { logoUpdates.add(l.logo, version: l.version) }
            }
        case 0xC8 where pid == Self.cdtPID:
            guard isNew(s, pid: pid), let logo = CDTLogo(s) else { return }
            locked { _ = logoUpdates.add(logo) }
        case 0x4E...0x6F:
            // section_syntax_indicator: without it the CRC was not checked (see SectionHeader).
            guard s.count >= 18, s[1] & 0x80 != 0 else { return }
            let crc = UInt32(s[s.count - 4]) << 24 | UInt32(s[s.count - 3]) << 16 | UInt32(s[s.count - 2]) << 8 | UInt32(s[s.count - 1])
            let id = SectionID(pid: pid, tableID: s[0], serviceID: s.u16(3), tsid: s.u16(8), onid: s.u16(10), section: s[6])
            if s[0] == 0x4E { locked { _actualTSID = id.tsid } }
            let svc = EITServiceKey(onid: id.onid, tsid: id.tsid, sid: id.serviceID)
            if hEITServices.count >= Self.maxHEITServices { hEITServices.removeAll() }
            if pid == EITServiceKey.hEITPID { hEITServices.insert(svc) } else if hEITServices.contains(svc) { return }
            if seen[id] == crc { return }
            if seen.count >= Self.maxSeenSections { seen.removeAll() }
            seen[id] = crc
            guard let eit = EIT(s) else { return }
            lock.lock()
            updates.apply(eit)
            if progress.record(eit) { _lastNewSchedule = monotonicSeconds() }
            lock.unlock()
        default:
            break
        }
    }

    /// PAT / PMT: false when the section is the same as last time on this PID.
    private func isChangedPSI(_ s: [UInt8], pid: UInt16) -> Bool {
        guard s.count >= 12 else { return false }
        let crc = UInt32(s[s.count - 4]) << 24 | UInt32(s[s.count - 3]) << 16 | UInt32(s[s.count - 2]) << 8 | UInt32(s[s.count - 1])
        if psiCRC[pid] == crc { return false }
        psiCRC[pid] = crc
        return true
    }

    /// SDT / CDT: false for a section already processed with the same CRC (they repeat every few
    /// seconds; a CDT section holds a whole PNG).
    private func isNew(_ s: [UInt8], pid: UInt16) -> Bool {
        guard s.count >= 12, s[1] & 0x80 != 0 else { return false }
        let crc = UInt32(s[s.count - 4]) << 24 | UInt32(s[s.count - 3]) << 16 | UInt32(s[s.count - 2]) << 8 | UInt32(s[s.count - 1])
        // SDT: table_id_extension = TSID, ONID at 8. CDT: download_data_id, ONID at 8.
        let id = SectionID(pid: pid, tableID: s[0], serviceID: 0, tsid: s.u16(3), onid: s.u16(8), section: s[6])
        if seen[id] == crc { return false }
        if seen.count >= Self.maxSeenSections { seen.removeAll() }
        seen[id] = crc
        return true
    }
}

/// A service in EIT sections, for preferring the H-EIT (PID 0x0012) over the M-EIT (0x0026) and
/// L-EIT (0x0027) of terrestrial broadcasts, which repeat some services with fewer descriptors.
struct EITServiceKey: Hashable, Sendable {
    static let hEITPID: UInt16 = 0x0012
    var onid, tsid, sid: UInt16
}
