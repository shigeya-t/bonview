import Foundation
import MediaCore

extension TSFile {
    /// Opens a recorded .ts / .m2ts file. Files picked on iOS (and sandboxed URLs) are
    /// security-scoped: access is kept until the file is closed.
    convenience init(url: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        let fd = open(url.path, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else {
            let error = POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            if scoped { url.stopAccessingSecurityScopedResource() }
            throw error
        }
        self.init(owning: fd) { if scoped { url.stopAccessingSecurityScopedResource() } }
    }
}

// MARK: - Playing a file

extension AppModel {
    /// Connected to a server or about to be, or a file is open (also paused).
    var isActive: Bool {
        switch state {
        case .connecting, .connected, .playingFile: true
        case .idle, .failed: false
        }
    }

    var isFileOpen: Bool { if case .playingFile = state { true } else { false } }

    /// Something can be seen and heard, or is about to be.
    var isPlaying: Bool { isActive && !isFilePaused }

    /// Live TV can't pause; a file can.
    func setFilePaused(_ paused: Bool) { filePlayer?.setPaused(paused) }

    /// The play / pause button: from 早送り / 早戻し it goes back to playing.
    func toggleFilePause() {
        guard let filePlayer else { return }
        filePlayer.setPaused(!(filePlayer.current.isPaused || filePlayer.current.scanSpeed != 0))
    }

    /// `scrubbing`: the seek bar is being dragged; end with a call without it.
    func seekFile(to seconds: Double, scrubbing: Bool = false) { filePlayer?.seek(to: seconds, scrubbing: scrubbing) }

    func skipFile(by seconds: Double) { filePlayer?.skip(by: seconds) }

    func scanFile(forward: Bool) { filePlayer?.scan(forward: forward) }

    /// Off while nothing shows the picture (iOS in the background): only the sound is decoded.
    func setVideoEnabled(_ on: Bool) {
        player.setVideoEnabled(on)
        let wasOff = !isVideoEnabled
        isVideoEnabled = on
        // A paused file may have been moved meanwhile, and the system may have dropped the picture.
        if on, wasOff { filePlayer?.redraw() }
    }
}
