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
        var order: [String] = []
        var byID: [String: ScannedChannel] = [:]
        let channels = Dictionary(scan.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for entry in visible {
            // "<space>-<channel>-<sid>"
            guard let dash = entry.lastIndex(of: "-"), let sid = UInt16(entry[entry.index(after: dash)...]),
                  let ch = channels[String(entry[..<dash])],
                  let service = ch.services.first(where: { $0.serviceID == sid && $0.isViewable }) else { continue }
            if byID[ch.id] == nil {
                order.append(ch.id)
                var c = ch
                c.services = []
                byID[ch.id] = c
            }
            byID[ch.id]!.services.append(service)
        }
        return order.compactMap { byID[$0] }
    }

    // MARK: - Programme guide grab

    func startEPGGrab() {
        let channels = epgChannels()
        let (connected, id) = lock.withLock { () -> (ServerDescription?, Int) in
            guard grabber == nil, scanner == nil, driver != nil else { return (nil, 0) }
            grabCount += 1
            return (self.server, grabCount)
        }
        guard var background = connected else { return }
        guard !channels.isEmpty else {
            update { $0.grab = .init(id: id, running: false, error: "チャンネルスキャンを行ってください") }
            return
        }
        // Never take the tuner from a viewer.
        background.proxy?.channelLock = 0
        let server = background
        let grabber = EPGGrabber()
        lock.withLock { self.grabber = grabber }
        update { $0.grab = .init(id: id, total: channels.count, current: "接続中…") }
        Self.grabQueue.async { [weak self] in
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
                try grabber.grab(d, channels: channels) { ev in
                    if case .locked = ev { locked += 1 }
                    self?.handleGrabEvent(ev, id: id)
                }
            } catch {
                failure = "\(error)"
            }
            failure = failure ?? lost.withLock { lostError }
            let cancelled = grabber.isCancelled && failure == nil
            let allLocked = locked > 0 && locked == channels.count
            guard let self else { return }
            self.guide.queue.async {
                // Updates handed out before the end are merged first (same queue).
                self.guide.save()
            }
            self.lock.withLock {
                if self.grabber === grabber { self.grabber = nil; self.grabbingTSID = nil }
            }
            self.update { s in
                guard var g = s.grab, g.id == id else { return }
                g.running = false
                g.index = g.total
                g.current = ""
                g.cancelled = g.cancelled || cancelled
                if g.error == nil {
                    g.error = failure ?? (allLocked ? "空きチューナーがないため、チャンネルを切り替えられませんでした" : nil)
                }
                g.succeeded = g.error == nil && !g.cancelled
                s.grab = g
            }
        }
    }

    private func handleGrabEvent(_ ev: EPGGrabber.Event, id: Int) {
        switch ev {
        case .updates(let u):
            guide.queue.async { [guide] in guide.merge(u) }
        case .logos(let l):
            if logos.merge(l) { update { $0.logoVersion += 1 } }
        case .started(let ch, let i, _):
            lock.withLock { grabbingTSID = ch.transportStreamID }
            update { s in
                guard s.grab?.id == id else { return }
                s.grab?.index = i
                s.grab?.current = ch.services.first?.displayName ?? ch.channelName
            }
        case .skipped:
            update { s in if s.grab?.id == id { s.grab?.completeChannels += 1 } }
        case .locked:
            update { s in if s.grab?.id == id { s.grab?.lockedChannels += 1 } }
        case .finished(_, let complete):
            if complete { update { s in if s.grab?.id == id { s.grab?.completeChannels += 1 } } }
        }
    }

    func cancelEPGGrab() {
        let g = lock.withLock { () -> EPGGrabber? in
            defer { grabber = nil; grabbingTSID = nil }
            return grabber
        }
        guard let g else { return }
        g.cancel()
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
        update { $0.grab?.error = "視聴中のチューナーが使われたため番組表の取得を中止しました（空きチューナーが必要です）" }
        let service = s.selectedService
        update { $0.current = nil }
        tune(space: cur.space, channel: cur.index, service: service)
    }
}
#endif
