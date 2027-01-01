#if os(macOS)
import AppKit
#endif
import BonDriver
import ChannelScan
import CoreGraphics
import Foundation
import MediaCore
import Observation
import os
import TSCore

/// Application state. Mutated on the main thread only; BonDriver calls run on `driverQueue`.
@Observable
final class AppModel {
    enum ConnectionState: Equatable {
        case idle
        case connecting
        case connected
        case playingFile(String)
        case failed(String)
    }

    // MARK: Profiles
    var profiles: [ServerProfile] = Preferences.loadProfiles() {
        didSet {
            // Edits of existing servers (every keystroke in the editor) are saved — and sent to iCloud —
            // once typing pauses; servers added, removed or reordered are saved at once.
            if applyingCloudProfiles {
                // Already in UserDefaults (from iCloud): nothing to save, nothing edited here.
            } else if oldValue.map(\.id) == profiles.map(\.id) {
                for (old, new) in zip(oldValue, profiles) where old != new { editedProfileIDs.insert(new.id) }
                scheduleProfilesSave()
            } else {
                saveProfilesNow()
            }
            let removed = Set(oldValue.map(\.id)).subtracting(profiles.map(\.id))
            if !removed.isEmpty { profilesRemoved(removed) }
        }
    }
    @ObservationIgnored private var pendingProfilesSave: DispatchWorkItem?
    /// Servers edited here since the last save (their edits win over iCloud until then).
    @ObservationIgnored private var editedProfileIDs: Set<UUID> = []
    @ObservationIgnored private var applyingCloudProfiles = false

    private func scheduleProfilesSave() {
        pendingProfilesSave?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.saveProfilesNow() }
        pendingProfilesSave = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: item)
    }

    /// Writes the server list now (also called before the app quits or moves to the background).
    func saveProfilesNow() {
        pendingProfilesSave?.cancel()
        pendingProfilesSave = nil
        editedProfileIDs = []
        Preferences.saveProfiles(profiles)
    }
    var currentProfileID: UUID? = Preferences.currentProfileID {
        didSet { Preferences.currentProfileID = currentProfileID }
    }
    var currentProfile: ServerProfile? { profiles.first { $0.id == currentProfileID } ?? profiles.first }

    // MARK: Tuner
    var state: ConnectionState = .idle
    var spaces: [TuningSpace] = []
    var currentChannel: TuningSpace.Channel?
    var isTuning = false
    var channelLocked = false
    var signalLevel: Float = 0

    // MARK: Channel scan
    /// Scan result of the current profile (empty = never scanned → list physical channels).
    var scannedChannels: [ScannedChannel] = []
    var showScanSheet = false
    var scan: ScanProgress? {
        didSet {
            let running = scan.map { !$0.finished } ?? false
            if isScanning != running { isScanning = running }
        }
    }
    /// Changes only when a scan starts or ends, unlike `scan` (progress); the menu bar reads it
    /// (see `isDualMono`).
    private(set) var isScanning = false

    struct ScanProgress: Equatable {
        var index = 0
        var total = 0
        var current = ""
        var found: [ScannedChannel] = []
        var finished = false
        var cancelled = false
    }

    /// One entry of the scanned channel list (a viewable service on a physical channel).
    typealias ScannedEntry = ChannelEntry

    /// User's channel-list order (entry IDs) and hidden entries, per profile.
    var channelOrder: [String] = []
    var hiddenEntries: Set<String> = []

    /// All viewable services found by the scan, in the user's order (new ones after known ones,
    /// in scan order).
    var scannedEntries: [ScannedEntry] {
        ChannelEntry.entries(of: scannedChannels, order: channelOrder)
    }

    /// Entries shown in the channel list and used by ⌘↑ / ⌘↓.
    var visibleEntries: [ScannedEntry] {
        scannedEntries.filter { !hiddenEntries.contains($0.id) }
    }

    /// Programme on air on a scanned service, from EIT p/f seen while watching, else the programme guide.
    func currentProgram(_ e: ScannedEntry) -> EventInfo? {
        let now = programClock ?? Date()
        return programCache.currentEvent(originalNetworkID: e.channel.originalNetworkID, transportStreamID: e.channel.transportStreamID,
                                         serviceID: e.service.serviceID, at: now)
            ?? epgKey(e).flatMap { epg.event(for: $0, at: now) }
    }

    func isHidden(_ e: ScannedEntry) -> Bool { hiddenEntries.contains(e.id) }

    func setHidden(_ e: ScannedEntry, _ hidden: Bool) {
        if hidden { hiddenEntries.insert(e.id) } else { hiddenEntries.remove(e.id) }
        if let p = currentProfile { Preferences.setHiddenEntries(hiddenEntries, for: p.id) }
    }

    /// Reorder within one tuning space (`ids` is that space's visible list as displayed).
    func moveEntries(_ ids: [String], from source: IndexSet, to destination: Int) {
        let full = ChannelListOrder.move(ids, from: source, to: destination, in: scannedEntries.map(\.id))
        channelOrder = full
        if let p = currentProfile { Preferences.setChannelOrder(full, for: p.id) }
    }

    // MARK: Stream
    var services: [ServiceInfo] = []
    var selection: StreamSelection?
    var presentEvent: EventInfo?
    var followingEvent: EventInfo?
    /// Present / following events of every service seen while watching (channel list).
    var programCache = ProgramCache()
    var broadcastTime: Date? {
        didSet {
            // Coarse copy for the channel list and the programme guide: TOT arrives every few
            // seconds, and redrawing every programme title (Japanese line breaking) that often is
            // a measurable share of the CPU.
            let minute = broadcastTime.map { Date(timeIntervalSinceReferenceDate: ($0.timeIntervalSinceReferenceDate / 60).rounded(.down) * 60) }
            if minute != programClock { programClock = minute }
        }
    }
    /// `broadcastTime` truncated to the minute: changes once a minute.
    private(set) var programClock: Date?
    var status = PlayerStatus()
    /// `status.isDualMono`, updated only when it changes. The menu bar (`AppCommands`) reads this
    /// instead of `status`: any observed change rebuilds the main menu, and rebuilding it while a
    /// menu is open drops the items AppKit adds to the Window menu.
    var isDualMono = false
    /// `status.isScrambled`, updated only when it changes (the picture overlay reads it; reading
    /// `status` there would redraw the whole player view every second).
    private(set) var isScrambled = false
    /// `status.isReceivingCaptions`, updated only when it changes (the toolbar reads it).
    private(set) var isReceivingCaptions = false
    /// The programme on air has captions (not just a caption stream in the PMT).
    var hasCaptions: Bool { selection?.hasCaptions(in: presentEvent, receiving: isReceivingCaptions) ?? false }
    var videoSize: CGSize = .zero
    /// Caption plane currently on screen.
    var captionFrame = CaptionFrame()
    /// Superimpose (文字スーパー) plane currently on screen.
    var superimposeFrame = CaptionFrame()
    /// Caption languages of the current service (from the caption management data).
    var captionLanguages: [CaptionLanguage] = []
    var captionLanguageIndex = 0 {
        didSet { if oldValue != captionLanguageIndex { player.selectCaptionLanguage(index: captionLanguageIndex) } }
    }

    // MARK: Programme guide (see ProgramGuide.swift)
    /// Guide data of the current profile: EIT schedule from the background grab plus whatever
    /// the viewing stream carries.
    var epg = EPGStore() {
        didSet {
            // Worked out here, once per change, rather than in view bodies (each is a pass over
            // the whole guide, and the guide window is redrawn far more often than this changes).
            epgRevision &+= 1
            epgLastEnd = epg.dateRange?.upperBound
        }
    }
    /// Changes with every change of `epg`, so views can key work they cache on it.
    private(set) var epgRevision = 0
    /// End of the last programme in `epg`.
    private(set) var epgLastEnd: Date?
    var epgGrab: EPGGrabProgress? {
        didSet {
            let running = epgGrab?.isRunning ?? false
            if isGrabbingEPG != running { isGrabbingEPG = running }
        }
    }
    /// Changes only when a grab starts or ends, unlike `epgGrab` (progress); the menu bar reads it.
    private(set) var isGrabbingEPG = false
    /// When the last full grab of the current profile finished.
    var epgLastGrab: Date?
    /// When another device last grabbed it, as shared through iCloud (`CloudGuide`).
    var epgSharedLastGrab: Date?
    var epgAutoGrab = Preferences.bool("epgAutoGrab", default: false) {
        didSet { Preferences.set(epgAutoGrab, forKey: "epgAutoGrab") }
    }
    @ObservationIgnored var epgGrabber: EPGGrabSession?
    /// Guide data the grab collected for other profiles (other bands), not yet in their files.
    @ObservationIgnored var epgOtherPending: [UUID: EPGStore] = [:]
    @ObservationIgnored var epgOtherLastFlush = Date()
    /// Last check whether another band's guide is due for an automatic grab.
    @ObservationIgnored var epgLastAutoCheck = Date.distantPast
    /// Another profile's BonDriver failed in a grab: automatic grabs leave the other profiles
    /// alone until the next connection, so it is not retried every minute.
    @ObservationIgnored var epgOtherGrabFailed = false
    /// The profile whose guide `epg` holds (saved to that profile's file, whatever is current now).
    @ObservationIgnored var epgProfileID: UUID?
    /// False until the saved guide has been read and merged into `epg`: a save before then
    /// merges into the file instead of replacing days of guide with a few minutes of data.
    @ObservationIgnored var epgLoaded = true
    /// Bumped to drop the result of a load still in flight (another profile, guide cleared).
    @ObservationIgnored var epgLoadToken = 0
    @ObservationIgnored let epgQueue = DispatchQueue(label: "bonview.epg-driver", qos: .utility)
    /// EIT from the stream being watched (works with a single tuner, too).
    @ObservationIgnored let passiveEPG = EPGCollector()
    @ObservationIgnored var epgGeneration = 0
    @ObservationIgnored var epgDirty = false
    @ObservationIgnored var epgLastSave = Date()
    /// Guide updates not yet merged into `epg`. Every change to `epg` re-renders the whole guide
    /// window and the channel list, so updates are published at most every `epgPublishInterval`.
    @ObservationIgnored var epgPending = EPGStore()
    @ObservationIgnored var epgLastPublish = Date.distantPast
    /// Everything queued since the last save. When the file was written by another process
    /// (`BonView --update-epg`) meanwhile, a save adds only this to what is on disk.
    @ObservationIgnored var epgUnsaved = EPGStore()
    /// Last check whether the guide file was changed by another process.
    @ObservationIgnored var epgLastFileCheck = Date()
    /// TSID of the channel the background grab is reading (tuner sharing check).
    @ObservationIgnored var epgGrabTSID: UInt16?

    // MARK: Broadcaster logos (see StationLogo.swift)
    /// Logos received from any server (they are per network, not per profile).
    var logos = LogoStore()
    /// Received since the last write of the logo file.
    @ObservationIgnored var logosUnsaved = LogoStore()
    @ObservationIgnored var logoLastSync = Date()
    @ObservationIgnored var logoImageCache: [Data: CGImage] = [:]

    // MARK: Guide and logos shared through iCloud (see CloudGuide.swift)

    @ObservationIgnored var cloudLastImport = Date.distantPast
    /// The first export a couple of minutes after launch, then hourly.
    @ObservationIgnored var cloudLastExport = Date().addingTimeInterval(120 - CloudGuide.exportInterval)
    @ObservationIgnored var cloudWasEnabled = false
    @ObservationIgnored var cloudQuery: NSMetadataQuery?
    /// `cloudQuery`'s notification observers, removed with it.
    @ObservationIgnored var cloudQueryObservers: [NSObjectProtocol] = []

    // MARK: Audio / video options
    var volume: Double = Preferences.double("volume", default: 0.8) {
        didSet { player.presenter.volume = Float(volume); UserDefaults.standard.set(volume, forKey: "volume") }
    }
    var isMuted = false {
        didSet { player.presenter.isMuted = isMuted }
    }
    var dualMono: DualMonoMode = .both {
        didSet { player.setDualMono(dualMono) }
    }
    var audioIndex = 0 {
        didSet { player.selectAudio(index: audioIndex) }
    }

    /// Labels for the selected service's audio ES (EIT audio component text / language, else 音声N).
    var audioStreamLabels: [String] {
        guard let sel = selection else { return [] }
        return AudioComponent.labels(for: sel.audioStreams, components: presentEvent?.audioComponents ?? [])
    }

    /// Label of a 二重音声 choice; uses the languages from the EIT when they are known (日本語 / 英語).
    func dualMonoLabel(_ mode: DualMonoMode, short: Bool = false) -> String {
        mode.label(languages: AudioComponent.dualMonoNames(of: selection?.audio, in: presentEvent?.audioComponents ?? []),
                   short: short)
    }
    var hardwareDecoding = Preferences.bool("hardwareDecoding", default: true) {
        didSet { player.setHardwareDecoding(hardwareDecoding); UserDefaults.standard.set(hardwareDecoding, forKey: "hardwareDecoding") }
    }
    var deinterlace = Preferences.deinterlaceMode {
        didSet { player.setDeinterlace(deinterlace); UserDefaults.standard.set(deinterlace.rawValue, forKey: "deinterlaceMode") }
    }
    var showCaptions = Preferences.bool("showCaptions", default: true) {
        didSet { Preferences.set(showCaptions, forKey: "showCaptions") }
    }
    var captionStyle = CaptionStyle(rawValue: UserDefaults.standard.string(forKey: "captionStyle") ?? "") ?? .broadcast {
        didSet { Preferences.set(captionStyle.rawValue, forKey: "captionStyle") }
    }
    var showPanel = Preferences.bool("showPanel", default: true) {
        didSet { UserDefaults.standard.set(showPanel, forKey: "showPanel") }
    }

    // MARK: Screenshots (see Screenshot.swift)
    #if os(macOS)
    var screenshotFolder: URL = Preferences.screenshotFolder {
        didSet { UserDefaults.standard.set(screenshotFolder.path, forKey: "screenshotFolder") }
    }
    var screenshotFormat = FrameSnapshot.Format(rawValue: UserDefaults.standard.string(forKey: "screenshotFormat") ?? "") ?? .png {
        didSet { UserDefaults.standard.set(screenshotFormat.rawValue, forKey: "screenshotFormat") }
    }
    var screenshotIncludesCaptions = Preferences.bool("screenshotIncludesCaptions", default: true) {
        didSet { UserDefaults.standard.set(screenshotIncludesCaptions, forKey: "screenshotIncludesCaptions") }
    }
    /// Short message shown over the picture (e.g. "保存しました").
    var notice: String?
    @ObservationIgnored var noticeGeneration = 0
    #endif

    @ObservationIgnored let player = TSPlayer()
    @ObservationIgnored private var driver: BonDriver?
    @ObservationIgnored private let driverQueue = DispatchQueue(label: "bonview.driver", qos: .userInitiated)
    @ObservationIgnored private(set) var filePlayer: TSFilePlayer<AVPresenter>?
    @ObservationIgnored var isVideoEnabled = true
    /// Position and state of the open file (about four changes a second while it plays).
    private(set) var fileProgress: TSFileProgress? {
        didSet {
            let paused = fileProgress?.isPaused ?? false
            if isFilePaused != paused { isFilePaused = paused }
        }
    }
    /// Changes only when a file is paused or goes on, unlike `fileProgress`.
    private(set) var isFilePaused = false
    @ObservationIgnored private var signalTimer: Timer?
    @ObservationIgnored private(set) var generation = 0
    /// Number of the newest `tune` request (read on `driverQueue` too).
    @ObservationIgnored private let latestTune = OSAllocatedUnfairLock(initialState: 0)
    @ObservationIgnored private let router = TSRouter()
    @ObservationIgnored private var scanner: ChannelScanner?

    init() {
        player.presenter.volume = Float(volume)
        player.setHardwareDecoding(hardwareDecoding)
        player.setDeinterlace(deinterlace)

        player.onServicesChanged = { [weak self] in self?.services = $0 }
        player.onSelectionChanged = { [weak self] sel in
            guard let self else { return }
            self.selection = sel
            if let sel, let p = self.currentProfile, let ch = self.currentChannel {
                Preferences.setLastService(sel.serviceID, for: p.id, space: ch.space, channel: ch.index)
            }
        }
        player.onEventChanged = { [weak self] p, f in self?.presentEvent = p; self?.followingEvent = f }
        player.onServiceEvent = { [weak self] in self?.programCache.update($0) }
        player.onTime = { [weak self] in self?.broadcastTime = $0 }
        player.onStatus = { [weak self] s in
            guard let self else { return }
            self.status = s
            if self.isDualMono != s.isDualMono { self.isDualMono = s.isDualMono }
            if self.isScrambled != s.isScrambled { self.isScrambled = s.isScrambled }
            if self.isReceivingCaptions != s.isReceivingCaptions { self.isReceivingCaptions = s.isReceivingCaptions }
        }
        player.onCaption = { [weak self] in self?.captionFrame = $0 }
        player.onSuperimpose = { [weak self] in self?.superimposeFrame = $0 }
        player.onCaptionLanguages = { [weak self] langs in
            guard let self else { return }
            self.captionLanguages = langs
            if !langs.isEmpty, !langs.indices.contains(self.captionLanguageIndex) { self.captionLanguageIndex = 0 }
        }
        player.onVideoSizeChanged = { [weak self] in
            self?.videoSize = $0
            #if os(macOS)
            self?.updateVideoScale()
            #endif
        }
        CloudSettings.onChange = { [weak self] in self?.applyCloudChanges($0) }
        let player = self.player
        let passive = passiveEPG
        router.set { player.feed($0); passive.feed($0) }
        syncLogos()

        #if os(macOS)
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            self?.saveProfilesNow()
            // ⌘Q does not close the window first (no disconnect → saveEPG): save the guide here and
            // wait for the file to be written before the process exits.
            self?.saveEPG()
            self?.flushOtherEPG()
            self?.addLogos(self?.passiveEPG.takeLogoUpdates() ?? LogoStore())
            self?.syncLogos()
            self?.exportSharedFiles()
            Self.epgFileQueue.sync {}
        }
        #endif

        signalTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.epgTick()
            guard let d = self.driver else { return }
            self.signalLevel = d.signalLevel
        }
    }

    // MARK: - iCloud

    /// Settings changed on another device (already in UserDefaults): pick up what is shown now.
    /// The connection is left alone; a new current server applies from the next connect.
    private func applyCloudChanges(_ keys: Set<String>) {
        if keys.contains("profiles") {
            var list = Preferences.loadProfiles()
            let edited = editedProfileIDs
            if !edited.isEmpty {
                // Servers edited here and not saved yet keep this device's version; every other
                // server (and servers added or removed there) comes from the other device.
                let local = Dictionary(profiles.filter { edited.contains($0.id) }.map { ($0.id, $0) },
                                       uniquingKeysWith: { a, _ in a })
                list = list.map { local[$0.id] ?? $0 }
            }
            applyingCloudProfiles = true
            if list != profiles { profiles = list }
            applyingCloudProfiles = false
            if !edited.isEmpty { saveProfilesNow() }
        }
        if keys.contains("showCaptions") {
            let v = Preferences.bool("showCaptions", default: true)
            if v != showCaptions { showCaptions = v }
        }
        if keys.contains("captionStyle"),
           let v = CaptionStyle(rawValue: UserDefaults.standard.string(forKey: "captionStyle") ?? ""), v != captionStyle {
            captionStyle = v
        }
        if keys.contains("epgAutoGrab") {
            let v = Preferences.bool("epgAutoGrab", default: false)
            if v != epgAutoGrab { epgAutoGrab = v }
        }
        guard let id = currentProfile?.id, !isScanning else { return }
        if keys.contains("scan.\(id)") { scannedChannels = Preferences.scanResult(for: id) }
        if keys.contains("channelOrder.\(id)") { channelOrder = Preferences.channelOrder(for: id) }
        if keys.contains("hiddenChannels.\(id)") { hiddenEntries = Preferences.hiddenEntries(for: id) }
    }

    // MARK: - Connection

    func connect(_ profile: ServerProfile? = nil) {
        guard let profile = profile ?? currentProfile else {
            state = .failed("サーバーが登録されていません。設定から追加してください。")
            return
        }
        disconnect()
        currentProfileID = profile.id
        epgOtherGrabFailed = false
        state = .connecting
        generation += 1
        let gen = generation
        loadChannelList(for: profile.id)
        loadEPG(profile)
        let router = self.router
        driverQueue.async { [weak self] in
            do {
                let d = try profile.makeDriver()
                d.tsHandler = { router.feed($0) }
                d.errorHandler = { err in
                    DispatchQueue.main.async { self?.driverFailed(err, generation: gen) }
                }
                try d.openTuner()
                let spaces = d.enumerateChannels()
                DispatchQueue.main.async {
                    guard let self, self.generation == gen else {
                        // Superseded (disconnected meanwhile): release off the main thread.
                        DispatchQueue.global(qos: .utility).async { d.release() }
                        return
                    }
                    self.driver = d
                    self.spaces = spaces
                    self.state = .connected
                    let last = Preferences.lastChannel(for: profile.id)
                    let all = spaces.flatMap(\.channels)
                    let firstScanned = self.visibleEntries.first?.tuningChannel
                    if let ch = all.first(where: { $0.space == last?.0 && $0.index == last?.1 }) ?? firstScanned ?? all.first {
                        self.tune(ch)
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self, self.generation == gen else { return }
                    self.state = .failed(String(describing: error))
                }
            }
        }
    }

    /// Shows the saved channel list of a server.
    func loadChannelList(for id: UUID) {
        scannedChannels = Preferences.scanResult(for: id)
        channelOrder = Preferences.channelOrder(for: id)
        hiddenEntries = Preferences.hiddenEntries(for: id)
    }

    func disconnect() {
        generation += 1
        cancelScan()
        cancelEPGGrab()
        saveEPG()
        filePlayer?.stop()
        filePlayer = nil
        fileProgress = nil
        if let d = driver {
            driver = nil
            driverQueue.async { d.release() }
        }
        player.stop()
        spaces = []
        currentChannel = nil
        isTuning = false
        // A recorded file's clock would otherwise keep the guide on its date.
        broadcastTime = nil
        audioIndex = 0
        services = []
        selection = nil
        presentEvent = nil
        followingEvent = nil
        signalLevel = 0
        channelLocked = false
        if case .failed = state {} else { state = .idle }
    }

    /// Servers deleted here or on another device: forget their settings, and if one was in use,
    /// disconnect and move to the first remaining server (nothing of the deleted server is saved
    /// under another server's ID).
    private func profilesRemoved(_ ids: Set<UUID>) {
        if let cur = currentProfileID, ids.contains(cur) {
            if epgProfileID.map(ids.contains) ?? false {
                epgDirty = false
                epgPending = EPGStore()
            }
            disconnect()
            state = .idle
            currentProfileID = profiles.first?.id
            if let p = profiles.first {
                loadChannelList(for: p.id)
                loadEPG(p)
            } else {
                scannedChannels = []
                channelOrder = []
                hiddenEntries = []
                resetEPG(profile: nil)
            }
        }
        Preferences.recordDeletedProfiles(ids)
        for id in ids { Preferences.removeData(for: id) }
    }

    private func driverFailed(_ error: BonDriverError, generation gen: Int) {
        guard gen == generation else { return }
        // Same teardown as a user disconnect: invalidates the generation (so a scan or EPG grab in
        // flight on the dead connection does not store its partial result), cancels them and
        // releases the driver off the main thread.
        disconnect()
        state = .failed(error.description)
    }

    // MARK: - Tuning

    /// Not connected (a file is open, stopped, or the connection failed): connects to the server first.
    func tune(_ ch: TuningSpace.Channel, service: UInt16? = nil) {
        guard let profile = currentProfile, !isScanning else { return }
        guard state == .connected, let d = driver else {
            // Every connection starts on the last channel, so make it this one, also while connecting.
            Preferences.setLastChannel((ch.space, ch.index), for: profile.id)
            if let service { Preferences.setLastService(service, for: profile.id, space: ch.space, channel: ch.index) }
            if state != .connecting { connect(profile) }
            return
        }
        if let service, ch == currentChannel, !isTuning, !channelLocked {
            // Same physical channel: just switch the service.
            selectService(service)
            return
        }
        currentChannel = ch
        isTuning = true
        channelLocked = false
        audioIndex = 0
        let preferred = service ?? Preferences.lastService(for: profile.id, space: ch.space, channel: ch.index)
        let player = self.player
        let gen = generation
        // Zapping quickly queues several tunes: only the newest one is carried out, and only its
        // completion ends `isTuning`.
        let tuneID = latestTune.withLock { $0 += 1; return $0 }
        let latestTune = self.latestTune
        driverQueue.async { [weak self] in
            guard latestTune.withLock({ $0 }) == tuneID else { return }
            let result: Result<SetChannelResult, Error> = Result { try d.setChannel(space: ch.space, channel: ch.index) }
            if case .success(.tuned) = result {
                // Anything queued after this point belongs to the new channel.
                player.reset()
                self?.passiveEPG.resetStream()
                player.selectService(preferred)
            }
            DispatchQueue.main.async {
                guard let self, self.generation == gen, self.latestTune.withLock({ $0 }) == tuneID else { return }
                self.isTuning = false
                switch result {
                case .success(.tuned):
                    Preferences.setLastChannel((ch.space, ch.index), for: profile.id)
                case .success(.locked):
                    self.channelLocked = true
                case .failure(let e):
                    self.state = .failed(String(describing: e))
                }
            }
        }
    }

    /// Next/previous channel within the current tuning space (like ↑/↓ on a TV remote).
    func stepChannel(_ delta: Int) {
        // Unlike a channel picked by the user, a step has nothing to start from without a connection.
        guard driver != nil else { return }
        let entries = visibleEntries
        if !entries.isEmpty {
            let i = entries.firstIndex { $0.tuningChannel == currentChannel && $0.service.serviceID == selection?.serviceID }
                ?? entries.firstIndex { $0.tuningChannel == currentChannel }
            let n = entries.count
            let next = i.map { ((($0 + delta) % n) + n) % n } ?? 0
            tune(entries[next].tuningChannel, service: entries[next].service.serviceID)
            return
        }
        guard let cur = currentChannel, let space = spaces.first(where: { $0.index == cur.space }),
              !space.channels.isEmpty, let i = space.channels.firstIndex(of: cur) else {
            if let first = spaces.first?.channels.first { tune(first) }
            return
        }
        let n = space.channels.count
        tune(space.channels[((i + delta) % n + n) % n])
    }

    func selectService(_ id: UInt16) {
        audioIndex = 0
        player.selectService(id)
    }

    // MARK: - Channel scan

    /// Scan the given tuning spaces. Results replace the previous ones for those spaces only.
    func startScan(spaces selected: Set<UInt32>) {
        guard let d = driver, let profile = currentProfile, !isScanning else { return }
        // The scan retunes the server's tuners; a guide grab would fight it for them.
        cancelEPGGrab()
        let targets = spaces.filter { selected.contains($0.index) }
        guard !targets.isEmpty else { return }
        let scanner = ChannelScanner()
        self.scanner = scanner
        scan = ScanProgress(total: targets.reduce(0) { $0 + $1.channels.count })
        player.stop()
        services = []
        selection = nil
        presentEvent = nil
        followingEvent = nil
        router.set { scanner.feed($0) }
        let gen = generation
        let player = self.player
        let router = self.router
        driverQueue.async { [weak self] in
            let result = scanner.scan(d, spaces: targets) { ev in
                DispatchQueue.main.async {
                    guard let self, self.generation == gen else { return }
                    switch ev {
                    case .started(let ch, let i, let total):
                        self.scan?.index = i
                        self.scan?.total = total
                        self.scan?.current = ch.name
                    case .found(let c):
                        self.scan?.found.append(c)
                    case .empty:
                        break
                    }
                }
            }
            let passive = self?.passiveEPG
            router.set { player.feed($0); passive?.feed($0) }
            // Lost connection: like a cancel, the partial result does not replace the saved one.
            let cancelled = scanner.isCancelled || scanner.failure != nil
            DispatchQueue.main.async {
                guard let self else { return }
                self.scanner = nil
                if var progress = self.scan {
                    progress.finished = true
                    progress.cancelled = cancelled
                    progress.index = progress.total
                    self.scan = progress
                }
                guard self.generation == gen else { return }
                if !cancelled {
                    let kept = self.scannedChannels.filter { !selected.contains($0.space) }
                    self.scannedChannels = (kept + result).sorted { ($0.space, $0.channel) < ($1.space, $1.channel) }
                    Preferences.setScanResult(self.scannedChannels, for: profile.id)
                    self.autoHideSubChannels(profile)
                }
                // Back to watching: the channel we were on, else the first one found.
                self.currentChannel = nil
                if let ch = self.lastTunedChannel(profile) ?? self.visibleEntries.first?.tuningChannel ?? self.spaces.first?.channels.first {
                    self.tune(ch)
                }
            }
        }
    }

    /// Hide multi-programming sub-channels (same name as the main service on the same channel)
    /// the first time they are found. Entries seen before keep whatever the user chose.
    private func autoHideSubChannels(_ profile: ServerProfile) {
        var known = Preferences.knownEntries(for: profile.id)
        for e in scannedEntries where !known.contains(e.id) {
            if e.channel.duplicateNameServiceIDs.contains(e.service.serviceID) { hiddenEntries.insert(e.id) }
            known.insert(e.id)
        }
        Preferences.setHiddenEntries(hiddenEntries, for: profile.id)
        Preferences.setKnownEntries(known, for: profile.id)
    }

    func cancelScan() {
        scanner?.cancel()
    }

    func clearScanResult() {
        guard let profile = currentProfile else { return }
        scannedChannels = []
        channelOrder = []
        hiddenEntries = []
        Preferences.setChannelOrder([], for: profile.id)
        Preferences.setHiddenEntries([], for: profile.id)
        Preferences.setKnownEntries([], for: profile.id)
        Preferences.setScanResult([], for: profile.id)
    }

    private func lastTunedChannel(_ profile: ServerProfile) -> TuningSpace.Channel? {
        let last = Preferences.lastChannel(for: profile.id)
        return spaces.flatMap(\.channels).first { $0.space == last?.0 && $0.index == last?.1 }
    }

    // MARK: - Files

    func openFile(_ url: URL) {
        disconnect()
        // Started with the file, before any connection: the channels and the guide to pick from.
        if let p = currentProfile, epgProfileID != p.id {
            loadChannelList(for: p.id)
            loadEPG(p)
        }
        let file: TSFile
        do {
            file = try TSFile(url: url)
        } catch {
            state = .failed(error.localizedDescription)
            return
        }
        state = .playingFile(url.lastPathComponent)
        player.reset()
        let source = TSFilePlayer(file: file, player: player)
        source.onProgress = { [weak self, weak source] in
            let update = {
                guard let self, let source, self.filePlayer === source else { return }
                self.fileProgress = source.current
            }
            if Thread.isMainThread { update() } else { DispatchQueue.main.async(execute: update) }
        }
        source.onFinished = { [weak self, weak source] error in
            DispatchQueue.main.async {
                // A reader stopped for an earlier file must not end the one playing now.
                guard let self, let source, self.filePlayer === source else { return }
                self.filePlayer = nil
                self.fileProgress = nil
                if let error {
                    self.player.stop()
                    self.state = .failed(error)
                } else {
                    self.state = .idle // the last picture stays
                }
            }
        }
        filePlayer = source
        fileProgress = source.current
        source.start()
    }

    /// Native display size (pixel aspect applied, e.g. 1440×1080 SAR 4:3 → 1920×1080).
    /// 1920×1080 until a picture has been decoded.
    var nativeVideoSize: CGSize {
        videoSize.width > 0 && videoSize.height > 0 ? videoSize : CGSize(width: 1920, height: 1080)
    }

    #if os(macOS)
    // MARK: - Video size (50% / 100% / …)

    struct VideoScale: Hashable {
        var factor: Double
        var label: String
        var percent: Int { Int((factor * 100).rounded()) }
    }

    static let videoScales: [VideoScale] = [
        .init(factor: 0.2, label: "20%"),
        .init(factor: 0.25, label: "25%"),
        .init(factor: 1.0 / 3, label: "33% (1/3)"),
        .init(factor: 0.5, label: "50%"),
        .init(factor: 2.0 / 3, label: "67% (2/3)"),
        .init(factor: 0.75, label: "75%"),
        .init(factor: 1, label: "100%"),
        .init(factor: 1.5, label: "150%"),
        .init(factor: 2, label: "200%"),
    ]

    /// Toolbar text, e.g. "1920 x 1080 (100 %)".
    var videoScaleText: String {
        let pct = videoScalePercent.map { "\($0) %" } ?? "-- %"
        guard videoSize.width > 0 else { return "(\(pct))" }
        return "\(Int(videoSize.width)) x \(Int(videoSize.height)) (\(pct))"
    }

    /// How large the picture is shown relative to its native size (rounded %), for the toolbar.
    var videoScalePercent: Int?
    /// Whether the main window is in full-screen mode (updated on layout, which runs after every
    /// full-screen transition).
    var isFullScreen = false {
        didSet { if isFullScreen != oldValue { updateChromeAutoHide() } }
    }
    /// Full screen only: the toolbar, side panel and status bar are hidden after a few seconds idle.
    var chromeHidden = false
    @ObservationIgnored private lazy var chromeHider: ChromeAutoHider = {
        let h = ChromeAutoHider()
        h.setHidden = { [weak self] hidden in self?.chromeHidden = hidden }
        return h
    }()
    @ObservationIgnored private weak var videoHost: VideoHostView?

    func videoHostDidLayout(_ host: VideoHostView) {
        videoHost = host
        updateVideoScale()
    }

    private func updateVideoScale() {
        guard let host = videoHost, host.bounds.width > 0, host.bounds.height > 0 else { return }
        let src = nativeVideoSize
        let fit = min(host.bounds.width / src.width, host.bounds.height / src.height)
        let pct = Int((fit * 100).rounded())
        if pct != videoScalePercent { videoScalePercent = pct }
        let full = host.window?.styleMask.contains(.fullScreen) ?? false
        if full != isFullScreen { isFullScreen = full }
    }

    private func updateChromeAutoHide() {
        if isFullScreen, let host = videoHost, let window = host.window {
            chromeHider.start(window: window, videoView: host)
        } else {
            chromeHider.stop()
        }
    }

    /// Brings back what full screen has hidden, as any input does.
    func showChrome() { chromeHider.activity() }

    func toggleFullScreen() {
        videoHost?.window?.toggleFullScreen(nil)
    }

    /// Resize the window so the picture is shown at `scale` of its native size (1 px = 1 pt,
    /// like QuickTime's "Actual Size"). The panel and status bar keep their size; the window
    /// keeps its top-left corner and is shrunk to fit the screen if needed.
    func setVideoScale(_ scale: VideoScale) {
        guard let host = videoHost, let window = host.window, !window.styleMask.contains(.fullScreen) else { return }
        let src = nativeVideoSize
        var target = CGSize(width: (src.width * scale.factor).rounded(),
                            height: (src.height * scale.factor).rounded())
        var frame = window.frame
        let extra = CGSize(width: frame.width - host.bounds.width, height: frame.height - host.bounds.height)
        if let visible = window.screen?.visibleFrame {
            let k = min(1, (visible.width - extra.width) / target.width, (visible.height - extra.height) / target.height)
            target = CGSize(width: (target.width * k).rounded(.down), height: (target.height * k).rounded(.down))
        }
        let size = CGSize(width: target.width + extra.width, height: target.height + extra.height)
        let top = frame.maxY
        frame.size = size
        frame.origin.y = top - size.height
        if let visible = window.screen?.visibleFrame {
            frame.origin.x = min(max(frame.origin.x, visible.minX), visible.maxX - frame.width)
            frame.origin.y = min(max(frame.origin.y, visible.minY), visible.maxY - frame.height)
        }
        window.setFrame(frame, display: true, animate: true)
    }
    #endif

    // MARK: - Display helpers

    var channelTitle: String {
        if case .playingFile(let name) = state { return name }
        let svc = services.first { $0.serviceID == selection?.serviceID }
        if let svc, !svc.name.isEmpty { return svc.name }
        return currentChannel?.name ?? "BonView"
    }

    var signalText: String { String(format: "%.2f dB", signalLevel) }
}

extension ChannelEntry {
    var tuningChannel: TuningSpace.Channel {
        TuningSpace.Channel(space: channel.space, index: channel.channel, name: channel.channelName)
    }
}

/// How captions are drawn.
enum CaptionStyle: String, CaseIterable {
    /// Position, size and colour as broadcast.
    case broadcast
    /// Plain text rows centred at the bottom of the picture.
    case simple

    var label: String {
        switch self {
        case .broadcast: return "放送どおりに表示"
        case .simple: return "下部にまとめて表示"
        }
    }
}

extension CaptionLanguage {
    var displayName: String { AudioComponent.languageName(code) }
}
