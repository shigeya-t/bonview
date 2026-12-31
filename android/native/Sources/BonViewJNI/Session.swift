#if os(Android)
import BonDriver
import CBonViewJNI
import ChannelScan
import CoreSupport
import Dispatch
import FoundationEssentials
import PlaybackCore
import TSCore

/// What the app sends to connect: the kind of server and its settings, as in the Apple apps'
/// `ServerProfile`. `proxy` and `tunnel` decode with the same defaults as there.
struct ServerDescription: Decodable {
    enum Kind: String, Decodable { case proxy, tunnel }
    /// The app's profile ID: names the programme guide file.
    var id: String?
    var kind: Kind
    var proxy: ProxyConfig?
    var tunnel: TunnelConfig?

    func makeDriver() throws -> BonDriver {
        switch kind {
        case .proxy: try ProxyClient.connect(config: proxy ?? ProxyConfig())
        case .tunnel: try TunnelClient.connect(config: tunnel ?? TunnelConfig())
        }
    }
}

/// What the app shows, polled as JSON (`version` grows with every change).
struct SessionState: Encodable {
    struct Space: Encodable {
        var index: UInt32
        var name: String
        var channels: [Channel]
    }
    struct Channel: Encodable {
        var space: UInt32
        var index: UInt32
        var name: String
    }
    struct Service: Encodable {
        var id: UInt16
        var name: String
        var isOneSeg: Bool
        /// Offered as a service button (TV / radio, not one-seg, data or unnamed engineering services).
        var isViewable: Bool
    }
    struct Event: Encodable {
        struct Item: Encodable {
            var heading: String
            var text: String
        }
        var id: UInt16
        var title: String
        var text: String
        /// Unix seconds.
        var start: Double?
        var duration: Double?
        var genre: UInt8?
        var extended: [Item]
    }
    struct Status: Encodable {
        var bitrateMbps = 0.0
        var errorPackets: Int64 = 0
        var continuityErrors: Int64 = 0
        var scrambled = false
        var bufferedSeconds = 0.0
        var videoCodec = ""
        var audioCodec = ""
        var dualMono = false
        var packets: Int64 = 0
        var scrambledPackets: Int64 = 0
    }

    /// Where the recorded TS is (`TSFileProgress`).
    struct File: Encodable {
        var position: Double
        /// Not known (yet): it can't be sought in.
        var duration: Double?
        var isPaused: Bool
        var scanSpeed: Int
    }

    var version: Int64 = 0
    /// idle, connecting, connected, failed, or file (a recorded TS open, playing or paused: FilePlayback.swift)
    var connection = "idle"
    /// Which connection `connection` "connected" is about (the session's `generation`), else 0. The app
    /// polls the state, so a quick reconnect can go from connected to connected between two polls:
    /// only this number tells it that the connection is a new one.
    var connectionID = 0
    var error: String?
    /// The file open while `connection` is "file".
    var fileName: String?
    var file: File?
    var tunerName = ""
    var spaces: [Space] = []
    var current: Channel?
    var tuning = false
    var locked = false
    var services: [Service] = []
    var selectedService: UInt16?
    var audioCount = 0
    /// Names of the selected service's audio streams with their codec, as in the Apple apps:
    /// from the present programme's audio component descriptors, else 音声N.
    var audioLabels: [String] = []
    /// 二重音声 choices by `DualMonoMode` raw value (主+副, 主, 副): the languages when the EIT gives them.
    var dualMonoLabels: [String] = []
    var present: Event?
    var following: Event?
    var status = Status()
    var videoWidth = 0
    var videoHeight = 0
    /// Signal level from the server (dB), updated every second.
    var signal: Float = 0
    /// Grows when the caption or superimpose plane changed: fetch `captionsJSON` again.
    var captionVersion = 0
    /// The programme on air has captions (not just a caption stream in the PMT).
    var hasCaptions = false
    /// Caption languages (ISO 639-2 codes) from the management data.
    var captionLanguages: [String] = []
    /// Grows when broadcaster logos arrived.
    var logoVersion = 0
    /// Some broadcaster logo is known (lists then keep space for them).
    var hasLogos = false
    /// The latest (or running) channel scan.
    var scan: ScanState?
    /// The latest (or running) programme guide grab.
    var grab: GrabState?
    /// Grows when the programme guide changed (at most every few seconds): query it again.
    var epgVersion = 0
    /// End of the last programme in the guide (Unix seconds).
    var epgLastEnd: Double?

    struct ScanState: Encodable {
        var id: Int
        var running = true
        var index = 0
        var total = 0
        var current = ""
        var cancelled = false
        var error: String?
        /// Channels found so far, in scan order.
        var found: [ScannedChannel] = []
    }

    struct GrabState: Encodable {
        var id: Int
        var running = true
        var index = 0
        var total = 0
        var current = ""
        var cancelled = false
        var error: String?
        /// Finished without error or cancel.
        var succeeded = false
        /// Profiles whose BonDriver was walked completely: the app records their last full grab.
        var done: [String] = []
        /// Another profile's BonDriver failed (not an error: the current one's grab went on).
        var warning: String?
    }
}

/// One app's connection to a server and its player. The app talks to it through the C functions
/// in Exports.swift: BonDriver calls run on `driverQueue`, the player's callbacks on `stateQueue`,
/// drawing on the GL thread.
final class Session: @unchecked Sendable {
    let player = AndroidPlayer(callbackQueue: DispatchQueue(label: "bonview.session.state"))
    let driverQueue = DispatchQueue(label: "bonview.session.driver")
    let lock = Lock()
    private var state = SessionState()
    var driver: BonDriver?
    /// The connected server: the programme guide grab opens a second connection to it.
    var server: ServerDescription?
    /// The recorded TS that is open (FilePlayback.swift).
    var filePlayer: AndroidFilePlayer?
    var tuningSpaces: [TuningSpace] = []
    /// Bumped by connect / disconnect: work for an older connection is dropped.
    var generation = 0
    private var latestTune = 0
    /// Last service watched per channel ("space-channel"), for this session's life.
    private var lastServices: [String: UInt16] = [:]
    /// What the audio labels and `hasCaptions` are made from (changed inside `update`, so under `lock`).
    private var selection: StreamSelection?
    private var presentEvent: EventInfo?
    private var receivingCaptions = false

    let router = TSRouter()
    /// Programme guide data from the stream being watched.
    let passiveEPG = EPGCollector()
    let guide: GuideStore
    // Scan and grab (Scan.swift); `lock`.
    var scanner: ChannelScanner?
    var scanCount = 0
    var grabRun: GrabRun?
    var grabCount = 0
    /// Transport stream the guide grab is on (for the tuner sharing check).
    var grabbingTSID: UInt16?
    /// The saved scan and the visible channel list entries in order (from the app).
    var scannedChannels: [ScannedChannel] = []
    var visibleEntries: [String] = []
    private var timer: DispatchSourceTimer?
    /// Broadcaster logos of all servers.
    let logos: LogoFile
    // Shown caption planes; `lock`.
    private var caption = CaptionFrame()
    private var superimpose = CaptionFrame()

    init(storage: String) {
        guide = GuideStore(directory: storage + "/EPG")
        logos = LogoFile(path: storage + "/Logos.json")
        let player = self.player, passive = passiveEPG
        router.set { player.feed($0); passive.feed($0) }
        player.onServicesChanged = { [weak self] services in
            self?.update { s in
                s.services = services.map { .init(id: $0.serviceID, name: $0.displayName, isOneSeg: $0.isOneSeg,
                                               isViewable: $0.isViewable) }
            }
        }
        player.onSelectionChanged = { [weak self] sel in
            guard let self else { return }
            self.update { s in
                s.selectedService = sel?.serviceID
                s.audioCount = sel?.audioStreams.count ?? 0
                if let sel, let ch = s.current { self.lastServices["\(ch.space)-\(ch.index)"] = sel.serviceID }
                self.selection = sel
                self.updateAudioLabels(&s)
                self.updateHasCaptions(&s)
            }
        }
        player.onEventChanged = { [weak self] present, following in
            guard let self else { return }
            self.update { s in
                s.present = present.map(Self.event)
                s.following = following.map(Self.event)
                self.presentEvent = present
                self.updateAudioLabels(&s)
                self.updateHasCaptions(&s)
            }
        }
        player.onStatus = { [weak self] st in
            guard let self else { return }
            self.update { s in
                self.receivingCaptions = st.isReceivingCaptions
                self.updateHasCaptions(&s)
                s.status = .init(bitrateMbps: st.bitrateMbps, errorPackets: st.errorPackets, continuityErrors: st.continuityErrors,
                                 scrambled: st.isScrambled, bufferedSeconds: st.bufferedSeconds, videoCodec: st.videoCodec,
                                 audioCodec: st.audioCodec, dualMono: st.isDualMono, packets: st.packets,
                                 scrambledPackets: st.scrambledPackets)
            }
        }
        player.onCaption = { [weak self] frame in
            guard let self else { return }
            self.lock.withLock { self.caption = frame }
            self.update { $0.captionVersion += 1 }
        }
        player.onSuperimpose = { [weak self] frame in
            guard let self else { return }
            self.lock.withLock { self.superimpose = frame }
            self.update { $0.captionVersion += 1 }
        }
        player.onCaptionLanguages = { [weak self] languages in
            self?.update { $0.captionLanguages = languages.map(\.code) }
        }
        player.onVideoSizeChanged = { [weak self] size in
            self?.update { s in
                s.videoWidth = size.width
                s.videoHeight = size.height
            }
        }
        let t = DispatchSource.makeTimerSource(queue: guide.queue)
        t.schedule(deadline: .now() + 1, repeating: 1)
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume()
        timer = t
    }

    private static func event(_ e: EventInfo) -> SessionState.Event {
        .init(id: e.eventID, title: e.title, text: e.text, start: e.start?.timeIntervalSince1970, duration: e.duration,
              genre: e.genre, extended: e.extended.map { .init(heading: $0.heading, text: $0.text) })
    }

    /// Called inside `update`.
    private func updateHasCaptions(_ s: inout SessionState) {
        s.hasCaptions = selection?.hasCaptions(in: presentEvent, receiving: receivingCaptions) ?? false
    }

    /// Called inside `update`.
    private func updateAudioLabels(_ s: inout SessionState) {
        let streams = selection?.audioStreams ?? []
        let components = presentEvent?.audioComponents ?? []
        s.audioLabels = zip(AudioComponent.labels(for: streams, components: components), streams).map { "\($0) (\($1.codecName))" }
        let languages = AudioComponent.dualMonoNames(of: selection?.audio, in: components)
        s.dualMonoLabels = DualMonoMode.allCases.map { $0.label(languages: languages) }
    }

    func update(_ body: (inout SessionState) -> Void) {
        lock.withLock {
            body(&state)
            state.version += 1
        }
    }

    func stateJSON(since version: Int64) -> [UInt8]? {
        let s = lock.withLock { state.version > version ? state : nil }
        guard let s else { return nil }
        return (try? JSONEncoder().encode(s)).map { Array($0) }
    }

    // MARK: - Connection

    func connect(_ json: [UInt8]) {
        let description: ServerDescription
        do {
            description = try JSONDecoder().decode(ServerDescription.self, from: Data(json))
        } catch {
            update { $0.connection = "failed"; $0.error = "サーバーの設定を読めません: \(error)" }
            return
        }
        disconnect()
        let gen = lock.withLock { generation }
        update { $0.connection = "connecting"; $0.error = nil }
        if guide.profile != description.id {
            // Not the guide of the previous server: what the stream collected so far goes too.
            passiveEPG.resetAll()
            guide.load(profile: description.id)
        }
        let router = self.router
        driverQueue.async { [weak self] in
            do {
                let d = try description.makeDriver()
                d.tsHandler = { router.feed($0) }
                d.errorHandler = { [weak self] err in self?.failed(err.description, generation: gen) }
                try d.openTuner()
                let spaces = d.enumerateChannels()
                let tunerName = d.tunerName
                var current = false
                // In one step: a disconnect in between would leave this driver behind as the next connection's.
                self?.update { s in
                    guard let self, self.generation == gen else { return }
                    current = true
                    self.driver = d
                    self.server = description
                    self.tuningSpaces = spaces
                    s.connection = "connected"
                    s.connectionID = gen
                    s.tunerName = tunerName
                    s.spaces = spaces.map { sp in
                        .init(index: sp.index, name: sp.name, channels: sp.channels.map { .init(space: $0.space, index: $0.index, name: $0.name) })
                    }
                }
                if !current { d.release() }
            } catch {
                self?.failed(String(describing: error), generation: gen)
            }
        }
    }

    private func failed(_ message: String, generation gen: Int) {
        guard lock.withLock({ generation == gen }) else { return }
        disconnect()
        update { $0.connection = "failed"; $0.error = message }
    }

    func disconnect() {
        let (d, scanner, file) = lock.withLock {
            generation += 1
            defer { driver = nil; server = nil; filePlayer = nil }
            return (driver, self.scanner, filePlayer)
        }
        file?.stop()
        scanner?.cancel()
        cancelEPGGrab()
        guide.save()
        let logos = self.logos
        guide.queue.async { logos.save() }
        if let d { driverQueue.async { d.release() } }
        player.stop()
        lock.withLock {
            caption = CaptionFrame()
            superimpose = CaptionFrame()
        }
        update { s in
            let error = s.error, failed = s.connection == "failed"
            let epgVersion = s.epgVersion, lastEnd = s.epgLastEnd
            let captionVersion = s.captionVersion, logoVersion = s.logoVersion, hasLogos = s.hasLogos
            s = SessionState(version: s.version)
            s.epgVersion = epgVersion
            s.epgLastEnd = lastEnd
            s.captionVersion = captionVersion + 1 // the planes were cleared
            s.logoVersion = logoVersion
            s.hasLogos = hasLogos
            if failed { s.connection = "failed"; s.error = error }
        }
    }

    // MARK: - Tuning

    func tune(space: UInt32, channel: UInt32, service: UInt16?) {
        let (d, gen, tuneID, current) = lock.withLock { () -> (BonDriver?, Int, Int, SessionState.Channel?) in
            latestTune += 1
            return (scanner == nil ? driver : nil, generation, latestTune, state.current)
        }
        guard let d else { return }
        if let service, current?.space == space, current?.index == channel, !lock.withLock({ state.tuning || state.locked }) {
            selectService(service) // same physical channel
            return
        }
        let name = lock.withLock { state.spaces.first { $0.index == space }?.channels.first { $0.index == channel }?.name } ?? ""
        let preferred = service ?? lock.withLock { lastServices["\(space)-\(channel)"] }
        update { s in
            s.current = .init(space: space, index: channel, name: name)
            s.tuning = true
            s.locked = false
            s.services = []
            s.selectedService = nil
            s.present = nil
            s.following = nil
        }
        let player = self.player, passive = passiveEPG
        driverQueue.async { [weak self] in
            guard let self, self.lock.withLock({ self.latestTune == tuneID && self.generation == gen }) else { return }
            let result = Result { try d.setChannel(space: space, channel: channel) }
            if case .success(.tuned) = result {
                player.reset()
                player.selectService(preferred)
                passive.resetStream()
            }
            guard self.lock.withLock({ self.latestTune == tuneID && self.generation == gen }) else { return }
            switch result {
            case .success(.tuned): self.update { $0.tuning = false }
            case .success(.locked): self.update { $0.tuning = false; $0.locked = true }
            case .failure(let e): self.failed(String(describing: e), generation: gen)
            }
        }
    }

    func selectService(_ id: UInt16) {
        player.selectService(id)
    }

    func selectAudio(_ index: Int) {
        player.selectAudio(index: index)
    }

    func selectCaptionLanguage(_ index: Int) {
        player.selectCaptionLanguage(index: index)
    }

    func setDualMono(_ mode: DualMonoMode) {
        player.setDualMono(mode)
    }

    func setDeinterlace(_ mode: DeinterlaceMode) {
        player.setDeinterlace(mode)
    }

    /// The caption and superimpose planes shown now, as JSON (`CaptionPayload`).
    func captionsJSON() -> [UInt8]? {
        let (c, s) = lock.withLock { (caption, superimpose) }
        return (try? JSONEncoder().encode(CaptionPayload(caption: .init(c), superimpose: .init(s)))).map { Array($0) }
    }

    func setVolume(_ volume: Float, muted: Bool) {
        player.presenter.volume = volume
        player.presenter.isMuted = muted
    }

    // MARK: - Drawing (GL thread)

    private var renderer: OpaquePointer?
    private var uploaded = -1

    func glReset() {
        // The old context is gone with its objects: free the renderer without deleting them.
        bvgl_forget(renderer)
        renderer = nil
        uploaded = -1
    }

    func glDraw(width: Int32, height: Int32) {
        if renderer == nil { renderer = bvgl_create() }
        // The picture reaches the screen about a refresh after it is drawn.
        if let shown = player.presenter.pictureForDisplay(ahead: 1.0 / 60), shown.sequence != uploaded {
            show(shown.picture)
            uploaded = shown.sequence
        } else if player.presenter.currentFrame() == nil, uploaded != -1 {
            // Cleared (disconnected): show black.
            bvgl_destroy(renderer)
            renderer = bvgl_create()
            uploaded = -1
        }
        bvgl_draw(renderer, width, height)
    }

    private func show(_ picture: VideoPicture) {
        let f = picture.frame
        let matrix: Int32 = switch f.matrix {
        case .bt601: Int32(BV_MATRIX_BT601)
        case .bt709: Int32(BV_MATRIX_BT709)
        case .bt2020: Int32(BV_MATRIX_BT2020)
        }
        let field: Int32 = switch picture.field {
        case nil: Int32(BV_FIELD_NONE)
        case .top: Int32(BV_FIELD_TOP)
        case .bottom: Int32(BV_FIELD_BOTTOM)
        }
        var current = BVFrame(f)
        // The frames (and their planes) live as long as `picture`.
        withExtendedLifetime(picture) {
            withOptionalPointer(picture.previous.map { BVFrame($0) }) { previous in
                withOptionalPointer(picture.next.map { BVFrame($0) }) { next in
                    bvgl_show(renderer, &current, previous, next, field, picture.isSecondField,
                              Int32(picture.displayWidth), matrix, f.isFullRange)
                }
            }
        }
    }

    private func withOptionalPointer(_ frame: BVFrame?, _ body: (UnsafePointer<BVFrame>?) -> Void) {
        if let frame { withUnsafePointer(to: frame) { body($0) } } else { body(nil) }
    }

    /// The current state (a copy).
    var snapshot: SessionState { lock.withLock { state } }

    deinit {
        // Not on the GL thread (no context): the renderer's GL objects go with the surface's context.
        bvgl_forget(renderer)
        timer?.cancel()
        lock.withLock { generation += 1 }
        if let d = driver { d.release() }
    }
}

private extension BVFrame {
    init(_ f: VideoFrame) {
        self.init(id: f.id, plane: (f.plane(0), f.plane(1), f.plane(2)),
                  stride: (Int32(f.stride(0)), Int32(f.stride(1)), Int32(f.stride(2))),
                  width: Int32(f.width), height: Int32(f.height))
    }
}
#endif
