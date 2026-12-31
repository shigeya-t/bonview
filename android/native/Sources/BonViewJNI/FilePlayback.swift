#if os(Android)
import CoreSupport
import FoundationEssentials
import PlaybackCore
import TSCore

typealias AndroidFilePlayer = TSFilePlayer<AudioClockPresenter<VideoPicture>>

/// What `NativeCore.fileControl` does to the file being played; keep in step with Kotlin's `FileCommand`.
enum FileCommand: Int32 {
    case pause, play
    /// To `value` seconds from the start.
    case seek
    /// The same while the seek bar is dragged: only pictures, until a `seek`.
    case scrub
    /// By `value` seconds.
    case skip
    /// 早送り, or 早戻し with a negative `value`; again: faster.
    case scan
}

extension Session {
    /// Plays a recorded TS (a file the user picked) with `TSFilePlayer`, as the Apple apps do.
    /// `fd` belongs to the session from now on. The state's connection is "file" while it is open,
    /// also paused and at its end, and `file` says where it is; a file that can't be sought in goes
    /// back to "idle" at the end, with the last picture kept. `disconnect` (or another connect /
    /// file) closes it.
    func playFile(fd: Int32, name: String) {
        let file = TSFilePlayer(file: TSFile(owning: fd), player: player)
        disconnect()
        player.reset()
        file.onProgress = { [weak self, weak file] in
            guard let self, let file, self.isOpen(file) else { return }
            self.update { s in
                // Read here, so that an earlier position can't overwrite a later one.
                if self.filePlayer === file { s.file = .init(file.current) }
            }
        }
        file.onFinished = { [weak self, weak file] error in
            guard let self, let file else { return }
            self.fileEnded(file, error: error)
        }
        update { s in
            filePlayer = file
            s.connection = "file"
            s.fileName = name
            s.file = .init(file.current)
            s.error = nil
        }
        file.start()
    }

    func controlFile(_ command: FileCommand, value: Double) {
        guard let file = lock.withLock({ filePlayer }) else { return }
        switch command {
        case .pause: file.setPaused(true)
        case .play: file.setPaused(false)
        case .seek: file.seek(to: value)
        case .scrub: file.seek(to: value, scrubbing: true)
        case .skip: file.skip(by: value)
        case .scan: file.scan(forward: value >= 0)
        }
    }

    /// Off while nothing shows the picture: only the sound is decoded.
    func setVideoEnabled(_ on: Bool) {
        player.setVideoEnabled(on)
        // A paused file may have been moved meanwhile.
        if on { lock.withLock { filePlayer }?.redraw() }
    }

    private func isOpen(_ file: AndroidFilePlayer) -> Bool {
        lock.withLock { filePlayer === file }
    }

    private func fileEnded(_ file: AndroidFilePlayer, error: String?) {
        // One stopped for another file or connection must not end what plays now.
        guard isOpen(file) else { return }
        if let error {
            disconnect()
            update { s in
                s.connection = "failed"
                s.error = error
            }
        } else {
            update { s in
                guard filePlayer === file else { return }
                filePlayer = nil
                s.connection = "idle"
                s.fileName = nil
                s.file = nil
            }
        }
    }
}

extension SessionState.File {
    init(_ p: TSFileProgress) {
        self.init(position: p.position, duration: p.duration, isPaused: p.isPaused, scanSpeed: p.scanSpeed)
    }
}
#endif
