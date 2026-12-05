import BonDriver
import ChannelScan
import Foundation
import os
import TSCore

/// Progress of a background programme guide grab.
struct EPGGrabProgress: Equatable {
    var index = 0
    var total = 0
    var current = ""
    var completeChannels = 0
    var lockedChannels = 0
    var finished = false
    var cancelled = false
    var error: String?
    /// A problem with another BonDriver (another band); unlike `error` it does not stop automatic grabs.
    var warning: String?

    var isRunning: Bool { !finished }
}

/// Cancellation of a grab that walks several BonDrivers one after another.
final class EPGGrabSession: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var current: EPGGrabber?

    /// Make `grabber` the one `cancel` stops; false if the session was cancelled already.
    func begin(_ grabber: EPGGrabber) -> Bool {
        lock.lock(); defer { lock.unlock() }
        current = grabber
        return !cancelled
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let g = current
        lock.unlock()
        g?.cancel()
    }

    var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelled
    }
}

/// Programme guide: background acquisition on a second BonDriver connection, persistence and
/// lookups for the guide window and the channel list.
extension AppModel {
    /// Re-grab automatically when the last full grab is older than this.
    static let epgAutoGrabInterval: TimeInterval = 6 * 3600
    /// Minimum time between merges of new guide data into `epg` (see `epgPending`).
    static let epgPublishInterval: TimeInterval = 10

    /// Queue guide updates; they reach `epg` on the next `publishEPG`.
    func queueEPG(_ updates: EPGStore) {
        guard !updates.isEmpty else { return }
        epgPending.merge(updates)
        epgUnsaved.merge(updates)
        epgDirty = true
    }

    /// Merge queued updates into `epg` when `epgPublishInterval` has passed (or `force`).
    func publishEPG(force: Bool = false) {
        guard !epgPending.isEmpty, force || Date().timeIntervalSince(epgLastPublish) >= Self.epgPublishInterval else { return }
        epg.merge(epgPending)
        epgPending = EPGStore()
        epgLastPublish = Date()
    }

    func epgKey(_ e: ScannedEntry) -> EPGServiceKey? {
        epg.key(originalNetworkID: e.channel.originalNetworkID, transportStreamID: e.channel.transportStreamID,
                serviceID: e.service.serviceID)
    }

    /// Physical channels to visit: those of the visible channel list entries, in list order,
    /// each limited to its visible services (hidden sub-channels often carry no schedule).
    private func epgChannels() -> [ScannedChannel] {
        Self.epgChannels(visibleEntries)
    }

    /// The same for a profile that is not current, from its saved scan and channel list settings.
    static func epgChannels(profile id: UUID) -> [ScannedChannel] {
        let scan = Preferences.scanResult(for: id)
        let hidden = Preferences.hiddenEntries(for: id)
        let all = scan.flatMap { ch in ch.services.filter(\.isViewable).map { ScannedEntry(channel: ch, service: $0) } }
        let entries = ChannelListOrder.sorted(all, order: Preferences.channelOrder(for: id), id: \.id)
        return epgChannels(entries.filter { !hidden.contains($0.id) })
    }

    private static func epgChannels(_ entries: [ScannedEntry]) -> [ScannedChannel] {
        var order: [String] = []
        var byID: [String: ScannedChannel] = [:]
        for e in entries {
            if byID[e.channel.id] == nil {
                order.append(e.channel.id)
                var ch = e.channel
                ch.services = []
                byID[e.channel.id] = ch
            }
            byID[e.channel.id]!.services.append(e.service)
        }
        return order.compactMap { byID[$0] }
    }

    /// One BonDriver to walk in a grab: the current profile, then other profiles (other
    /// BonDrivers, usually on the same server) for the bands the current one does not receive.
    struct EPGGrabJob {
        var profile: ServerProfile
        var channels: [ScannedChannel]
        var isCurrent: Bool
    }

    struct EPGGrabResult {
        var failure: String?
        var cancelled = false
        /// Every channel was refused because another client holds the tuner.
        var allLocked = false
    }

    /// `dueOnly`: only BonDrivers whose last full grab is older than `epgAutoGrabInterval`.
    private func epgGrabJobs(dueOnly: Bool) -> [EPGGrabJob] {
        guard let profile = currentProfile else { return [] }
        return Self.epgGrabJobs(for: profile, channels: epgChannels(), lastGrab: epgLastGrab,
                                profiles: profiles, dueOnly: dueOnly)
    }

    /// The BonDrivers a grab based on `profile` (whose channels to visit are `channels`) walks:
    /// that one, then other profiles for the bands it does not receive.
    static func epgGrabJobs(for profile: ServerProfile, channels current: [ScannedChannel], lastGrab: Date?,
                            profiles: [ServerProfile], dueOnly: Bool, now: Date = Date()) -> [EPGGrabJob] {
        func due(_ last: Date?) -> Bool {
            !dueOnly || now.timeIntervalSince(last ?? .distantPast) > epgAutoGrabInterval
        }
        var jobs: [EPGGrabJob] = []
        if !current.isEmpty, due(lastGrab) {
            jobs.append(EPGGrabJob(profile: profile, channels: current, isCurrent: true))
        }
        // Other BonDrivers of the same server first.
        let others = profiles.filter { $0.id != profile.id && $0.address == profile.address }
            + profiles.filter { $0.id != profile.id && $0.address != profile.address }
        let candidates = others.map { (id: $0.id, channels: epgChannels(profile: $0.id)) }
        for (id, channels) in EPGGrabPlan.otherBands(current: current, candidates: candidates) {
            guard let p = others.first(where: { $0.id == id }), due(Preferences.epgLastGrab(for: id)) else { continue }
            jobs.append(EPGGrabJob(profile: p, channels: channels, isCurrent: false))
        }
        return jobs
    }

    /// Open a second connection to the server and walk every channel collecting EIT schedule,
    /// then do the same with the other profiles' BonDrivers for bands the current one does not
    /// receive (their guides go to their own files). Viewing continues on the main connection.
    /// The background connections ask for the lowest channel-lock priority so they never take
    /// the tuner away from a viewer.
    func startEPGGrab(dueOnly: Bool = false) {
        guard currentProfile != nil, state == .connected, !isGrabbingEPG, !isScanning else { return }
        let jobs = epgGrabJobs(dueOnly: dueOnly)
        guard !jobs.isEmpty else {
            if !dueOnly {
                epgGrab = EPGGrabProgress(finished: true, error: "チャンネルスキャンを行ってください")
            }
            return
        }
        let session = EPGGrabSession()
        epgGrabber = session
        let total = jobs.reduce(0) { $0 + $1.channels.count }
        epgGrab = EPGGrabProgress(total: total, current: "接続中…")
        epgGeneration += 1
        let gen = epgGeneration
        epgQueue.async { [weak self] in
            var results: [EPGGrabResult] = []
            var offset = 0
            for job in jobs {
                if session.isCancelled { break }
                let base = offset
                results.append(Self.runEPGGrab(job, session: session) { ev in
                    DispatchQueue.main.async {
                        self?.handleGrabEvent(ev, profile: job.isCurrent ? nil : job.profile.id, offset: base, generation: gen)
                    }
                })
                offset += job.channels.count
            }
            DispatchQueue.main.async { self?.finishEPGGrab(jobs: jobs, results: results, generation: gen) }
        }
    }

    /// Blocking: one BonDriver's grab on its own connection.
    static func runEPGGrab(_ job: EPGGrabJob, session: EPGGrabSession,
                           onEvent: (EPGGrabber.Event) -> Void) -> EPGGrabResult {
        var background = job.profile
        background.config.channelLock = 0
        let grabber = EPGGrabber()
        guard session.begin(grabber) else { return EPGGrabResult(cancelled: true) }
        var result = EPGGrabResult()
        var locked = 0
        // A lost connection stops the grab like a cancel, but is reported as an error.
        let connectionError = OSAllocatedUnfairLock<String?>(initialState: nil)
        do {
            let d = try background.makeDriver()
            defer { d.release() }
            d.tsHandler = { grabber.feed($0) }
            d.errorHandler = { e in
                connectionError.withLock { $0 = $0 ?? e.description }
                grabber.cancel()
            }
            try d.openTuner()
            try grabber.grab(d, channels: job.channels) { ev in
                if case .locked = ev { locked += 1 }
                onEvent(ev)
            }
        } catch {
            result.failure = String(describing: error)
        }
        if let lost = connectionError.withLock({ $0 }) { result.failure = result.failure ?? lost }
        result.cancelled = grabber.isCancelled && result.failure == nil
        result.allLocked = locked > 0 && locked == job.channels.count
        return result
    }

    private func finishEPGGrab(jobs: [EPGGrabJob], results: [EPGGrabResult], generation gen: Int) {
        guard epgGeneration == gen else { return }
        epgGrabber = nil
        epgGrabTSID = nil
        flushOtherEPG()
        guard var p = epgGrab else { return }
        p.finished = true
        p.index = p.total
        p.current = ""
        p.cancelled = results.contains { $0.cancelled }
        let lockedMessage = "空きチューナーがないため、チャンネルを切り替えられませんでした"
        for (job, r) in zip(jobs, results) {
            let ok = r.failure == nil && !r.cancelled && !r.allLocked
            if ok {
                Preferences.setEPGLastGrab(Date(), for: job.profile.id)
                if job.isCurrent { epgLastGrab = Date() }
            } else if job.isCurrent {
                if let f = r.failure { p.error = f } else if r.allLocked { p.error = lockedMessage }
            } else if !r.cancelled {
                // Not an error: automatic grabs of the current profile carry on.
                p.warning = "\(job.profile.displayName): \(r.failure ?? lockedMessage)"
            }
        }
        epgGrab = p
        saveEPG()
        exportSharedFiles()
    }

    private func handleGrabEvent(_ ev: EPGGrabber.Event, profile: UUID?, offset: Int, generation gen: Int) {
        guard epgGeneration == gen, var p = epgGrab else { return }
        switch ev {
        case .started(let ch, let i, _):
            p.index = offset + i
            p.current = ch.services.first?.displayName ?? ch.channelName
            epgGrabTSID = ch.transportStreamID
        case .skipped:
            p.completeChannels += 1
        case .locked:
            p.lockedChannels += 1
        case .finished(_, let complete):
            if complete { p.completeChannels += 1 }
        case .logos(let l):
            addLogos(l)
        case .updates(let u):
            if let profile {
                epgOtherPending[profile, default: EPGStore()].merge(u)
            } else {
                queueEPG(u)
            }
        }
        epgGrab = p
    }

    /// Write what the grab collected for other profiles into their guide files.
    func flushOtherEPG() {
        let pending = epgOtherPending
        epgOtherPending = [:]
        epgOtherLastFlush = Date()
        for (id, store) in pending where !store.isEmpty {
            if id == epgProfileID {
                // That profile became the current one meanwhile.
                queueEPG(store)
            } else if profiles.contains(where: { $0.id == id }) {
                Self.mergeIntoEPGFile(store, for: id)
            }
        }
    }

    func cancelEPGGrab() {
        epgGrabber?.cancel()
        if epgGrabber != nil {
            epgGeneration += 1
            epgGrabber = nil
            epgGrabTSID = nil
            flushOtherEPG()
            if var p = epgGrab {
                p.finished = true
                p.cancelled = true
                epgGrab = p
            }
        }
    }

    /// Called every second from the main timer.
    func epgTick() {
        queueEPG(passiveEPG.takeUpdates())
        logoTick()
        cloudTick()
        publishEPG()
        checkTunerSharing()
        if epgDirty, Date().timeIntervalSince(epgLastSave) > 300 { saveEPG() }
        if !epgOtherPending.isEmpty, Date().timeIntervalSince(epgOtherLastFlush) > 300 { flushOtherEPG() }
        if Date().timeIntervalSince(epgLastFileCheck) >= 60 {
            epgLastFileCheck = Date()
            reloadEPGIfChangedElsewhere()
        }
        // Automatic grabs: once per connection, then every few hours per BonDriver (the current one
        // and those of other bands); not again after an error or a cancel. Checked once a minute,
        // as finding what is due reads the other profiles' saved scans.
        if epgAutoGrab, state == .connected, !isGrabbingEPG, !isScanning,
           epgGrab.map({ $0.error == nil && !$0.cancelled }) ?? true,
           Date().timeIntervalSince(epgLastAutoCheck) >= 60 {
            epgLastAutoCheck = Date()
            startEPGGrab(dueOnly: true)
        }
    }

    /// With a single tuner (or equal channel-lock priorities) the server may move the viewer's
    /// tuner when the background connection changes channel. If the stream being watched turns
    /// into the channel being grabbed, stop grabbing and tune back.
    private func checkTunerSharing() {
        guard isGrabbingEPG, let grabbing = epgGrabTSID, !isTuning, let cur = currentChannel,
              let watching = scannedChannels.first(where: { $0.space == cur.space && $0.channel == cur.index })?.transportStreamID,
              watching != grabbing, passiveEPG.actualTransportStreamID == grabbing else { return }
        cancelEPGGrab()
        epgGrab?.error = "視聴中のチューナーが使われたため番組表の取得を中止しました (空きチューナーが必要です)"
        let service = selection?.serviceID
        currentChannel = nil
        tune(cur, service: service)
    }

    // MARK: - Persistence

    /// Reads, writes and removals of guide files, in order (a load never overtakes a save or a
    /// clear of the same file).
    static let epgFileQueue = DispatchQueue(label: "bonview.epg-files", qos: .utility)

    /// Modification date of each guide file when this process last read or wrote it
    /// (`epgFileQueue` only).
    private static var epgFileDates: [URL: Date] = [:]

    static func modificationDate(_ url: URL) -> Date? {
        // Not URL.resourceValues: those are cached on the URL.
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    /// Whether another process (`BonView --update-epg`) wrote `url` since this one last read or
    /// wrote it (`epgFileQueue` only).
    private static func changedElsewhere(_ url: URL) -> Bool {
        guard let date = modificationDate(url) else { return false }
        return epgFileDates[url] != date
    }

    /// Read-merge-write of a guide file, exclusive across processes (the app and `--update-epg`).
    static func withEPGFileLock<T>(_ body: () -> T) -> T {
        let dir = URL.applicationSupportDirectory.appendingPathComponent("BonView/EPG")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fd = open(dir.appendingPathComponent(".write.lock").path, O_CREAT | O_RDWR, 0o644)
        guard fd >= 0 else { return body() }
        defer { close(fd) }
        flock(fd, LOCK_EX)
        defer { flock(fd, LOCK_UN) }
        return body()
    }

    /// Empty guide for `profile`, dropping a load in flight and what the viewing stream collected
    /// so far (it may belong to the previous profile).
    func resetEPG(profile: UUID?) {
        epg = EPGStore()
        epgPending = EPGStore()
        epgUnsaved = EPGStore()
        epgDirty = false
        epgGrab = nil
        epgProfileID = profile
        epgLoaded = true
        epgLoadToken += 1
        // Not just the stream state: sections seen before would otherwise be skipped as duplicates
        // and the cleared guide would not fill again from the channel being watched.
        addLogos(passiveEPG.takeLogoUpdates())
        passiveEPG.resetAll()
    }

    func loadEPG(_ profile: ServerProfile) {
        resetEPG(profile: profile.id)
        epgLastGrab = Preferences.epgLastGrab(for: profile.id)
        epgSharedLastGrab = Preferences.epgSharedLastGrab(for: profile.id)
        epgLastAutoCheck = .distantPast
        epgLoaded = false
        let url = Preferences.epgURL(for: profile.id)
        let token = epgLoadToken
        Self.epgFileQueue.async { [weak self] in
            let result = Self.withEPGFileLock { Self.readEPG(url) }
            if case .stale = result {
                // Saved by an older text decoder (e.g. before gaiji support): drop it and re-grab.
                try? FileManager.default.removeItem(at: url)
            }
            DispatchQueue.main.async {
                guard let self, self.epgLoadToken == token else { return }
                self.epgLoaded = true
                switch result {
                case .stale:
                    Preferences.setEPGLastGrab(nil, for: profile.id)
                    Preferences.setEPGSharedLastGrab(nil, for: profile.id)
                    self.epgLastGrab = nil
                    self.epgSharedLastGrab = nil
                case .loaded(var store):
                    store.merge(self.epg)
                    self.epg = store
                case .none:
                    break
                }
            }
        }
    }

    enum EPGFile {
        case none, stale, loaded(EPGStore)
    }

    static func readEPG(_ url: URL) -> EPGFile {
        // Taken before reading: a write in between is seen as a change next time.
        let date = modificationDate(url)
        guard let data = try? Data(contentsOf: url) else { return .none }
        epgFileDates[url] = date
        do {
            var store = try JSONDecoder().decode(EPGStore.self, from: data)
            store.prune(before: Date().addingTimeInterval(-3 * 3600))
            return .loaded(store)
        } catch is EPGStore.StaleData {
            return .stale
        } catch {
            return .none
        }
    }

    func saveEPG() {
        guard epgDirty, let id = epgProfileID else { return }
        publishEPG(force: true)
        epgDirty = false
        epgLastSave = Date()
        let store = epg
        let unsaved = epgUnsaved
        epgUnsaved = EPGStore()
        let loaded = epgLoaded
        let url = Preferences.epgURL(for: id)
        let token = epgLoadToken
        Self.epgFileQueue.async { [weak self] in
            let merged: EPGStore? = Self.withEPGFileLock {
                // Not loaded yet (disconnected right after connecting), or written by
                // `--update-epg` since: keep what is on disk and add what this window collected.
                if !loaded || Self.changedElsewhere(url), case .loaded(var saved) = Self.readEPG(url) {
                    saved.merge(loaded ? unsaved : store)
                    Self.writeEPG(saved, to: url)
                    return loaded ? saved : nil
                }
                Self.writeEPG(store, to: url)
                return nil
            }
            guard let merged else { return }
            DispatchQueue.main.async { self?.adoptSavedEPG(merged, token: token) }
        }
    }

    /// Pick up guide data `BonView --update-epg` saved while the app is open.
    func reloadEPGIfChangedElsewhere() {
        guard epgLoaded, let id = epgProfileID else { return }
        let url = Preferences.epgURL(for: id)
        let token = epgLoadToken
        Self.epgFileQueue.async { [weak self] in
            guard Self.changedElsewhere(url),
                  case .loaded(let saved) = Self.withEPGFileLock({ Self.readEPG(url) }) else { return }
            DispatchQueue.main.async { self?.adoptSavedEPG(saved, token: token) }
        }
    }

    /// Replace `epg` with the saved guide plus what was collected since the last save.
    func adoptSavedEPG(_ saved: EPGStore, token: Int) {
        guard epgLoadToken == token else { return }
        var store = saved
        store.merge(epgUnsaved)
        epg = store
    }

    /// Add guide data to the saved guide of a profile that is not loaded.
    static func mergeIntoEPGFile(_ updates: EPGStore, for profile: UUID) {
        let url = Preferences.epgURL(for: profile)
        epgFileQueue.async {
            withEPGFileLock {
                var store = updates
                if case .loaded(var saved) = readEPG(url) {
                    saved.merge(updates)
                    store = saved
                }
                writeEPG(store, to: url)
            }
        }
    }

    /// Add another device's copy of a profile's guide (`CloudGuide`) to the saved file
    /// (`epgFileQueue` only). Returns what is now saved when that changed it.
    static func mergeSharedEPG(_ shared: EPGStore, for profile: UUID) -> EPGStore? {
        let url = Preferences.epgURL(for: profile)
        return withEPGFileLock {
            var store = EPGStore()
            if case .loaded(let saved) = readEPG(url) { store = saved }
            let before = store
            store.mergeShared(shared)
            store.prune(before: Date().addingTimeInterval(-3 * 3600))
            guard store != before else { return nil }
            writeEPG(store, to: url)
            return store
        }
    }

    static func writeEPG(_ store: EPGStore, to url: URL) {
        var store = store
        store.prune(before: Date().addingTimeInterval(-3 * 3600))
        guard let data = try? JSONEncoder().encode(store) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
        epgFileDates[url] = modificationDate(url)
    }

    func clearEPG() {
        guard let id = epgProfileID ?? currentProfile?.id else { return }
        cancelEPGGrab()
        resetEPG(profile: id)
        epgLastGrab = nil
        epgSharedLastGrab = nil
        Preferences.setEPGLastGrab(nil, for: id)
        Preferences.setEPGSharedLastGrab(nil, for: id)
        Self.removeEPGFile(for: id)
    }

    static func removeEPGFile(for profile: UUID) {
        let url = Preferences.epgURL(for: profile)
        epgFileQueue.async { try? FileManager.default.removeItem(at: url) }
    }
}

extension Preferences {
    /// ~/Library/Application Support/BonView/EPG/<profile>.json
    static func epgURL(for profile: UUID) -> URL {
        URL.applicationSupportDirectory.appendingPathComponent("BonView/EPG/\(profile.uuidString).json")
    }

    static func epgLastGrab(for profile: UUID) -> Date? {
        UserDefaults.standard.object(forKey: "epgLastGrab.\(profile)") as? Date
    }

    static func setEPGLastGrab(_ date: Date?, for profile: UUID) {
        UserDefaults.standard.set(date, forKey: "epgLastGrab.\(profile)")
    }

    /// The newest last grab another device shared through iCloud (`CloudGuide`; local).
    static func epgSharedLastGrab(for profile: UUID) -> Date? {
        UserDefaults.standard.object(forKey: "epgSharedLastGrab.\(profile)") as? Date
    }

    static func setEPGSharedLastGrab(_ date: Date?, for profile: UUID) {
        UserDefaults.standard.set(date, forKey: "epgSharedLastGrab.\(profile)")
    }
}
