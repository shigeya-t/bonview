#if os(Android)
import Android
import CoreSupport
import FoundationEssentials
import PlaybackCore
import TSCore

extension Session {
    /// Plays a recorded TS (a file the user picked) through the player at real-time pace, as the
    /// Apple apps' `TSFileSource`: by PCR, or by the audio buffer for streams without one.
    /// `fd` belongs to the session from now on and is closed when reading ends. The state's
    /// connection is "file" while it plays; at the end of the file it goes back to "idle" and the
    /// last picture stays, as on Apple. `disconnect` (or another connect / file) stops it.
    func playFile(fd: Int32, name: String) {
        disconnect()
        let gen = lock.withLock { generation }
        update { s in
            s.connection = "file"
            s.fileName = name
            s.error = nil
        }
        let player = self.player
        player.reset()
        // Strong `self`: the reader ends soon after `disconnect` (also `destroy`'s) bumps the generation.
        WorkerThread(name: "TS file reader") {
            var readError: String?
            defer {
                close(fd)
                self.fileEnded(generation: gen, error: readError)
            }
            let chunk = 188 * 256
            var buffer = [UInt8](repeating: 0, count: chunk)
            var pacer = PCRPacer()
            while self.isCurrent(gen) {
                let count = buffer.withUnsafeMutableBytes { read(fd, $0.baseAddress, chunk) }
                if count < 0 {
                    if errno == EINTR { continue }
                    readError = "ファイルを読めません: \(String(cString: strerror(errno)))"
                    break
                }
                if count == 0 { break }
                let data = Data(buffer[0..<count])
                // `player.feed` is asynchronous and the buffer only counts decoded audio, so the
                // buffer alone can't pace the reader; the PCR can.
                var wait = pacer.delay(for: data, now: monotonicSeconds())
                while wait > 0 && self.isCurrent(gen) {
                    let step = min(wait, 0.05)
                    WorkerThread.sleep(seconds: step)
                    wait -= step
                }
                guard self.isCurrent(gen) else { break }
                player.feed(data)
                if !pacer.hasPCR {
                    // No PCR (yet): keep about 1 s queued; before the audio clock starts, cap the rate.
                    var waited = 0
                    while self.isCurrent(gen) && player.presenter.bufferedSeconds > 1.0 && waited < 400 {
                        WorkerThread.sleep(seconds: 0.01)
                        waited += 1
                    }
                    if player.presenter.bufferedSeconds == 0 { WorkerThread.sleep(seconds: 0.008) }
                }
            }
        }.start()
    }

    func isCurrent(_ gen: Int) -> Bool { lock.withLock { generation == gen } }

    private func fileEnded(generation gen: Int, error: String?) {
        // A reader stopped for an earlier file or connection must not end what plays now.
        guard isCurrent(gen) else { return }
        if let error {
            disconnect()
            update { s in
                s.connection = "failed"
                s.error = error
            }
        } else {
            // Show the captions still waiting for their time, then the last picture stays.
            player.finishInput()
            update { s in
                s.connection = "idle"
                s.fileName = nil
            }
        }
    }
}
#endif
