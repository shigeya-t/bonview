import CoreSupport
#if canImport(CoreVideo)
import CoreVideo
#endif
import Dispatch
import Foundation
@testable import PlaybackCore
import Testing
import TSCore

/// The Android playback path end to end: a TS fed at its real rate through `MediaPipeline` into
/// `AudioClockPresenter`, with a renderer asking for pictures at about 60 Hz. On Android the audio
/// goes to AAudio (the silent clock when the device has no output); elsewhere the silent clock.
@Suite(.serialized) struct PlaybackTests {
    static func makePresenter() -> AudioClockPresenter<DecodedPicture> {
        #if canImport(CoreVideo)
        AudioClockPresenter(output: { SilentAudioOutput() },
                            pictureSize: { PictureSize(width: CVPixelBufferGetWidth($0), height: CVPixelBufferGetHeight($0)) })
        #else
        AudioClockPresenter()
        #endif
    }

    @Test(.enabled(if: DecodeTests.canMake("mpeg2i"))) func picturesStayInSyncWithTheAudioClock() throws {
        let url = try DecodeTests.makeTS("mpeg2i", DecodeTests.mpeg2iArguments)
        let data = try Data(contentsOf: url)
        let presenter = Self.makePresenter()
        let player = MediaPipeline(presenter: presenter, callbackQueue: DispatchQueue(label: "test callbacks"))
        let selected = Lock()
        var gotSelection = false
        player.onSelectionChanged = { sel in selected.withLock { gotSelection = gotSelection || sel != nil } }

        // The stream is 3 s long: feed it proportionally to the time elapsed, 0.5 s ahead.
        let duration = 3.0, lead = 0.5, chunk = 188 * 64
        let start = monotonicSeconds()
        var fed = 0
        var shown = 0, lastSequence = -1
        var lateness: [Double] = []
        var clockSamples: [(wall: Double, clock: Double)] = []
        while monotonicSeconds() - start < duration + 1 {
            let elapsed = monotonicSeconds() - start
            let due = min(data.count, Int(Double(data.count) * (elapsed + lead) / duration) / chunk * chunk + chunk)
            while fed < due {
                let n = min(chunk, data.count - fed)
                player.feed(data.subdata(in: fed..<(fed + n)))
                fed += n
            }
            if let clock = presenter.clockSeconds {
                clockSamples.append((monotonicSeconds(), clock))
                if let p = presenter.pictureForDisplay(), p.sequence != lastSequence {
                    lastSequence = p.sequence
                    shown += 1
                    // Against the clock read after the choice: the presenter chose with its own
                    // reading, which comes later than `clock` (the thread may be preempted in
                    // between under load) and not later than this one.
                    lateness.append((presenter.clockSeconds ?? clock) - p.seconds)
                }
            }
            WorkerThread.sleep(seconds: 1.0 / 60)
        }
        player.stop()
        #expect(selected.withLock { gotSelection })

        // About 2.5 s of 59.94 fields reach the screen (the first 0.4 s is the start-up latency).
        #expect(shown > 90, "pictures shown: \(shown), dropped \(presenter.droppedPictures)")
        // Each picture is shown when its time has come, within about a refresh.
        let sorted = lateness.sorted()
        let median = sorted.isEmpty ? 1 : sorted[sorted.count / 2]
        #expect((sorted.first ?? -1) >= -0.001, "shown early by \(-(sorted.first ?? 0)) s")
        #expect(median < 0.025, "median lateness \(median) s")
        #expect((sorted.last ?? 1) < 0.1, "max lateness \(sorted.last ?? 1) s")
        // The clock runs at the output's real rate (AAudio timestamps on Android) and only stops at
        // the end of the stream.
        #expect(presenter.underruns <= 1, "underruns: \(presenter.underruns)")
        let running = clockSamples.filter { $0.wall - start > 1.0 && $0.wall - start < 2.5 }
        if let a = running.first, let b = running.last, b.wall - a.wall > 1 {
            let speed = (b.clock - a.clock) / (b.wall - a.wall)
            #expect(abs(speed - 1) < 0.03, "clock speed \(speed)")
        } else {
            Issue.record("the clock did not run between 1 s and 2.5 s")
        }
        print("PlaybackTests: shown \(shown), dropped \(presenter.droppedPictures), median lateness \(median), fallback output \(presenter.isUsingFallbackOutput)")
    }
}

@Suite struct DualMonoLabelTests {
    @Test func labelsUseLanguagesWhenKnown() {
        #expect(DualMonoMode.allCases == [.both, .main, .sub])  // the Android state's order (raw values)
        #expect(DualMonoMode.allCases.map { $0.label(languages: nil) } == ["主+副", "主音声", "副音声"])
        #expect(DualMonoMode.allCases.map { $0.label(languages: nil, short: true) } == ["主+副", "主", "副"])
        let names = (main: "日本語", sub: "英語")
        #expect(DualMonoMode.allCases.map { $0.label(languages: names) } == ["主+副", "日本語", "英語"])
    }
}
