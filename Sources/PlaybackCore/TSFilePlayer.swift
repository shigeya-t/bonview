import CoreSupport
#if canImport(Darwin)
import Foundation
#else
import FoundationEssentials
#endif
import TSCore

/// Where a recorded file is, for its controls.
public struct TSFileProgress: Equatable, Sendable {
    /// Seconds from the start of the file.
    public var position = 0.0
    /// nil until it is known, and when the file can't be sought in.
    public var duration: Double?
    public var isPaused = false
    /// 早送り / 早戻し: how many times real time (negative backwards), 0 when playing normally.
    public var scanSpeed = 0

    public init() {}

    public var canSeek: Bool { duration != nil }
}

/// Plays a recorded .ts / .m2ts file through the pipeline at real-time pace (by PCR; by the
/// presenter's buffer for streams without one), with pause, seeking and picture search.
///
/// Playing, a thread hands the file to the pipeline about a second ahead. Everywhere else — a seek
/// while paused, the seek bar being dragged, 早送り / 早戻し — it shows single pictures ("stills",
/// `MediaPipeline.restart(still:)`) and playing starts anew from the position afterwards.
///
/// The commands may be called from any thread, but not from two at the same time.
public final class TSFilePlayer<Presenter: MediaPresenter>: @unchecked Sendable {
    /// The speeds 早送り / 早戻し steps through.
    public static var scanSpeeds: [Int] { [10, 30, 60] }

    /// On the reader's thread or the caller's: the position (about four times a second while
    /// playing) or anything else in `current` changed. Read it when handling this: on another
    /// queue, an earlier position could otherwise overtake a seek.
    public var onProgress: (() -> Void)?
    /// On the reader's thread, at most once and not after `stop`: a read error, or (nil) the end of a
    /// file that can't be sought in. Other files stay at the end, paused.
    public var onFinished: ((String?) -> Void)?

    private let file: TSFile
    private let player: MediaPipeline<Presenter>

    /// Held around every call into the pipeline by the reader, so that after `stop` there are none.
    private let gate = Lock()
    /// Protects what follows; signalled when a command arrives.
    private let state = Condition()
    private var running = false
    private var progress = TSFileProgress()
    private var index: TSFileIndex?
    private var pendingSeek: Double?
    private var isScrubbing = false
    /// Counts the commands, so that `wait` doesn't sleep through one given just before it.
    private var commands = 0
    /// Stopped at the end of the file.
    private var ended = false
    /// For the clock that stands still while paused.
    private var pausedAt: Double?
    private var pausedTotal = 0.0

    // Reader thread only.
    private var showsStill = false
    private var readOffset: Int64 = 0
    private var pacer = PCRPacer()
    /// Read and waiting for its time (`playClock`).
    private var held: (data: Data, due: Double)?
    private var lastFed: TSFileIndex.PCR?
    private var notified = TSFileProgress()
    private var lastScanStep: Double?
    /// `commands` when `next` looked.
    private var seenCommands = 0
    /// When playing last started from a position.
    private var playStarted = -Double.infinity

    private static var chunkSize: Int { 188 * 256 }
    /// Paused for this long, the decoders and the audio output are let go of.
    private static var parkAfter: Double { 60 }

    public init(file: TSFile, player: MediaPipeline<Presenter>) {
        self.file = file
        self.player = player
    }

    public func start() {
        locked { running = true }
        // Strong `self`: both threads end soon after `stop`.
        WorkerThread(name: "TS file reader", highPriority: true) { self.run() }.start()
        guard let size = file.size else { return }
        // Beside playing, which starts at once: this reads all over the file.
        WorkerThread(name: "TS file index") {
            guard let index = TSFileIndex(size: size, read: self.read) else { return }
            self.locked {
                self.index = index
                self.progress.duration = index.duration
            }
            self.notify()
        }.start()
    }

    /// Nothing reaches the pipeline any more when this returns.
    public func stop() {
        gate.withLock { command { running = false } }
    }

    public var current: TSFileProgress { locked { progress } }

    // MARK: - Commands

    /// Playing on ends 早送り / 早戻し; at the end of the file it starts again.
    public func setPaused(_ paused: Bool) {
        command {
            guard running else { return }
            progress.scanSpeed = 0
            isScrubbing = false
            if !paused && ended {
                progress.position = 0
                pendingSeek = 0
            }
            ended = false
            setPausedLocked(paused)
        }
        notify()
    }

    /// `scrubbing`: the seek bar is being dragged; only pictures are shown until a call without it.
    public func seek(to seconds: Double, scrubbing: Bool = false) {
        command {
            guard running, let duration = progress.duration else { return }
            let t = min(max(seconds, 0), duration)
            progress.scanSpeed = 0
            progress.position = t
            pendingSeek = t
            isScrubbing = scrubbing
            ended = false
        }
        notify()
    }

    public func skip(by seconds: Double) {
        seek(to: locked { progress.position } + seconds)
    }

    /// 早送り / 早戻し; pressed again it gets faster, then starts over with the slowest.
    public func scan(forward: Bool) {
        command {
            guard running, progress.duration != nil, !(forward && ended) else { return }
            let speeds = Self.scanSpeeds.map { forward ? $0 : -$0 }
            let next = speeds.firstIndex(of: progress.scanSpeed).map { ($0 + 1) % speeds.count } ?? 0
            progress.scanSpeed = speeds[next]
            isScrubbing = false
            ended = false
            setPausedLocked(false)
        }
        notify()
    }

    /// The picture is visible again after the video was off: show the one of the position, which
    /// may have moved meanwhile. While playing the next key frame does that.
    public func redraw() {
        command {
            guard running, progress.isPaused, progress.duration != nil, pendingSeek == nil else { return }
            pendingSeek = progress.position
        }
    }

    // MARK: - State

    private func locked<T>(_ body: () -> T) -> T {
        state.lock()
        defer { state.unlock() }
        return body()
    }

    /// Something for the reader to look at: wakes it.
    private func command(_ body: () -> Void) {
        locked {
            body()
            commands &+= 1
            state.broadcast()
        }
    }

    private func setPausedLocked(_ paused: Bool) {
        progress.isPaused = paused
        let now = monotonicSeconds()
        if let since = pausedAt { pausedTotal += now - since }
        pausedAt = paused ? now : nil
        // Queued under the lock, so in the order of the commands. From a still (or to a seek), the
        // pipeline goes on in `play(from:)`: what it still holds is not to be heard.
        if paused || (!showsStill && pendingSeek == nil && progress.scanSpeed == 0) { player.setPaused(paused) }
    }

    private func playClock() -> Double {
        locked { (pausedAt ?? monotonicSeconds()) - pausedTotal }
    }

    private func notify() { onProgress?() }

    private func read(_ offset: Int64, _ count: Int) -> Data? {
        guard locked({ running }) else { return nil }
        return try? file.read(at: offset, count: count)
    }

    /// Calls into the pipeline unless stopped.
    private func gated<T>(_ body: () -> T) -> T? {
        gate.withLock { locked { running } ? body() : nil }
    }

    // MARK: - Reader

    private enum Next { case stop, seek(Double, still: Bool), scan(Int), paused(since: Double), play(from: Double), feed }

    private func next() -> Next {
        locked {
            seenCommands = commands
            guard running else { return .stop }
            if let t = pendingSeek {
                pendingSeek = nil
                return .seek(t, still: progress.isPaused || isScrubbing)
            }
            if progress.scanSpeed != 0 { return .scan(progress.scanSpeed) }
            if isScrubbing { return .paused(since: monotonicSeconds()) }
            if let pausedAt { return .paused(since: pausedAt) }
            return showsStill ? .play(from: progress.position) : .feed
        }
    }

    private func run() {
        while true {
            let next = next()
            if case .scan = next {} else { lastScanStep = nil }
            switch next {
            case .stop: return
            case .seek(let t, let still): if still { showStill(at: t) } else { play(from: t) }
            case .scan(let speed): scanStep(speed)
            case .play(let t): play(from: t)
            case .paused(let since):
                if !showsStill, since - playStarted < 1, let t = locked({ index == nil ? nil : progress.position }) {
                    // Paused before the picture of the new position came up.
                    showStill(at: t)
                } else if !showsStill, monotonicSeconds() - since > Self.parkAfter, locked({ index != nil }) {
                    setShowsStill(true)
                    held = nil
                    _ = gated { player.park() }
                }
                wait(0.5)
            case .feed: if !feedNext() { return }
            }
        }
    }

    /// Waits for a command, or `seconds`.
    private func wait(_ seconds: Double) {
        guard seconds > 0 else { return }
        state.lock()
        defer { state.unlock() }
        if commands == seenCommands { _ = state.wait(until: Date().addingTimeInterval(seconds)) }
    }

    private func setShowsStill(_ value: Bool) { locked { showsStill = value } }

    private func play(from t: Double) {
        guard let index = locked({ index }) else { return }
        readOffset = index.offset(of: t, read: read)
        pacer.reset()
        held = nil
        lastFed = nil
        playStarted = monotonicSeconds()
        _ = gated {
            player.restart(still: false)
            locked {
                showsStill = false
                // Paused meanwhile: that comes next, with the clock held.
                player.setPaused(progress.isPaused)
            }
        }
    }

    /// Shows the first picture from `t` on.
    private func showStill(at t: Double) {
        guard let index = locked({ index }) else { return }
        setShowsStill(true)
        held = nil
        // Close to the end there may be no key frame any more.
        var offset = index.offset(of: min(t, max(index.duration - 1, 0)), read: read)
        guard gated({ player.restart(still: true) }) != nil else { return }
        // Three seconds of the stream hold a key frame.
        let end = offset + max(Int64(index.bytesPerSecond * 3), 1 << 20)
        while offset < end, let data = read(offset, Self.chunkSize), !data.isEmpty {
            offset += Int64(data.count)
            if gated({ player.feedStill(data) }) ?? true { return }
        }
    }

    private func scanStep(_ speed: Int) {
        let now = monotonicSeconds()
        let elapsed = min(now - (lastScanStep ?? now), 1)
        lastScanStep = now
        let position = locked { () -> Double? in
            guard progress.scanSpeed == speed, pendingSeek == nil, let duration = progress.duration else { return nil }
            let t = progress.position + Double(speed) * elapsed
            progress.position = min(max(t, 0), duration)
            if t >= duration {
                progress.scanSpeed = 0
                ended = true
                setPausedLocked(true)
            } else if t <= 0, speed < 0 {
                // At the start: play from there, as recorders do.
                progress.scanSpeed = 0
                pendingSeek = 0
                return nil
            }
            return progress.position
        }
        notify()
        guard let position else { return }
        showStill(at: position)
        wait(0.2 - (monotonicSeconds() - now))
    }

    /// Reads, or hands over what was read once it is due. False when the file is finished.
    private func feedNext() -> Bool {
        if held == nil {
            let data: Data
            do {
                data = try file.read(at: readOffset, count: Self.chunkSize)
            } catch {
                finish("\(error)")
                return false
            }
            if data.isEmpty { return atEnd() }
            let now = playClock()
            held = (data, now + pacer.delay(for: data, now: now))
            if let pid = pacer.pcrPID, let pcr = pacer.lastPCR { lastFed = .init(offset: readOffset, pid: pid, seconds: pcr) }
            readOffset += Int64(data.count)
        }
        guard let chunk = held else { return true }
        // `player.feed` is asynchronous and the buffer only counts decoded audio, so the buffer alone
        // can't pace the reader; the PCR can.
        let early = chunk.due - playClock()
        if early > 0 {
            wait(min(early, 0.05))
        } else if !pacer.hasPCR, player.presenter.bufferedSeconds > 1 {
            wait(0.01) // no PCR (yet): about 1 s queued
        } else {
            held = nil
            _ = gated { player.feed(chunk.data) }
            // Before the audio clock starts, cap the rate.
            if !pacer.hasPCR, player.presenter.bufferedSeconds == 0 { wait(0.008) }
        }
        updatePosition()
        return true
    }

    /// The position of what is being shown: the presenter's clock against the PCR just handed over.
    private func updatePosition() {
        guard let fed = lastFed, let clock = player.presenter.clockSeconds, let index = locked({ index }) else { return }
        let time = index.time(of: fed)
        let ahead = TSFileIndex.difference(clock, fed.seconds)
        // Further apart, the PCR has just jumped.
        let position = abs(ahead) < 10 ? time + ahead : time
        let changed = locked { () -> Bool in
            guard pendingSeek == nil, pausedAt == nil, !isScrubbing, progress.scanSpeed == 0 else { return false }
            progress.position = min(max(position, 0), index.duration)
            guard abs(progress.position - notified.position) >= 0.25 else { return false }
            notified = progress
            return true
        }
        if changed { notify() }
    }

    /// Everything has been read: lets the rest be shown, then stays there, paused. False when finished.
    private func atEnd() -> Bool {
        _ = gated { player.finishInput() }
        let deadline = playClock() + 3
        while playClock() < deadline {
            // Another command goes first; playing on comes back here.
            guard locked({ commands == seenCommands }), let clock = player.presenter.clockSeconds else { break }
            let left = lastFed.map { TSFileIndex.difference(clock, $0.seconds) < 0.3 } ?? false
            if !left, player.presenter.bufferedSeconds <= 0.02 { break }
            wait(0.05)
            updatePosition()
        }
        guard locked({ index != nil }) else {
            finish(nil)
            return false
        }
        let stopped = locked { () -> Bool in
            guard commands == seenCommands else { return false }
            showsStill = true // playing on starts from a position
            ended = true
            progress.position = progress.duration ?? progress.position
            setPausedLocked(true)
            return true
        }
        if stopped { notify() }
        return true
    }

    private func finish(_ error: String?) {
        guard locked({ running }) else { return }
        onFinished?(error)
    }
}
