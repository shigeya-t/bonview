import CoreSupport

/// Width × height a picture is shown at (pixel aspect ratio applied).
public struct PictureSize: Equatable, Sendable {
    public var width: Int
    public var height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }
}

/// A picture to draw, chosen by `AudioClockPresenter.pictureForDisplay`.
public struct DisplayedPicture<Picture> {
    public let picture: Picture
    /// Its presentation time (stream seconds).
    public let seconds: Double
    /// Changes whenever another picture is chosen: a renderer can skip drawing when it hasn't.
    public let sequence: Int
}

/// Presents decoded audio and video without a platform synchronizer (Android): the audio is
/// pulled by an `AudioOutput` from a ring buffer, the clock follows the samples the output is
/// playing, and the renderer asks for the picture due now on every display refresh.
///
/// Like `AVPresenter`, the clock is anchored at the first audio sample minus `latency` (that much
/// silence goes out first, absorbing network jitter), and re-anchored when the output runs out of
/// samples, when the audio timeline jumps, or when more than `maxBuffered` is queued. Small gaps in
/// the audio are filled with silence and small overlaps cut, so the samples stay at their
/// timestamps. Without audio (`setExpectsAudio(false)`), the clock runs on the monotonic clock from
/// the first picture.
///
/// `enqueue…`, `flush`, `clear` and `setExpectsAudio` are called on one queue (the pipeline's);
/// everything else may be called from any thread.
public final class AudioClockPresenter<Picture>: @unchecked Sendable {
    private let makeOutput: () -> AudioOutput
    private let fallbackOutput: () -> AudioOutput
    private let pictureSize: (Picture) -> PictureSize

    private let lock = Lock()
    // Below: protected by `lock`.
    private var _latency = 0.4
    private var _maxBuffered = 2.5
    private var _volume: Float = 1
    private var _isMuted = false

    private var output: AudioOutput?
    /// Identifies the current output's render calls (an old output may still call while it stops).
    private var outputID = 0
    private var outputRate = 0
    /// Frames the current output has rendered (samples and silence).
    private var renderedFrames: Int64 = 0

    /// Interleaved stereo ring of samples not rendered yet.
    private var ring: UnsafeMutablePointer<Float>?
    private var ringCapacity = 0
    private var ringRead = 0
    private var ringCount = 0

    private enum ClockSource { case audio, monotonic }
    private var anchored = false
    private var source = ClockSource.audio
    /// Audio: stream time of rendered frame `anchorFrame`. Monotonic: stream time at `anchorNanos`.
    private var anchorTime = 0.0
    private var anchorFrame: Int64 = 0
    private var anchorNanos: Int64 = 0
    private var hasAudio = false
    /// When playback was paused; nil while it is not.
    private var pausedNanos: Int64?
    /// The audio clock while paused. The output's timestamps go on evenly but the silence is counted
    /// a callback at a time, so a clock worked out from them would sway by that much.
    private var heldClock: Double?

    private typealias Entry = (seconds: Double, picture: Picture)
    private var queued: [Entry] = []
    private var displayed: (seconds: Double, picture: Picture)?
    private var sequence = 0
    private var videoSize: PictureSize?

    /// Diagnostics: times the output ran out of samples, and pictures dropped without being shown.
    public var underruns: Int { lock.withLock { _underruns } }
    private var _underruns = 0
    public var droppedPictures: Int { lock.withLock { _droppedPictures } }
    private var _droppedPictures = 0
    /// The audio output could not start and the silent fallback runs the clock.
    public var isUsingFallbackOutput: Bool { lock.withLock { _isUsingFallbackOutput } }
    private var _isUsingFallbackOutput = false

    /// Pictures kept ahead of the clock at most (a 1080 frame is about 3 MB). About 3 s at 59.94 fps.
    private let queueLimit = 200

    public var onVideoSizeChanged: ((PictureSize) -> Void)?

    /// `output` makes the audio output (a new one after a disconnect or a sample-rate change);
    /// when it cannot start, `fallback` is used instead (no sound, but a running clock).
    public init(output: @escaping () -> AudioOutput, fallback: @escaping () -> AudioOutput = { SilentAudioOutput() },
                pictureSize: @escaping (Picture) -> PictureSize) {
        makeOutput = output
        fallbackOutput = fallback
        self.pictureSize = pictureSize
    }

    deinit {
        output?.stop()
        ring?.deallocate()
    }

    // MARK: - Settings

    /// Silence played before the first sample: buffering against network jitter.
    public var latency: Double {
        get { lock.withLock { _latency } }
        set { lock.withLock { _latency = newValue } }
    }

    /// If more than this is buffered ahead of the clock, skip forward.
    public var maxBuffered: Double {
        get { lock.withLock { _maxBuffered } }
        set { lock.withLock { _maxBuffered = newValue } }
    }

    public var volume: Float {
        get { lock.withLock { _volume } }
        set { lock.withLock { _volume = newValue } }
    }

    public var isMuted: Bool {
        get { lock.withLock { _isMuted } }
        set { lock.withLock { _isMuted = newValue } }
    }

    // MARK: - Clock

    /// Current presentation time in stream seconds, or nil while not anchored (buffering).
    public var clockSeconds: Double? { lock.withLock { clockLocked() } }

    /// Seconds of audio queued ahead of the clock.
    public var bufferedSeconds: Double {
        lock.withLock {
            guard anchored, source == .audio, let clock = clockLocked() else { return 0 }
            return max(0, writeEndLocked() - clock)
        }
    }

    private func clockLocked() -> Double? {
        guard anchored else { return nil }
        switch source {
        case .monotonic:
            return anchorTime + Double((pausedNanos ?? monotonicNanoseconds()) - anchorNanos) / 1e9
        case .audio:
            if pausedNanos != nil, let heldClock { return heldClock }
            guard let output, outputRate > 0, let ts = output.timestamp() else { return nil }
            let rate = Double(outputRate)
            // Extrapolated from the output's last timestamp, but never past what it has been given.
            let heard = min(Double(ts.frame) + Double(monotonicNanoseconds() - ts.nanoseconds) * rate / 1e9,
                            Double(renderedFrames))
            let clock = anchorTime + (heard - Double(anchorFrame)) / rate
            if pausedNanos != nil { heldClock = clock }
            return clock
        }
    }

    /// Stream time just after the last queued sample.
    private func writeEndLocked() -> Double {
        anchorTime + Double(renderedFrames + Int64(ringCount) - anchorFrame) / Double(max(outputRate, 1))
    }

    /// Paused, the output goes on with silence that the clock does not count.
    public func setPaused(_ paused: Bool) {
        lock.withLock {
            guard paused != (pausedNanos != nil) else { return }
            let now = monotonicNanoseconds()
            if let since = pausedNanos { anchorNanos += now - since }
            pausedNanos = paused ? now : nil
            heldClock = nil
            if paused { _ = clockLocked() } // holds it
        }
    }

    // MARK: - Audio

    /// Whether the current stream has an audio track (the clock then follows the audio).
    public func setExpectsAudio(_ value: Bool) {
        lock.withLock {
            guard hasAudio != value else { return }
            hasAudio = value
            anchored = false
        }
    }

    public func enqueueAudio(_ samples: UnsafePointer<Float>, frames: Int, channels: Int, sampleRate: Int, seconds t: Double) {
        guard frames > 0, channels > 0, sampleRate > 0 else { return }
        let needsOutput = lock.withLock { output == nil || outputRate != sampleRate || output!.isDisconnected }
        if needsOutput { startOutput(sampleRate: sampleRate) }

        releasing { dropped in
            guard ring != nil else { return }
            let rate = Double(sampleRate)
            var skip = 0
            if anchored && source == .audio {
                let end = writeEndLocked()
                let gap = t - end
                let clock = clockLocked()
                if abs(gap) > 1.0 {
                    // The timeline jumped (a discontinuity the source did not signal): pictures queued
                    // for the old timeline would hold the screen until the clock got there.
                    anchored = false
                    dropped += queued
                    queued.removeAll()
                } else if let clock, t - clock > _maxBuffered + _latency {
                    // Too far ahead (sender clock faster than ours, a burst): start again from here.
                    anchored = false
                } else if gap > 0.03 {
                    appendSilenceLocked(Int(gap * rate))
                } else if gap < -0.03 {
                    skip = min(frames, Int(-gap * rate))
                    if skip == frames { return }
                }
            }
            if !anchored || source != .audio {
                // Anchor: drop what is queued and play `latency` of silence first.
                ringRead = 0
                ringCount = 0
                source = .audio
                anchored = true
                heldClock = nil
                anchorFrame = renderedFrames
                anchorTime = t - _latency
                appendSilenceLocked(Int(_latency * rate))
            }
            appendLocked(samples + skip * channels, frames: frames - skip, channels: channels)
        }
    }

    /// Opens an output for `sampleRate` (on the pipeline queue, without the lock: stopping an
    /// output waits for its render call, which takes the lock).
    private func startOutput(sampleRate: Int) {
        let old = lock.withLock { () -> AudioOutput? in
            defer { output = nil }
            outputID += 1
            anchored = false
            return output
        }
        old?.stop()
        let id = lock.withLock { () -> Int in
            outputRate = sampleRate
            renderedFrames = 0
            ringRead = 0
            ringCount = 0
            let capacity = sampleRate * 8 // seconds
            if capacity != ringCapacity {
                ring?.deallocate()
                ring = .allocate(capacity: capacity * 2)
                ringCapacity = capacity
            }
            return outputID
        }
        let render: AudioRender = { [weak self] buffer, frames in self?.render(buffer, frames, id: id) }
        var out = makeOutput()
        let started = out.start(sampleRate: sampleRate, render: render)
        if !started {
            out = fallbackOutput()
            _ = out.start(sampleRate: sampleRate, render: render)
        }
        lock.withLock { output = out; _isUsingFallbackOutput = !started }
    }

    /// Output thread: hands over queued samples; runs out → silence, and the clock stops until
    /// the next audio anchors it again.
    private func render(_ buffer: UnsafeMutablePointer<Float>, _ frames: Int, id: Int) {
        lock.lock(); defer { lock.unlock() }
        guard id == outputID, let ring else {
            buffer.update(repeating: 0, count: frames * 2)
            return
        }
        if pausedNanos != nil {
            buffer.update(repeating: 0, count: frames * 2)
            renderedFrames += Int64(frames)
            // The samples still queued are heard that much later.
            anchorFrame += Int64(frames)
            return
        }
        let n = min(frames, ringCount)
        let gain: Float = _isMuted ? 0 : _volume
        var done = 0
        while done < n {
            let run = min(n - done, ringCapacity - ringRead)
            let src = ring + ringRead * 2, dst = buffer + done * 2
            if gain == 1 {
                dst.update(from: src, count: run * 2)
            } else {
                for i in 0..<(run * 2) { dst[i] = src[i] * gain }
            }
            ringRead = (ringRead + run) % ringCapacity
            done += run
        }
        ringCount -= n
        if n < frames {
            (buffer + n * 2).update(repeating: 0, count: (frames - n) * 2)
            if anchored && source == .audio {
                anchored = false
                _underruns += 1
            }
        }
        renderedFrames += Int64(frames)
    }

    private func appendSilenceLocked(_ frames: Int) {
        guard let ring else { return }
        var left = min(frames, ringCapacity - ringCount)
        while left > 0 {
            let w = (ringRead + ringCount) % ringCapacity
            let run = min(left, ringCapacity - w)
            (ring + w * 2).update(repeating: 0, count: run * 2)
            ringCount += run
            left -= run
        }
    }

    /// Appends as stereo (mono is doubled, further channels are dropped). A full ring drops the rest.
    private func appendLocked(_ samples: UnsafePointer<Float>, frames: Int, channels: Int) {
        guard let ring else { return }
        var i = 0
        let total = min(frames, ringCapacity - ringCount)
        while i < total {
            let w = (ringRead + ringCount) % ringCapacity
            let run = min(total - i, ringCapacity - w)
            let dst = ring + w * 2
            if channels == 2 {
                dst.update(from: samples + i * 2, count: run * 2)
            } else {
                for k in 0..<run {
                    let s = samples + (i + k) * channels
                    dst[k * 2] = s[0]
                    dst[k * 2 + 1] = channels == 1 ? s[0] : s[1]
                }
            }
            ringCount += run
            i += run
        }
    }

    // MARK: - Video

    public func enqueueVideo(_ picture: Picture, seconds t: Double) {
        let size = pictureSize(picture)
        let sizeChanged = lock.withLock { () -> Bool in
            defer { videoSize = size }
            return videoSize != size
        }
        if sizeChanged { onVideoSizeChanged?(size) }

        releasing { dropped in
            if !hasAudio {
                // Video only: nothing else anchors, so handle the start, underrun, overrun and jumps here.
                if anchored, let clock = clockLocked(), t < clock || t - clock > _maxBuffered + _latency {
                    anchored = false
                    if abs(t - clock) > 1.0 {
                        dropped += queued
                        queued.removeAll()
                    }
                }
                if !anchored {
                    anchored = true
                    source = .monotonic
                    anchorTime = t - _latency
                    anchorNanos = pausedNanos ?? monotonicNanoseconds()
                }
            }
            // Decoders deliver pictures in presentation order; keep the queue sorted anyway.
            if let last = queued.last, last.seconds > t {
                let i = queued.firstIndex { $0.seconds > t } ?? queued.count
                queued.insert((t, picture), at: i)
            } else {
                queued.append((t, picture))
            }
            if queued.count > queueLimit {
                _droppedPictures += queued.count - queueLimit
                dropped += queued.prefix(queued.count - queueLimit)
                queued.removeFirst(queued.count - queueLimit)
            }
        }
    }

    /// Shows `picture` now, instead of what the clock would choose, and closes the audio output:
    /// nothing is heard until playback goes on, which opens a new one.
    public func presentStill(_ picture: Picture, seconds t: Double) {
        let size = pictureSize(picture)
        var sizeChanged = false
        let old = releasing { dropped -> AudioOutput? in
            sizeChanged = videoSize != size
            videoSize = size
            anchored = false
            dropped += queued
            queued.removeAll()
            if let displayed { dropped.append(displayed) }
            displayed = (t, picture)
            sequence += 1
            return takeOutputLocked()
        }
        old?.stop()
        if sizeChanged { onVideoSizeChanged?(size) }
    }

    /// Closes the audio output; the next audio opens a new one.
    public func releaseOutput() {
        lock.withLock { () -> AudioOutput? in
            anchored = false
            return takeOutputLocked()
        }?.stop()
    }

    /// The output, to be stopped without the lock.
    private func takeOutputLocked() -> AudioOutput? {
        defer { output = nil; outputRate = 0 }
        outputID += 1
        return output
    }

    /// The picture to show at the next display refresh, `ahead` seconds from now (the time until
    /// the frame being drawn reaches the screen). Pictures whose time has passed are dropped. While
    /// the clock is stopped (buffering), the picture last shown stays.
    public func pictureForDisplay(ahead: Double = 0) -> DisplayedPicture<Picture>? {
        releasing { dropped in
            if let clock = clockLocked(), let i = queued.lastIndex(where: { $0.seconds <= clock + ahead }) {
                _droppedPictures += i
                if let old = displayed { dropped.append(old) }
                dropped += queued.prefix(i)
                displayed = queued[i]
                sequence += 1
                queued.removeFirst(i + 1)
            }
            return displayed.map { DisplayedPicture(picture: $0.picture, seconds: $0.seconds, sequence: sequence) }
        }
    }

    /// The picture on screen now (nil before the first one / after `clear`): for screenshots.
    public func currentFrame() -> Picture? {
        lock.withLock { displayed?.picture }
    }

    /// Runs `body` under the lock; the pictures it drops (`dropped`) are freed after the lock is
    /// released. Freeing a picture frees its frame, which the audio output's render call, waiting
    /// for the lock, should not wait for.
    private func releasing<T>(_ body: (inout [Entry]) -> T) -> T {
        var dropped: [Entry] = []
        let result = lock.withLock { body(&dropped) }
        withExtendedLifetime(dropped) {}
        return result
    }

    // MARK: - Flush

    /// Drop everything queued and stop the clock, keeping the picture (channel change).
    public func flush() {
        releasing { dropped in
            anchored = false
            ringRead = 0
            ringCount = 0
            dropped += queued
            queued.removeAll()
        }
    }

    /// Flush, remove the picture and close the audio output (tuner closed).
    public func clear() {
        let old = releasing { dropped -> AudioOutput? in
            anchored = false
            ringRead = 0
            ringCount = 0
            dropped += queued
            queued.removeAll()
            if let d = displayed { dropped.append(d) }
            displayed = nil
            videoSize = nil
            sequence += 1
            return takeOutputLocked()
        }
        old?.stop()
    }
}

extension AudioClockPresenter: MediaPresenter where Picture == DecodedPicture {
    public typealias VideoSize = PictureSize
}
