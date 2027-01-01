import AVFoundation
import MediaCore
import MediaPlayer
import TSCore
import UIKit
import os

private let audioLog = Logger(subsystem: "BonView", category: "audio-session")

/// Audio session, Control Center / lock screen "Now Playing" and remote commands (headphones,
/// Control Center, CarPlay-style controls).
///
/// Live TV cannot pause: pause stops the stream and releases the tuner, play connects again.
/// Next / previous track step through the channel list. A recorded file does pause, and has the
/// skip buttons and the scrubber instead.
@MainActor
final class NowPlaying {
    private let model: AppModel
    private var artwork: MPMediaItemArtwork?
    private var artworkKey = ""
    private var artworkTask: Task<Void, Never>?
    /// Something was playing since launch (keeps the app in Control Center after a stop).
    private var hasPlayed = false
    private var lastInfoKey = ""
    /// The file position last published, and when: the system goes on from it by itself.
    private var publishedPosition: (seconds: Double, at: TimeInterval, rate: Double)?
    /// When the info was last published: its elapsed time is as of then.
    private var publishedAt: TimeInterval = 0
    /// A call or Siri paused the file.
    private var pausedByInterruption = false
    private var observers: [NSObjectProtocol] = []
    /// The user stopped playback (Control Center, headphones, lock screen).
    var onUserStop: (() -> Void)?

    init(model: AppModel) {
        self.model = model
    }

    /// Category only: activating the session stops other apps' audio, so that waits until
    /// something plays (`activateAudioSession`).
    static func configureAudioSession() {
        // Long-form video routes: AirPlay speakers / Apple TV, Bluetooth and wired outputs.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, policy: .longFormVideo)
    }

    static func activateAudioSession() {
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    func start() {
        Self.configureAudioSession()
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in self?.play() ?? .commandFailed }
        center.pauseCommand.addTarget { [weak self] _ in self?.pause() ?? .commandFailed }
        center.stopCommand.addTarget { [weak self] _ in self?.stop() ?? .commandFailed }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            guard let self else { return .commandFailed }
            return self.model.isPlaying ? self.pause() : self.play()
        }
        center.nextTrackCommand.addTarget { [weak self] _ in self?.step(1) ?? .commandFailed }
        center.previousTrackCommand.addTarget { [weak self] _ in self?.step(-1) ?? .commandFailed }
        for c in [center.seekForwardCommand, center.seekBackwardCommand, center.changePlaybackRateCommand] { c.isEnabled = false }
        // Enabled while a file is open (`updateCommands`).
        center.skipBackwardCommand.preferredIntervals = [NSNumber(value: FileSkip.back)]
        center.skipForwardCommand.preferredIntervals = [NSNumber(value: FileSkip.forward)]
        center.skipBackwardCommand.addTarget { [weak self] _ in self?.seekFile { $0.skipFile(by: -FileSkip.back) } ?? .commandFailed }
        center.skipForwardCommand.addTarget { [weak self] _ in self?.seekFile { $0.skipFile(by: FileSkip.forward) } ?? .commandFailed }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let t = event.positionTime
            return self?.seekFile { $0.seekFile(to: t) } ?? .commandFailed
        }
        updateCommands()

        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
            guard let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            guard type == .ended else {
                MainActor.assumeIsolated {
                    guard let self, self.model.isFileOpen, self.model.isPlaying else { return }
                    self.pausedByInterruption = true
                    self.model.setFilePaused(true)
                }
                return
            }
            let options = AVAudioSession.InterruptionOptions(rawValue: n.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            MainActor.assumeIsolated {
                // Phone call / Siri over: take the audio back only when the system says to (the
                // user may have started other audio meanwhile; play resumes it then).
                guard let self else { return }
                let resumesFile = self.pausedByInterruption
                self.pausedByInterruption = false
                guard self.model.isActive, options.contains(.shouldResume) else { return }
                if !self.model.isFileOpen {
                    self.resume()
                } else if resumesFile {
                    _ = self.play()
                }
            }
        })
        observers.append(nc.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] n in
            let reason = (n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init)
            MainActor.assumeIsolated {
                audioLog.info("route change reason=\(reason?.rawValue ?? 999, privacy: .public) outputs=\(AVAudioSession.sharedInstance().currentRoute.outputs.map(\.portType.rawValue).joined(separator: ","), privacy: .public) \(AVAudioSession.sharedInstance().currentRoute.outputs.map(\.portName).joined(separator: ","), privacy: .private)")
                guard let self else { return }
                // Headphones unplugged / Bluetooth gone: stop rather than play out of the speaker.
                if reason == .oldDeviceUnavailable, self.model.isPlaying {
                    _ = self.pause()
                    return
                }
                self.applyRouteLatency()
            }
        })
        applyRouteLatency()
        observe()
    }

    private func play() -> MPRemoteCommandHandlerStatus {
        if model.isFileOpen {
            Self.activateAudioSession()
            model.setFilePaused(false)
            return .success
        }
        guard model.currentProfile != nil else { return .noActionableNowPlayingItem }
        if model.isActive {
            // Still connected but the audio was taken by an interruption that did not resume.
            resume()
        } else {
            Self.activateAudioSession()
            model.connect()
        }
        return .success
    }

    private func resume() {
        Self.activateAudioSession()
        model.player.resync()
    }

    /// Live TV can't pause: it stops.
    private func pause() -> MPRemoteCommandHandlerStatus {
        guard model.isFileOpen else { return stop() }
        model.setFilePaused(true)
        return .success
    }

    private func seekFile(_ body: (AppModel) -> Void) -> MPRemoteCommandHandlerStatus {
        guard model.fileProgress?.canSeek == true else { return .commandFailed }
        body(model)
        return .success
    }

    /// A file has skip buttons and a scrubber where live TV has the channel buttons.
    private func updateCommands() {
        let center = MPRemoteCommandCenter.shared()
        let file = model.isFileOpen
        let seekable = model.fileProgress?.canSeek ?? false
        for c in [center.nextTrackCommand, center.previousTrackCommand] where c.isEnabled == file { c.isEnabled = !file }
        for c in [center.skipForwardCommand, center.skipBackwardCommand, center.changePlaybackPositionCommand] where c.isEnabled != seekable {
            c.isEnabled = seekable
        }
    }

    private func stop() -> MPRemoteCommandHandlerStatus {
        if model.isActive {
            model.disconnect()
            onUserStop?()
        }
        return .success
    }

    private func step(_ delta: Int) -> MPRemoteCommandHandlerStatus {
        guard model.state == .connected, !model.spaces.isEmpty else { return .commandFailed }
        model.stepChannel(delta)
        return .success
    }

    /// AirPlay adds seconds of output latency; give the audio renderer more data ahead of the clock
    /// and hold the clock until the receiver has buffered (else its audio lags the picture).
    private func applyRouteLatency() {
        let airPlay = AVAudioSession.sharedInstance().currentRoute.outputs.contains { $0.portType == .airPlay }
        let presenter = model.player.presenter
        let latency = airPlay ? 2.0 : 0.4
        audioLog.info("output latency \(AVAudioSession.sharedInstance().outputLatency, privacy: .public) s, AirPlay \(airPlay, privacy: .public)")
        guard presenter.latency != latency || presenter.waitsForOutput != airPlay else { return }
        presenter.latency = latency
        presenter.maxBuffered = airPlay ? 4.0 : 2.5
        presenter.waitsForOutput = airPlay
        model.player.resync()
    }

    // MARK: - Now Playing info

    private func observe() {
        withObservationTracking {
            update()
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
    }

    private func update() {
        let playing = model.isPlaying
        let file = model.fileProgress
        updateCommands()
        let channel = model.channelTitle
        let event: EventInfo? = if case .connected = model.state { model.presentEvent } else { nil }
        let clock = model.programClock
        if playing { hasPlayed = true }
        guard hasPlayed else { return }

        // Re-publish only when what is shown changes (the system extrapolates elapsed time).
        let key = "\(playing)|\(channel)|\(event.map { "\($0.eventID)|\($0.title)" } ?? "-")|\(file?.duration ?? -1)|\(file?.scanSpeed ?? 0)"
        let now = ProcessInfo.processInfo.systemUptime
        let jumped = if let file, let p = publishedPosition { abs(p.seconds + (now - p.at) * p.rate - file.position) > 1.5 } else { false }
        guard key != lastInfoKey || jumped else { return }
        lastInfoKey = key
        let rate = playing ? file.map { $0.scanSpeed == 0 ? 1.0 : Double($0.scanSpeed) } ?? 1.0 : 0.0
        publishedPosition = file.map { ($0.position, now, rate) }

        var info: [String: Any] = [
            MPMediaItemPropertyTitle: event?.title ?? channel,
            MPMediaItemPropertyArtist: event == nil ? "BonView" : channel,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue,
            MPNowPlayingInfoPropertyPlaybackRate: rate,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
        ]
        if let file {
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = file.position
            if let duration = file.duration { info[MPMediaItemPropertyPlaybackDuration] = duration }
        } else if let ev = event, let start = ev.start, let duration = ev.duration, duration > 0 {
            // Programme progress as the scrubber (seeking is disabled).
            info[MPMediaItemPropertyPlaybackDuration] = duration
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = min(max(0, (clock ?? Date()).timeIntervalSince(start)), duration)
        } else {
            info[MPNowPlayingInfoPropertyIsLiveStream] = true
        }
        if let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        publishedAt = now
        if playing { scheduleArtwork(for: channel) }
    }

    /// Use a frame of the channel as artwork once the picture is up (not possible in the background,
    /// where video is not decoded; the previous artwork stays). `captureArtwork` renews it later.
    private func scheduleArtwork(for channel: String) {
        guard channel != artworkKey else { return }
        artworkTask?.cancel()
        artworkTask = Task { @MainActor [weak self] in
            for _ in 0..<10 {
                try? await Task.sleep(for: .seconds(2))
                guard let self, !Task.isCancelled, self.model.channelTitle == channel else { return }
                if UIApplication.shared.applicationState == .background { continue }
                // Right after a channel change the frozen picture of the previous channel is still
                // the current frame: wait until the new stream plays (the clock is re-anchored).
                guard !self.model.isTuning, self.model.player.presenter.clockSeconds != nil,
                      let pb = self.model.player.presenter.currentFrame() else { continue }
                // Core Image conversion off the main thread.
                nonisolated(unsafe) let frame = pb
                let cg = await Task.detached(priority: .utility) { FrameSnapshot.cgImage(from: frame) }.value
                guard let cg, !Task.isCancelled, self.model.channelTitle == channel else { continue }
                self.setArtwork(cg, for: channel)
                return
            }
        }
    }

    /// The app is being left or the screen locked: the picture on screen now becomes the artwork, as
    /// none is decoded in the background. Called while the app is still inactive: the GPU is not
    /// available to Core Image once it is in the background (the artwork then stays as it was).
    func captureArtwork() {
        guard model.isActive, !model.isTuning else { return }
        let presenter = model.player.presenter
        // Live, a stopped clock means that the frozen picture may be the previous channel's.
        guard model.isFileOpen || presenter.clockSeconds != nil, let pb = presenter.currentFrame() else { return }
        let channel = model.channelTitle
        nonisolated(unsafe) let frame = pb
        Task { @MainActor [weak self] in
            let cg = await Task.detached(priority: .userInitiated) { FrameSnapshot.cgImage(from: frame) }.value
            guard let self, let cg, self.model.isActive, self.model.channelTitle == channel else { return }
            self.artworkTask?.cancel()
            self.setArtwork(cg, for: channel)
        }
    }

    private func setArtwork(_ cg: CGImage, for channel: String) {
        let image = UIImage(cgImage: cg)
        artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        artworkKey = channel
        guard var info = MPNowPlayingInfoCenter.default().nowPlayingInfo else { return }
        info[MPMediaItemPropertyArtwork] = artwork
        // Published again, the elapsed time counts from now: bring it up to date.
        let now = ProcessInfo.processInfo.systemUptime
        if let elapsed = info[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? Double,
           let rate = info[MPNowPlayingInfoPropertyPlaybackRate] as? Double {
            let duration = info[MPMediaItemPropertyPlaybackDuration] as? Double ?? .infinity
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = min(max(0, elapsed + (now - publishedAt) * rate), duration)
        }
        publishedAt = now
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
