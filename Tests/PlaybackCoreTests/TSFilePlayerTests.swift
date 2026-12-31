import CoreSupport
import Dispatch
import Foundation
@testable import PlaybackCore
import Testing
import TSCore
#if canImport(Android)
import Android
#endif

/// A recorded file played through `AudioClockPresenter` with its controls, on the real clock.
@Suite(.serialized) struct TSFilePlayerTests {
    /// 30 s of small MPEG-2 video with AAC, a key frame every half second.
    static let arguments = [
        "-f", "lavfi", "-i", "testsrc2=size=320x240:rate=30000/1001",
        "-f", "lavfi", "-i", "sine=frequency=440:sample_rate=48000", "-t", "30",
        "-c:v", "mpeg2video", "-b:v", "1M", "-g", "15", "-bf", "2", "-c:a", "aac", "-ac", "2",
    ]

    final class Playback {
        let presenter = PlaybackTests.makePresenter()
        let pipeline: MediaPipeline<AudioClockPresenter<DecodedPicture>>
        let player: TSFilePlayer<AudioClockPresenter<DecodedPicture>>
        private let lock = Lock()
        private var end: String??
        var progress: TSFileProgress { player.current }
        var finished: String?? { lock.withLock { end } }

        init(fd: Int32) {
            pipeline = MediaPipeline(presenter: presenter, callbackQueue: DispatchQueue(label: "test callbacks"))
            player = TSFilePlayer(file: TSFile(owning: fd), player: pipeline)
            player.onFinished = { e in self.lock.withLock { self.end = .some(e) } }
            player.start()
        }

        convenience init() throws {
            let url = try DecodeTests.makeTS("file30s", TSFilePlayerTests.arguments)
            self.init(fd: open(url.path, O_RDONLY))
        }

        func wait(_ what: String, within seconds: Double = 5, until condition: () -> Bool) {
            let deadline = monotonicSeconds() + seconds
            while !condition() {
                guard monotonicSeconds() < deadline else {
                    Issue.record("timed out: \(what), at \(self.progress)")
                    return
                }
                WorkerThread.sleep(seconds: 0.01)
            }
        }

        func sleep(_ seconds: Double) { WorkerThread.sleep(seconds: seconds) }

        func stop() {
            player.stop()
            pipeline.stop()
        }
    }

    @Test(.enabled(if: DecodeTests.canMake("file30s"))) func playPauseAndSeek() throws {
        let p = try Playback()
        defer { p.stop() }
        p.wait("the duration") { p.progress.canSeek }
        #expect(abs((p.progress.duration ?? 0) - 30) < 1)
        p.wait("playing") { p.progress.position > 0.5 }

        p.player.setPaused(true)
        p.sleep(0.2)
        let clock = p.presenter.clockSeconds
        #expect(clock != nil && p.progress.isPaused)
        p.sleep(0.4)
        #expect(p.presenter.clockSeconds == clock)
        p.player.setPaused(false)
        p.sleep(0.4)
        // It goes on from there, without a gap.
        let moved = (p.presenter.clockSeconds ?? 0) - (clock ?? 0)
        #expect(moved > 0.2 && moved < 0.6, "moved \(moved) s")
        #expect(p.presenter.underruns == 0)

        p.player.seek(to: 20)
        #expect(p.progress.position == 20)
        p.wait("playing at 20 s") { p.progress.position > 20.5 }
        #expect(p.progress.position < 22)
        // ffmpeg's streams start at 1.4 s.
        #expect(abs((p.presenter.clockSeconds ?? 0) - 1.4 - p.progress.position) < 1.5)
        p.player.skip(by: -10)
        p.wait("playing at 11 s") { p.progress.position > 11 }
        #expect(p.progress.position < 12.5)
    }

    @Test(.enabled(if: DecodeTests.canMake("file30s"))) func stillsWhilePausedAndScrubbing() throws {
        let p = try Playback()
        defer { p.stop() }
        p.wait("the duration") { p.progress.canSeek }
        p.wait("a picture") { p.presenter.pictureForDisplay() != nil }
        /// The still at `t`, 1.4 s being the start of the stream.
        func isStill(near t: Double) -> Bool {
            p.presenter.pictureForDisplay().map { abs($0.seconds - 1.4 - t) < 1.2 } ?? false
        }
        p.player.setPaused(true)
        p.player.seek(to: 12)
        p.wait("the picture at 12 s") { isStill(near: 12) }
        p.sleep(0.3)
        #expect(p.progress.position == 12 && p.progress.isPaused && p.presenter.clockSeconds == nil)

        p.player.setPaused(false)
        p.wait("playing from 12 s") { p.progress.position > 12.5 }
        #expect(p.progress.position < 14)

        for t in stride(from: 13.0, through: 25, by: 1) {
            p.player.seek(to: t, scrubbing: true)
            p.sleep(0.02)
        }
        p.wait("the picture at 25 s") { isStill(near: 25) }
        #expect(p.presenter.clockSeconds == nil && !p.progress.isPaused)
        p.player.seek(to: 5)
        p.wait("playing from 5 s") { p.progress.position > 5.5 }
        #expect(p.progress.position < 7)
    }

    @Test(.enabled(if: DecodeTests.canMake("file30s"))) func scanningAndTheEnd() throws {
        let p = try Playback()
        defer { p.stop() }
        p.wait("the duration") { p.progress.canSeek }
        p.player.scan(forward: true)
        #expect(p.progress.scanSpeed == 10)
        var pictures = Set<Int>()
        let start = monotonicSeconds()
        while monotonicSeconds() - start < 1 {
            if let picture = p.presenter.pictureForDisplay() { pictures.insert(picture.sequence) }
            p.sleep(0.01)
        }
        #expect(pictures.count >= 3, "pictures: \(pictures.count)")
        #expect(p.progress.position > 6 && p.progress.position < 14, "at \(p.progress.position) s")
        p.player.scan(forward: true)
        #expect(p.progress.scanSpeed == 30)
        // To the end, where it stays.
        p.wait("the end") { p.progress.isPaused }
        #expect(p.progress.scanSpeed == 0 && p.progress.position == p.progress.duration)
        // Back to the start, which plays.
        p.player.scan(forward: false)
        p.player.scan(forward: false)
        p.player.scan(forward: false)
        #expect(p.progress.scanSpeed == -60 && !p.progress.isPaused)
        p.wait("playing at the start") { p.progress.scanSpeed == 0 && p.progress.position > 0.5 }
        #expect(p.progress.position < 3)

        // Playing to the end: paused there, and play starts over.
        p.player.seek(to: 28.5)
        p.wait("the end") { p.progress.isPaused }
        #expect(p.finished == nil && p.progress.position == p.progress.duration)
        p.player.setPaused(false)
        p.wait("playing again") { p.progress.position > 0.5 && p.progress.position < 3 }
    }

    @Test(.enabled(if: DecodeTests.canMake("file30s"))) func stopLeavesThePipelineAlone() throws {
        let p = try Playback()
        p.wait("the duration") { p.progress.canSeek }
        p.player.scan(forward: true)
        p.sleep(0.1)
        p.stop()
        // Another stream plays with sound at once: neither held nor in still mode.
        let data = try Data(contentsOf: DecodeTests.makeTS("file30s", Self.arguments)).prefix(600_000)
        p.pipeline.reset()
        p.pipeline.feed(Data(data))
        p.wait("the clock") { (p.presenter.clockSeconds ?? 0) > 1.2 }
        p.pipeline.stop()
        #expect(p.finished == nil)
    }

    @Test(.enabled(if: DecodeTests.canMake("file30s"))) func pipesPlayWithoutSeeking() throws {
        let data = try Data(contentsOf: DecodeTests.makeTS("file30s", Self.arguments)).prefix(300_000)
        var fds: [Int32] = [0, 0]
        #expect(pipe(&fds) == 0)
        let out = fds[1]
        WorkerThread(name: "pipe") {
            data.withUnsafeBytes { buf in
                var done = 0
                while done < buf.count {
                    let n = write(out, buf.baseAddress! + done, buf.count - done)
                    if n <= 0 { break }
                    done += n
                }
            }
            close(out)
        }.start()
        let p = Playback(fd: fds[0])
        defer { p.stop() }
        p.wait("the clock") { p.presenter.clockSeconds != nil }
        p.player.seek(to: 1)
        #expect(!p.progress.canSeek)
        p.wait("the end", within: 8) { p.finished != nil }
        #expect(p.finished == .some(nil))
    }
}
