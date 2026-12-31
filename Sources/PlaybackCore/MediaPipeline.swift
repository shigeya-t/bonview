import CoreSupport
#if canImport(Darwin)
import Foundation
#else
import Dispatch
import FoundationEssentials
#endif
import TSCore

public struct PlayerStatus: Sendable, Equatable {
    public var bitrateMbps: Double = 0
    public var packets: Int64 = 0
    public var errorPackets: Int64 = 0
    public var continuityErrors: Int64 = 0
    public var scrambledPackets: Int64 = 0
    /// The selected service's video/audio was scrambled during the last second.
    public var isScrambled = false
    public var bufferedSeconds: Double = 0
    public var videoCodec = ""
    public var audioCodec = ""
    /// The current audio is 二重音声 (two mono programmes, ADTS AAC only).
    public var isDualMono = false
    /// Caption text (not just management data or clearing) arrived in the last 30 seconds.
    public var isReceivingCaptions = false

    public init() {}
}

/// What the pipeline hands decoded media to and takes its clock from: `AVPresenter` on Apple
/// platforms, `AudioClockPresenter` on Android. Called on the pipeline's queue, except the
/// properties, which any thread may read.
public protocol MediaPresenter: AnyObject {
    associatedtype VideoSize
    /// Display size of the video (pixel aspect ratio applied) when it changes.
    var onVideoSizeChanged: ((VideoSize) -> Void)? { get set }
    /// Current presentation time in stream seconds, or nil while not anchored (buffering).
    var clockSeconds: Double? { get }
    /// Seconds of audio queued ahead of the clock.
    var bufferedSeconds: Double { get }
    /// Whether the current stream has an audio track (the clock then follows the audio).
    func setExpectsAudio(_ value: Bool)
    /// Drop everything queued and stop the clock, keeping the picture (channel change).
    func flush()
    /// Flush and remove the picture too (tuner closed).
    func clear()
    /// `seconds`: unwrapped stream time.
    func enqueueVideo(_ picture: DecodedPicture, seconds: Double)
    /// Hold the clock, the sound and the picture where they are, or go on from there. What is
    /// enqueued meanwhile waits; an anchor made meanwhile starts held.
    func setPaused(_ paused: Bool)
    /// Show this picture now, without a running clock (after `flush`; scrubbing, a seek while paused).
    func presentStill(_ picture: DecodedPicture, seconds: Double)
    /// Nothing will play for a while (after `flush`): let go of the audio output.
    func releaseOutput()
    /// Interleaved float PCM at unwrapped stream time `seconds`.
    func enqueueAudio(_ samples: UnsafePointer<Float>, frames: Int, channels: Int, sampleRate: Int, seconds: Double)
}

/// TS → demux → decode → present. All processing happens on `queue`; callbacks are
/// delivered on `callbackQueue` (the main queue by default). `TSPlayer` (MediaCore) is the Apple
/// version with `AVPresenter`.
public final class MediaPipeline<Presenter: MediaPresenter>: @unchecked Sendable {
    public let presenter: Presenter
    private let callbackQueue: DispatchQueue

    public var onServicesChanged: (([ServiceInfo]) -> Void)?
    public var onSelectionChanged: ((StreamSelection?) -> Void)?
    public var onEventChanged: ((EventInfo?, EventInfo?) -> Void)?
    /// Present / following events of any service (EIT p/f actual and other), on the callback queue.
    public var onServiceEvent: ((ServiceEventUpdate) -> Void)?
    public var onTime: ((Date) -> Void)?
    public var onStatus: ((PlayerStatus) -> Void)?
    public var onVideoSizeChanged: ((Presenter.VideoSize) -> Void)?
    /// Caption plane to show now. Timed against the presenter clock.
    public var onCaption: ((CaptionFrame) -> Void)?
    /// Superimpose (文字スーパー) plane to show now.
    public var onSuperimpose: ((CaptionFrame) -> Void)?
    /// Caption languages from the management data (empty until received / no captions).
    public var onCaptionLanguages: (([CaptionLanguage]) -> Void)?

    private let queue = DispatchQueue(label: "bonview.player", qos: .userInteractive)
    private let demuxer = TSDemuxer()
    private var video: MediaDecoder?
    private var audio: MediaDecoder?
    private var unwrap = PTSUnwrapper()
    private var status = PlayerStatus()
    private var bytesWindow = 0
    private var windowStart = monotonicSeconds() // monotonic: a wall-clock change must not stall the status
    private var lastScrambledSelected: Int64 = 0
    private var pendingBytes = 0
    /// Bumped by `restart`: input queued before it is dropped (`pendingLock`).
    private var inputEpoch = 0
    private let pendingLock = Lock()
    /// Seeking in a file (`restart(still: true)`): decode only until the first picture and show that.
    private var stillMode = false
    private var stillShown = false
    private var captions = CaptionDecoder()
    private var superimpose = CaptionDecoder()
    private var captionLanguage = 0
    /// When the last caption statement with text arrived (monotonic).
    private var lastCaptionText: TimeInterval?
    /// Decoded caption states waiting for their presentation time.
    private var pendingCaptions = CaptionQueue()
    private var shownCaption = CaptionFrame()
    private var shownSuperimpose = CaptionFrame()
    private var captionPID: UInt16?
    private var superimposePID: UInt16?

    // Options (read on the player queue).
    private var hardwareDecoding = true
    /// False while nothing is on screen (iOS background audio): video PES are dropped undecoded.
    private var videoEnabled = true
    private var deinterlace = DeinterlaceMode.fieldRate
    private var dualMono: DualMonoMode = .both
    /// Dual-mono detection with hysteresis: the flag flips after this many agreeing frames.
    private var dualMonoVotes = 0
    private static var dualMonoVotesNeeded: Int { 3 }

    public init(presenter: Presenter, callbackQueue: DispatchQueue = .main) {
        self.presenter = presenter
        self.callbackQueue = callbackQueue
        demuxer.onServicesChanged = { [weak self] s in self?.main { $0.onServicesChanged?(s) } }
        demuxer.onEventChanged = { [weak self] p, f in self?.main { $0.onEventChanged?(p, f) } }
        demuxer.onServiceEvent = { [weak self] u in self?.main { $0.onServiceEvent?(u) } }
        demuxer.onTime = { [weak self] t in self?.main { $0.onTime?(t) } }
        demuxer.onSelectionChanged = { [weak self] sel in self?.selectionChanged(sel) }
        demuxer.onPES = { [weak self] track, info, pes in self?.handlePES(track, info, pes) }
        presenter.onVideoSizeChanged = { [weak self] size in self?.main { $0.onVideoSizeChanged?(size) } }
    }

    private func main(_ body: @escaping (MediaPipeline) -> Void) {
        callbackQueue.async { [weak self] in if let self { body(self) } }
    }

    // MARK: - Input

    /// Feed raw TS bytes (any thread). If the decoder falls far behind, input is dropped
    /// rather than queued without bound.
    public func feed(_ data: Data) {
        pendingLock.lock()
        if pendingBytes > 32 << 20 {
            pendingLock.unlock()
            return
        }
        pendingBytes += data.count
        let epoch = inputEpoch
        pendingLock.unlock()
        queue.async { [self] in
            pendingLock.lock()
            pendingBytes -= data.count
            let isCurrent = epoch == inputEpoch
            pendingLock.unlock()
            guard isCurrent else { return }
            demuxer.feed(data)
            deliverCaptions()
            bytesWindow += data.count
            tickStatus()
        }
    }

    /// Call when switching channels: forget tables and flush decoders/presenter.
    public func reset() {
        queue.async { [self] in
            demuxer.reset()
            video = nil
            audio = nil
            unwrap.reset()
            stillMode = false
            presenter.setPaused(false)
            presenter.flush()
            resetCaptions()
            resetStatus()
            dualMonoVotes = 0
        }
    }

    public func stop() {
        queue.async { [self] in
            demuxer.reset()
            video = nil
            audio = nil
            // The next stream (another server, a file) starts with the default service and audio.
            demuxer.preferredServiceID = nil
            demuxer.audioIndex = 0
            unwrap.reset()
            stillMode = false
            presenter.setPaused(false)
            presenter.clear()
            resetCaptions()
            resetStatus()
            dualMonoVotes = 0
            let s = status
            main { $0.onStatus?(s) }
        }
    }

    // MARK: - Files (TSFilePlayer)

    /// Hold playback where it is, or go on (recorded files; `reset` and `stop` end the hold).
    public func setPaused(_ paused: Bool) {
        queue.async { [self] in presenter.setPaused(paused) }
    }

    /// The input continues at another place of the same recording: drops what is queued, keeping the
    /// picture, the tables and the selection. When this returns, nothing of the old place is
    /// decoded or played any more. With `still`, only the first picture from there is wanted: feed
    /// it with `feedStill`, and call this again to play. Not from a callback.
    public func restart(still: Bool) {
        pendingLock.withLock { inputEpoch &+= 1 }
        queue.sync {
            let wasStill = stillMode
            stillMode = still
            stillShown = false
            streamGeneration &+= 1
            demuxer.skip()
            video = nil
            audio = nil
            unwrap.reset()
            clearCaptions()
            // Between stills there is nothing to flush: only the picture is replaced.
            if !(still && wasStill) { presenter.flush() }
            if let sel = demuxer.selection { makeDecoders(sel, restarting: true) }
        }
    }

    /// Paused for long: `restart(still: true)` without a new picture, and the audio output closed.
    public func park() {
        restart(still: true)
        queue.sync { presenter.releaseOutput() }
    }

    /// Feeds input after `restart(still: true)`, decoding it before this returns. True once the
    /// picture is shown, or when there will be none (radio, video off). Not from a callback.
    public func feedStill(_ data: Data) -> Bool {
        queue.sync {
            func done() -> Bool {
                stillShown || !stillMode || !videoEnabled || demuxer.selection.map { $0.video == nil } ?? false
            }
            if !done() { demuxer.feed(data) }
            return done()
        }
    }

    /// No more input (end of a file): keep presenting the captions decoded but not yet due.
    public func finishInput() {
        queue.async { [self] in
            drainCaptions(until: monotonicSeconds() + 15, stream: streamGeneration)
        }
    }

    /// Bumped by `reset` / `stop` (queue only): a drain for a finished file stops once another
    /// stream starts.
    private var streamGeneration = 0

    private func drainCaptions(until deadline: TimeInterval, stream: Int) {
        guard stream == streamGeneration else { return }
        deliverCaptions()
        guard !pendingCaptions.isEmpty, monotonicSeconds() < deadline else { return }
        queue.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.drainCaptions(until: deadline, stream: stream) }
    }

    private func resetStatus() {
        streamGeneration &+= 1
        status = PlayerStatus()
        bytesWindow = 0
        windowStart = monotonicSeconds()
        lastScrambledSelected = 0
    }

    // MARK: - Options

    public func selectService(_ id: UInt16?) {
        queue.async { [self] in demuxer.preferredServiceID = id }
    }

    public func selectAudio(index: Int) {
        queue.async { [self] in demuxer.audioIndex = index }
    }

    public func setDualMono(_ mode: DualMonoMode) {
        queue.async { [self] in
            dualMono = mode
            applyDualMono()
        }
    }

    public func setHardwareDecoding(_ on: Bool) {
        queue.async { [self] in
            guard hardwareDecoding != on else { return }
            hardwareDecoding = on
            video = nil // re-created on the next selection/PES
            if let sel = demuxer.selection { makeDecoders(sel) }
        }
    }

    /// Stop / resume decoding video (audio and captions continue). Resuming waits for the next
    /// key frame without disturbing the audio clock.
    public func setVideoEnabled(_ on: Bool) {
        queue.async { [self] in
            guard videoEnabled != on else { return }
            videoEnabled = on
            if let sel = demuxer.selection { makeDecoders(sel, keepClock: true) }
        }
    }

    /// Re-anchor the presentation clock (audio interruption, output route change).
    public func resync() {
        queue.async { [self] in presenter.flush() }
    }

    public func setDeinterlace(_ mode: DeinterlaceMode) {
        queue.async { [self] in
            guard deinterlace != mode else { return }
            deinterlace = mode
            video = nil
            if let sel = demuxer.selection { makeDecoders(sel) }
        }
    }

    // MARK: - Pipeline

    private func selectionChanged(_ sel: StreamSelection?) {
        if let sel { makeDecoders(sel) } else { video = nil; audio = nil; captionPID = nil; superimposePID = nil; resetCaptions() }
        main { $0.onSelectionChanged?(sel) }
    }

    /// `restarting`: the same stream from another place (the presenter has been flushed already).
    private func makeDecoders(_ sel: StreamSelection, keepClock: Bool = false, restarting: Bool = false) {
        if sel.caption?.pid != captionPID || sel.superimpose?.pid != superimposePID {
            captionPID = sel.caption?.pid
            superimposePID = sel.superimpose?.pid
            resetCaptions()
        }
        var flushed = false
        if let v = sel.video, videoEnabled {
            if video?.pid != v.pid || video?.streamType != v.streamType {
                video = MediaDecoder(streamType: v.streamType, pid: v.pid, hardware: hardwareDecoding, deinterlace: deinterlace)
                video?.onVideo = { [weak self] pb, pts in self?.presentVideo(pb, pts) }
                flushed = !keepClock
            }
        } else {
            video = nil
        }
        if let a = sel.audio {
            if audio?.pid != a.pid || audio?.streamType != a.streamType {
                audio = MediaDecoder(streamType: a.streamType, pid: a.pid, hardware: false, deinterlace: .off)
                if restarting { applyDualMono() } else { setDualMonoDetected(false) }
                audio?.onAudio = { [weak self] s, f, c, r, pts in self?.presentAudio(s, f, c, r, pts) }
                flushed = true
            }
        } else {
            audio = nil
            setDualMonoDetected(false)
        }
        presenter.setExpectsAudio(audio != nil)
        if flushed && !restarting { presenter.flush() }
        if videoEnabled {
            status.videoCodec = video?.description ?? (sel.video.map { "\($0.codecName) (未対応)" } ?? "")
        }
        status.audioCodec = audio?.description ?? ""
    }

    private func handlePES(_ track: TSDemuxer.Track, _ info: ElementaryStreamInfo, _ pes: PESPacket) {
        if stillMode && (stillShown || track != .video) { return }
        switch track {
        case .video:
            if !videoEnabled { return }
            guard let v = video, v.pid == info.pid else { return }
            let (pts, dts) = unwrapTimestamps(pes)
            v.feed(pes.payload, pts: pts, dts: dts)
        case .audio:
            guard let a = audio, a.pid == info.pid else { return }
            if a.streamType == 0x0F, let mode = AACChannelMode.detect(adts: pes.payload) {
                observeChannelMode(mode == .dualMono)
            }
            let (pts, dts) = unwrapTimestamps(pes)
            a.feed(pes.payload, pts: pts, dts: dts)
        case .caption:
            let languages = captions.languages
            captions.feed(pes.payload)
            if captions.languages != languages {
                let l = captions.languages
                main { $0.onCaptionLanguages?(l) }
            }
            if captions.steps.contains(where: { !$0.frame.isEmpty }) { lastCaptionText = monotonicSeconds() }
            enqueueCaption(pes, superimpose: false, captions.steps)
        case .superimpose:
            superimpose.feed(pes.payload)
            enqueueCaption(pes, superimpose: true, superimpose.steps)
        }
    }

    private func unwrapTimestamps(_ pes: PESPacket) -> (Int64?, Int64?) {
        let pts = pes.pts.map { unwrap.ticks($0) }
        return (pts, pes.dts.map { unwrap.peek($0) })
    }

    // MARK: - Dual mono

    private func observeChannelMode(_ isDual: Bool) {
        guard isDual != status.isDualMono else { dualMonoVotes = 0; return }
        dualMonoVotes += 1
        if dualMonoVotes >= Self.dualMonoVotesNeeded { setDualMonoDetected(isDual) }
    }

    private func setDualMonoDetected(_ value: Bool) {
        dualMonoVotes = 0
        let changed = status.isDualMono != value
        status.isDualMono = value
        applyDualMono()
        if changed {
            let s = status
            main { $0.onStatus?(s) }
        }
    }

    /// The 主/副 choice only applies to dual-mono audio; ordinary stereo is always played as is.
    private func applyDualMono() {
        audio?.setDualMonoMode(status.isDualMono ? dualMono : .both)
    }

    private func enqueueCaption(_ pes: PESPacket, superimpose: Bool, _ steps: [CaptionStep]) {
        guard !steps.isEmpty else { return }
        pendingCaptions.add(steps, start: pes.pts.map { Double(unwrap.peek($0)) / 90000 }, superimpose: superimpose,
                            clock: presenter.clockSeconds)
    }

    // MARK: - Captions

    public func selectCaptionLanguage(index: Int) {
        queue.async { [self] in
            captionLanguage = index
            captions.languageIndex = index
            pendingCaptions.removeCaptions()
            shownCaption = CaptionFrame()
            main { $0.onCaption?(CaptionFrame()) }
        }
    }

    private func resetCaptions() {
        clearCaptions()
        main { $0.onCaptionLanguages?([]) }
    }

    /// Starts over with the same caption stream (the languages known to the app stay).
    private func clearCaptions() {
        captions.reset()
        superimpose.reset()
        lastCaptionText = nil
        captions.languageIndex = captionLanguage
        pendingCaptions.removeAll()
        if shownCaption != CaptionFrame() {
            shownCaption = CaptionFrame()
            main { $0.onCaption?(CaptionFrame()) }
        }
        if shownSuperimpose != CaptionFrame() {
            shownSuperimpose = CaptionFrame()
            main { $0.onSuperimpose?(CaptionFrame()) }
        }
    }

    /// Hands captions whose time has come to the callback queue. Called after every input chunk.
    private func deliverCaptions() {
        guard !pendingCaptions.isEmpty, let clock = presenter.clockSeconds else { return }
        let (caption, sup) = pendingCaptions.due(clock: clock)
        if let caption, caption != shownCaption {
            shownCaption = caption
            main { $0.onCaption?(caption) }
        }
        if let sup, sup != shownSuperimpose {
            shownSuperimpose = sup
            main { $0.onSuperimpose?(sup) }
        }
    }

    private func presentVideo(_ picture: DecodedPicture, _ pts: Int64?) {
        guard let pts else { return }
        if stillMode {
            guard !stillShown else { return }
            stillShown = true
            presenter.presentStill(picture, seconds: Double(pts) / 90000)
            return
        }
        presenter.enqueueVideo(picture, seconds: Double(pts) / 90000) // already unwrapped
    }

    private func presentAudio(_ s: UnsafePointer<Float>, _ frames: Int, _ ch: Int, _ rate: Int, _ pts: Int64?) {
        guard let pts else { return }
        presenter.enqueueAudio(s, frames: frames, channels: ch, sampleRate: rate, seconds: Double(pts) / 90000)
    }

    private func tickStatus() {
        let now = monotonicSeconds()
        let dt = now - windowStart
        guard dt >= 1 else { return }
        let st = demuxer.stats
        status.bitrateMbps = Double(bytesWindow) * 8 / dt / 1_000_000
        status.packets = st.packets
        status.errorPackets = st.errorPackets
        status.continuityErrors = st.continuityErrors
        status.scrambledPackets = st.scrambledPackets
        if st.scrambledSelectedPackets < lastScrambledSelected { lastScrambledSelected = 0 }
        status.isScrambled = st.scrambledSelectedPackets - lastScrambledSelected > 0
        lastScrambledSelected = st.scrambledSelectedPackets
        status.bufferedSeconds = presenter.bufferedSeconds
        status.isReceivingCaptions = lastCaptionText.map { now - $0 < 30 } ?? false
        bytesWindow = 0
        windowStart = now
        let s = status
        main { $0.onStatus?(s) }
    }
}
