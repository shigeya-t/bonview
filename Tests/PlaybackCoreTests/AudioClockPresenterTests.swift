import CoreSupport
@testable import PlaybackCore
import Testing

/// An output the test drives: `pull` renders frames, `heard` is the frame being played.
final class ManualAudioOutput: AudioOutput, @unchecked Sendable {
    var render: AudioRender?
    var sampleRate = 0
    var heard: Int64 = 0
    var started = 0
    var stopped = 0
    var disconnected = false

    func start(sampleRate: Int, render: @escaping AudioRender) -> Bool {
        self.sampleRate = sampleRate
        self.render = render
        started += 1
        return true
    }

    func stop() { stopped += 1; render = nil }

    func timestamp() -> (frame: Int64, nanoseconds: Int64)? { (heard, monotonicNanoseconds()) }

    var isDisconnected: Bool { disconnected }

    /// Renders `frames` and returns them (interleaved stereo).
    @discardableResult func pull(_ frames: Int) -> [Float] {
        var out = [Float](repeating: .nan, count: frames * 2)
        out.withUnsafeMutableBufferPointer { render?($0.baseAddress!, frames) }
        return out
    }
}

@Suite struct AudioClockPresenterTests {
    let out = ManualAudioOutput()
    let presenter: AudioClockPresenter<Int>

    init() {
        let out = out
        presenter = AudioClockPresenter(output: { out }, pictureSize: { _ in PictureSize(width: 1920, height: 1080) })
    }

    /// `seconds` of a constant stereo signal at 48 kHz.
    func audio(at t: Double, seconds: Double = 0.1, value: Float = 0.5, rate: Int = 48000) {
        let frames = Int(seconds * Double(rate))
        let samples = [Float](repeating: value, count: frames * 2)
        samples.withUnsafeBufferPointer {
            presenter.enqueueAudio($0.baseAddress!, frames: frames, channels: 2, sampleRate: rate, seconds: t)
        }
    }

    func near(_ a: Double?, _ b: Double, _ tolerance: Double = 0.002) -> Bool {
        guard let a else { return false }
        return abs(a - b) < tolerance
    }

    @Test func anchorsOnAudioAfterLatencyOfSilence() {
        presenter.setExpectsAudio(true)
        #expect(presenter.clockSeconds == nil)
        audio(at: 10)
        #expect(out.started == 1 && out.sampleRate == 48000)
        // 0.4 s of silence goes out first: frame 0 is stream time 9.6.
        #expect(near(presenter.clockSeconds, 9.6))
        #expect(near(presenter.bufferedSeconds, 0.5))
        let silence = out.pull(19200)
        #expect(silence.allSatisfy { $0 == 0 })
        let samples = out.pull(100)
        #expect(samples.allSatisfy { $0 == 0.5 })
        out.heard = 19200
        #expect(near(presenter.clockSeconds, 10.0))
        // The clock never runs past what was rendered.
        out.heard = 1_000_000
        #expect(near(presenter.clockSeconds, 9.6 + 19300.0 / 48000))
    }

    @Test func volumeAndMute() {
        presenter.setExpectsAudio(true)
        presenter.latency = 0
        presenter.volume = 0.5
        audio(at: 1)
        #expect(out.pull(10).allSatisfy { $0 == 0.25 })
        presenter.isMuted = true
        #expect(out.pull(10).allSatisfy { $0 == 0 })
    }

    @Test func picturesFollowTheClock() {
        presenter.setExpectsAudio(true)
        audio(at: 10, seconds: 1)
        for i in 0..<10 { presenter.enqueueVideo(i, seconds: 10 + Double(i) / 30) }
        out.pull(48000)
        // Before the first picture's time: nothing to show yet.
        out.heard = 19200 - 480 // 9.99
        #expect(presenter.pictureForDisplay() == nil)
        out.heard = 19200 + 480 // 10.01
        let first = presenter.pictureForDisplay()
        #expect(first?.picture == 0)
        // Same time again: same picture, same sequence (nothing to redraw).
        #expect(presenter.pictureForDisplay()?.sequence == first?.sequence)
        // 10.1: pictures 1 and 2 were never shown (dropped), 3 is due.
        out.heard = 19200 + 4900 // 10.102
        #expect(presenter.pictureForDisplay()?.picture == 3)
        #expect(presenter.droppedPictures == 2)
        // Looking ahead one refresh.
        #expect(presenter.pictureForDisplay(ahead: 1.0 / 30)?.picture == 4)
        #expect(presenter.currentFrame() == 4)
    }

    @Test func pauseHoldsTheClockAndTheSamples() {
        presenter.setExpectsAudio(true)
        presenter.latency = 0
        audio(at: 10, seconds: 1)
        #expect(out.pull(4800).allSatisfy { $0 == 0.5 })
        out.heard = 4800
        #expect(near(presenter.clockSeconds, 10.1))
        presenter.setPaused(true)
        #expect(out.pull(24000).allSatisfy { $0 == 0 })
        out.heard = 28800
        #expect(near(presenter.clockSeconds, 10.1))
        #expect(near(presenter.bufferedSeconds, 0.9))
        // What is heard lags behind the callbacks by a varying amount: the clock does not sway with it.
        let held = presenter.clockSeconds
        out.heard = 27000
        #expect(presenter.clockSeconds == held)
        out.heard = 28800
        // Goes on where it was, without having run dry.
        presenter.setPaused(false)
        #expect(out.pull(4800).allSatisfy { $0 == 0.5 })
        out.heard = 33600
        #expect(near(presenter.clockSeconds, 10.2))
        #expect(presenter.underruns == 0)
    }

    @Test func stillIsShownAtOnceWithoutAClock() {
        presenter.setExpectsAudio(true)
        audio(at: 10, seconds: 1)
        presenter.enqueueVideo(1, seconds: 10.5)
        presenter.presentStill(2, seconds: 500)
        #expect(presenter.clockSeconds == nil)
        #expect(presenter.pictureForDisplay()?.picture == 2)
        #expect(out.stopped == 1)
        // Playing on starts the clock anew.
        audio(at: 500, seconds: 1)
        #expect(near(presenter.clockSeconds, 499.6))
    }

    @Test func underrunStopsTheClockUntilTheNextAudio() {
        presenter.setExpectsAudio(true)
        audio(at: 10)
        presenter.enqueueVideo(1, seconds: 10)
        out.pull(19200 + 4800)
        out.heard = 19200 + 2400
        #expect(presenter.pictureForDisplay()?.picture == 1)
        out.pull(100) // runs out
        #expect(presenter.underruns == 1)
        #expect(presenter.clockSeconds == nil)
        // The picture stays while buffering.
        #expect(presenter.pictureForDisplay()?.picture == 1)
        // Next audio anchors again, `latency` before it, from the next rendered frame.
        audio(at: 10.2)
        out.heard = 19200 + 4900
        #expect(near(presenter.clockSeconds, 9.8))
    }

    @Test func smallGapsArePaddedAndOverlapsCut() {
        presenter.setExpectsAudio(true)
        presenter.latency = 0
        audio(at: 10, seconds: 0.1, value: 1)
        audio(at: 10.15, seconds: 0.1, value: 2) // 50 ms gap → silence
        audio(at: 10.2, seconds: 0.1, value: 3) // 50 ms overlap → first half cut
        let s = out.pull(48000 * 3 / 10)
        #expect(s[0] == 1 && s[4799 * 2] == 1)
        #expect(s[4800 * 2] == 0 && s[7199 * 2] == 0)
        #expect(s[7200 * 2] == 2 && s[11999 * 2] == 2)
        #expect(s[12000 * 2] == 3 && s[14399 * 2] == 3)
        // Jitter below 30 ms is absorbed: samples stay contiguous.
        audio(at: 10.31, seconds: 0.01, value: 4)
        #expect(out.pull(1)[0] == 4)
    }

    @Test func timelineJumpReanchorsAndDropsQueuedPictures() {
        presenter.setExpectsAudio(true)
        audio(at: 10)
        presenter.enqueueVideo(1, seconds: 10)
        presenter.enqueueVideo(2, seconds: 10.5)
        out.pull(19200)
        out.heard = 19200
        #expect(presenter.pictureForDisplay()?.picture == 1)
        // The rest of the old audio is dropped; the new timeline starts at the next rendered frame.
        audio(at: 50)
        #expect(near(presenter.clockSeconds, 49.6))
        presenter.enqueueVideo(3, seconds: 50)
        out.pull(19200)
        out.heard = 19200 * 2
        // Picture 2 (old timeline) is gone; 3 is shown at the new timeline.
        #expect(presenter.pictureForDisplay()?.picture == 3)
    }

    @Test func tooMuchBufferedSkipsForward() {
        presenter.setExpectsAudio(true)
        presenter.maxBuffered = 2.45
        audio(at: 10)
        // Contiguous audio piling up while the output stalls: more than maxBuffered + latency ahead.
        for i in 1...30 { audio(at: 10 + Double(i) * 0.1) }
        // 12.5 is more than 2.85 s ahead of 9.6: anchored again at 12.5 − latency.
        #expect(near(presenter.clockSeconds, 12.1))
        #expect(near(presenter.bufferedSeconds, 1.0))
    }

    @Test func sampleRateChangeAndDisconnectOpenANewOutput() {
        presenter.setExpectsAudio(true)
        audio(at: 10)
        audio(at: 10.1, rate: 44100)
        #expect(out.started == 2 && out.stopped == 1 && out.sampleRate == 44100)
        #expect(near(presenter.clockSeconds, 9.7))
        out.disconnected = true
        audio(at: 10.2, rate: 44100)
        #expect(out.started == 3)
    }

    @Test func videoOnlyRunsOnTheMonotonicClock() throws {
        presenter.setExpectsAudio(false)
        presenter.enqueueVideo(1, seconds: 5)
        let c = try #require(presenter.clockSeconds)
        #expect(c >= 4.6 && c < 4.7)
        #expect(out.started == 0)
        // A picture far behind the clock starts it again.
        presenter.enqueueVideo(2, seconds: 100)
        #expect(near(presenter.clockSeconds, 99.6, 0.1))
    }

    @Test func flushKeepsThePictureClearRemovesIt() {
        presenter.setExpectsAudio(true)
        audio(at: 10)
        presenter.enqueueVideo(1, seconds: 10)
        out.pull(19200)
        out.heard = 19200
        #expect(presenter.pictureForDisplay()?.picture == 1)
        presenter.enqueueVideo(2, seconds: 10.1)
        presenter.flush()
        #expect(presenter.clockSeconds == nil)
        #expect(out.pull(10).allSatisfy { $0 == 0 })
        #expect(presenter.pictureForDisplay()?.picture == 1)
        presenter.clear()
        #expect(presenter.pictureForDisplay() == nil)
        #expect(out.stopped == 1)
    }

    @Test func silentOutputRunsInRealTime() throws {
        let silent = SilentAudioOutput()
        let rendered = Lock()
        var frames = 0
        #expect(silent.start(sampleRate: 48000) { _, n in rendered.withLock { frames += n } })
        WorkerThread.sleep(seconds: 0.3)
        let ts = try #require(silent.timestamp())
        silent.stop()
        let n = rendered.withLock { frames }
        #expect(n > 48000 / 10 && n < 48000 / 2, "\(n) frames in 0.3 s")
        #expect(abs(Int(ts.frame) - n) < 48000 / 20)
        #expect(silent.timestamp() == nil)
    }
}
