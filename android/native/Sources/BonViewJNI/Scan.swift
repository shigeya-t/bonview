#if os(Android)
import BonDriver
import ChannelScan
import CoreSupport
import Dispatch
import FoundationEssentials
import TSCore

/// Channel scan and programme guide acquisition, as the Apple apps do them (`AppModel.startScan`,
/// `ProgramGuide.swift`): the scan retunes the viewing connection; the guide grab walks the
/// channels on a second connection with the lowest channel-lock priority.
extension Session {
    private static let grabQueue = DispatchQueue(label: "bonview.session.grab")

    // MARK: - Scan

    func startScan(spaces selected: [UInt32]) {
        let (d, gen, targets, id) = lock.withLock { () -> (BonDriver?, Int, [TuningSpace], Int) in
            guard scanner == nil else { return (nil, 0, [], 0) }
            scanCount += 1
            return (driver, generation, tuningSpaces.filter { selected.contains($0.index) }, scanCount)
        }
        guard let d, !targets.isEmpty else { return }
        // The scan retunes the server's tuners; a guide grab would fight it for them.
        cancelEPGGrab()
        let scanner = ChannelScanner()
        lock.withLock { self.scanner = scanner }
        update { s in
            s.scan = .init(id: id, total: targets.reduce(0) { $0 + $1.channels.count })
            s.current = nil
            s.tuning = false
            s.locked = false
            s.services = []
            s.selectedService = nil
            s.present = nil
            s.following = nil
        }
        player.stop()
        router.set { scanner.feed($0) }
        let player = self.player, passive = passiveEPG
        driverQueue.async { [weak self] in
            let found = scanner.scan(d, spaces: targets) { ev in
                self?.update { s in
                    switch ev {
                    case .started(let ch, let i, let total):
                        s.scan?.index = i
                        s.scan?.total = total
                        s.scan?.current = ch.name
                    case .found(let c):
                        s.scan?.found.append(c)
                    case .empty:
                        break
                    }
                }
            }
            self?.router.set { player.feed($0); passive.feed($0) }
            guard let self else { return }
            let current = self.lock.withLock { () -> Bool in
                defer { self.scanner = nil }
                return self.generation == gen
            }
            // A lost connection stops the scan like a cancel: the app keeps the saved result.
            self.update { s in
                guard var scan = s.scan else { return }
                scan.running = false
                scan.index = scan.total
                scan.current = ""
                scan.found = found
                scan.cancelled = scanner.isCancelled || scanner.failure != nil || !current
                scan.error = scanner.failure.map { "\($0)" }
                s.scan = scan
            }
        }
    }

    func cancelScan() {
        lock.withLock { scanner }?.cancel()
    }

    // MARK: - Channel list

    struct Channels: Decodable {
        var scan: [ScannedChannel]
        var visible: [String]
    }

    func setChannels(_ json: [UInt8]) {
        guard let c = try? JSONDecoder().decode(Channels.self, from: Data(json)) else { return }
        lock.withLock {
            scannedChannels = c.scan
            visibleEntries = c.visible
        }
    }

    /// Physical channels to visit: those of the visible channel list entries, in list order,
    /// each limited to its visible services (hidden sub-channels often carry no schedule).
    private func epgChannels() -> [ScannedChannel] {
        let (scan, visible) = lock.withLock { (scannedChannels, visibleEntries) }
        let shown = Set(visible)
        return ChannelEntry.channels(of: ChannelEntry.entries(of: scan, order: visible).filter { shown.contains($0.id) })
    }

    // MARK: - Programme guide grab

    /// What the app sends to start a grab (`NativeCore.startEpgGrab`).
    struct GrabRequest: Decodable {
        /// Another server profile: a BonDriver that may receive bands the current one does not.
        struct Other: Decodable {
            var name: String
            var server: ServerDescription
            var scan: [ScannedChannel]
            var order: [String]
            var hidden: [String]
            /// Its last full grab is old enough (always, for a grab the user started).
            var due: Bool
        }
        /// Automatic: say nothing when there is nothing to do.
        var auto = false
        var currentDue = true
        /// Same server first, as in the Apple apps.
        var others: [Other] = []

        init() {}

        private enum CodingKeys: String, CodingKey { case auto, currentDue, others }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            auto = try c.decodeIfPresent(Bool.self, forKey: .auto) ?? false
            currentDue = try c.decodeIfPresent(Bool.self, forKey: .currentDue) ?? true
            others = try c.decodeIfPresent([Other].self, forKey: .others) ?? []
        }
    }

    /// One BonDriver a grab walks.
    struct GrabJob {
        var name: String
        var server: ServerDescription
        var channels: [ScannedChannel]
        var isCurrent: Bool
    }

    /// The current BonDriver's channels, then other profiles' BonDrivers for the bands the
    /// current one does not receive (`EPGGrabPlan.otherBands`, as `AppModel.epgGrabJobs`).
    private func grabJobs(_ req: GrabRequest, current server: ServerDescription) -> [GrabJob] {
        let current = epgChannels()
        var jobs: [GrabJob] = []
        if req.currentDue, !current.isEmpty {
            jobs.append(GrabJob(name: "", server: server, channels: current, isCurrent: true))
        }
        let candidates = req.others.indices.map { i -> (id: Int, channels: [ScannedChannel]) in
            let o = req.others[i], hidden = Set(o.hidden)
            return (i, ChannelEntry.channels(of: ChannelEntry.entries(of: o.scan, order: o.order).filter { !hidden.contains($0.id) }))
        }
        for (i, channels) in EPGGrabPlan.otherBands(current: current, candidates: candidates) where req.others[i].due {
            let o = req.others[i]
            guard o.server.id != nil, o.server.id != server.id else { continue }
            jobs.append(GrabJob(name: o.name, server: o.server, channels: channels, isCurrent: false))
        }
        return jobs
    }

    func startEPGGrab(_ json: [UInt8]) {
        let req = (try? JSONDecoder().decode(GrabRequest.self, from: Data(json))) ?? GrabRequest()
        guard let server = lock.withLock({ grabRun == nil && scanner == nil && driver != nil ? self.server : nil }) else { return }
        let jobs = grabJobs(req, current: server)
        if jobs.isEmpty && req.auto { return }
        let run = GrabRun()
        guard let id = lock.withLock({ () -> Int? in
            guard grabRun == nil, scanner == nil, driver != nil else { return nil }
            grabCount += 1
            if !jobs.isEmpty { grabRun = run }
            return grabCount
        }) else { return }
        guard !jobs.isEmpty else {
            update { $0.grab = .init(id: id, running: false, error: "チャンネルスキャンを行ってください") }
            return
        }
        update { $0.grab = .init(id: id, total: jobs.reduce(0) { $0 + $1.channels.count }, current: "接続中…") }
        Self.grabQueue.async { [weak self] in
            var offset = 0
            var done: [String] = []
            var error: String?, warning: String?
            var cancelled = false
            for job in jobs {
                guard !run.isCancelled else { cancelled = true; break }
                let base = offset
                let r = Self.runGrab(job, run: run) { ev in self?.handleGrabEvent(ev, id: id, offset: base, profile: job.server.id) }
                offset += job.channels.count
                cancelled = cancelled || r.cancelled
                if r.failure == nil && !r.cancelled && !r.allLocked {
                    if let p = job.server.id { done.append(p) }
                } else if job.isCurrent {
                    error = r.failure ?? (r.allLocked ? Self.allLockedMessage : nil)
                } else if !r.cancelled {
                    warning = "\(job.name): \(r.failure ?? Self.allLockedMessage)"
                }
            }
            guard let self else { return }
            self.guide.queue.async {
                // Updates handed out before the end are merged first (same queue).
                self.guide.flushGrab()
            }
            self.lock.withLock {
                if self.grabRun === run { self.grabRun = nil; self.grabbingTSID = nil }
            }
            self.update { s in
                guard var g = s.grab, g.id == id else { return }
                g.running = false
                g.index = g.total
                g.current = ""
                g.cancelled = g.cancelled || cancelled
                g.error = g.error ?? error
                g.warning = warning
                g.done = done
                g.succeeded = g.error == nil && !g.cancelled
                s.grab = g
            }
        }
    }

    private static let allLockedMessage = "空きチューナーがないため、チャンネルを切り替えられませんでした"

    /// Blocking: one BonDriver's grab on its own connection, with the lowest channel-lock
    /// priority so it never takes the tuner from a viewer.
    private static func runGrab(_ job: GrabJob, run: GrabRun, onEvent: (EPGGrabber.Event) -> Void)
        -> (failure: String?, cancelled: Bool, allLocked: Bool) {
        var server = job.server
        server.proxy?.channelLock = 0
        let grabber = EPGGrabber()
        guard run.begin(grabber) else { return (nil, true, false) }
        var failure: String?
        var locked = 0
        let lost = Lock()
        var lostError: String?
        do {
            let d = try server.makeDriver()
            defer { d.release() }
            d.tsHandler = { grabber.feed($0) }
            d.errorHandler = { e in
                lost.withLock { lostError = lostError ?? e.description }
                grabber.cancel()
            }
            try d.openTuner()
            try grabber.grab(d, channels: job.channels) { ev in
                if case .locked = ev { locked += 1 }
                onEvent(ev)
            }
        } catch {
            failure = "\(error)"
        }
        // A lost connection stops the grab like a cancel, but is reported as an error.
        failure = failure ?? lost.withLock { lostError }
        return (failure, grabber.isCancelled && failure == nil, locked > 0 && locked == job.channels.count)
    }

    private func handleGrabEvent(_ ev: EPGGrabber.Event, id: Int, offset: Int, profile: String?) {
        switch ev {
        case .updates(let u):
            guide.queue.async { [guide] in guide.mergeGrab(u, profile: profile) }
        case .logos(let l):
            if logos.merge(l) { update { $0.logoVersion += 1 } }
        case .started(let ch, let i, _):
            lock.withLock { grabbingTSID = ch.transportStreamID }
            update { s in
                guard s.grab?.id == id else { return }
                s.grab?.index = offset + i
                s.grab?.current = ch.services.first?.displayName ?? ch.channelName
            }
        case .skipped, .locked, .finished:
            break
        }
    }

    func cancelEPGGrab() {
        let run = lock.withLock { () -> GrabRun? in
            defer { grabRun = nil; grabbingTSID = nil }
            return grabRun
        }
        guard let run else { return }
        run.cancel()
        update { s in
            s.grab?.running = false
            s.grab?.cancelled = true
        }
    }

    func clearEPG() {
        cancelEPGGrab()
        passiveEPG.resetAll()
        guide.clear()
    }

    // MARK: - Every second (guide queue)

    func tick() {
        guide.merge(passiveEPG.takeUpdates())
        if guide.takeChange() {
            let end = guide.lastEnd?.timeIntervalSince1970
            update { s in
                s.epgVersion += 1
                s.epgLastEnd = end
            }
        }
        guide.saveIfDue()
        if logos.merge(passiveEPG.takeLogoUpdates()) { update { $0.logoVersion += 1 } }
        logos.saveIfDue()
        let hasLogos = logos.hasLogos
        if snapshot.hasLogos != hasLogos { update { $0.hasLogos = hasLogos } }
        if let d = lock.withLock({ driver }) {
            let level = d.signalLevel
            if snapshot.signal != level { update { $0.signal = level } }
        }
        checkTunerSharing()
    }

    /// With a single tuner (or equal channel-lock priorities) the server may move the viewer's
    /// tuner when the grab's connection changes channel. If the stream being watched turns into
    /// the channel being grabbed, stop grabbing and tune back.
    private func checkTunerSharing() {
        let s = snapshot
        guard let grabbing = lock.withLock({ grabbingTSID }), !s.tuning, let cur = s.current,
              let watching = lock.withLock({ scannedChannels.first { $0.space == cur.space && $0.channel == cur.index } })?.transportStreamID,
              watching != grabbing, passiveEPG.actualTransportStreamID == grabbing else { return }
        cancelEPGGrab()
        update { $0.grab?.error = EPGGrabber.tunerTakenMessage }
        let service = s.selectedService
        update { $0.current = nil }
        tune(space: cur.space, channel: cur.index, service: service)
    }
}
/// A guide grab walking one BonDriver after another; a cancel stops the one running and the rest.
final class GrabRun: @unchecked Sendable {
    private let lock = Lock()
    private var cancelled = false
    private var grabber: EPGGrabber?

    /// False once cancelled.
    func begin(_ g: EPGGrabber) -> Bool {
        lock.withLock {
            guard !cancelled else { return false }
            grabber = g
            return true
        }
    }

    func cancel() {
        lock.withLock { () -> EPGGrabber? in
            cancelled = true
            return grabber
        }?.cancel()
    }

    var isCancelled: Bool { lock.withLock { cancelled } }
}
#endif
