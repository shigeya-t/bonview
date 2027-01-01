import AVFoundation
import SwiftUI

@main
struct BonViewApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase
    @State private var nowPlaying: NowPlaying?
    @State private var pip: PictureInPicture?
    @State private var ads = Ads()
    /// Keep playing (audio only) when the app goes to the background or the screen is locked.
    @AppStorage("backgroundPlayback") private var backgroundPlayback = true
    /// Whether to reconnect when the app comes back to the foreground.
    @State private var resumeOnActive = false

    init() {
        NowPlaying.configureAudioSession()
    }

    var body: some Scene {
        WindowGroup {
            PlayerScreen()
                .environment(model)
                .environment(pip)
                .environment(ads)
                .onOpenURL { url in
                    // Opened in place from Files (`TSFile` holds the security scope while open).
                    model.openFile(url)
                }
                .onAppear {
                    if nowPlaying == nil {
                        let n = NowPlaying(model: model)
                        // Stopped by the user while in the background: don't reconnect on return.
                        n.onUserStop = { resumeOnActive = false }
                        n.start()
                        nowPlaying = n
                        let p = PictureInPicture(model: model)
                        p.onUserStop = { resumeOnActive = false }
                        p.start()
                        p.setAutomaticStart(backgroundPlayback)
                        pip = p
                    }
                    if model.currentProfile != nil, model.state == .idle { model.connect() }
                    ads.start()
                }
                .onChange(of: model.state) { _, state in
                    updateIdleTimer()
                    // Take the audio (stopping other apps' playback) only when something plays.
                    switch state {
                    case .connecting, .connected, .playingFile: NowPlaying.activateAudioSession()
                    default: break
                    }
                }
                .onChange(of: model.isFilePaused) { _, paused in
                    updateIdleTimer()
                    if !paused, model.isFileOpen { NowPlaying.activateAudioSession() }
                }
        }
        .onChange(of: backgroundPlayback) { _, on in pip?.setAutomaticStart(on) }
        .onChange(of: scenePhase) { old, phase in
            if old == .active { nowPlaying?.captureArtwork() }
            switch phase {
            case .background:
                model.saveProfilesNow()
                let live = model.state == .connected || model.state == .connecting
                let file = model.isFileOpen
                if pip?.isActive == true || (backgroundPlayback && (live || file)) {
                    // Audio continues. Stop decoding video unless the picture moved to a PiP window
                    // (which may start just after this; PictureInPicture re-enables video when it does).
                    if pip?.isActive != true { model.setVideoEnabled(false) }
                    resumeOnActive = live
                    model.saveEPG()
                } else if live {
                    // Release the tuner and save the guide.
                    resumeOnActive = true
                    model.disconnect()
                } else if file {
                    // Stays open where it is.
                    model.setFilePaused(true)
                    model.setVideoEnabled(false)
                }
                // After the saves above (same file queue): share what this device collected.
                model.exportSharedFiles()
            case .active:
                model.setVideoEnabled(true)
                switch model.state {
                case .playingFile where model.isFilePaused: break
                case .connecting, .connected, .playingFile: NowPlaying.activateAudioSession()
                default: break
                }
                // Reconnect if the stream was released, or was lost while in the background.
                if resumeOnActive {
                    resumeOnActive = false
                    switch model.state {
                    case .idle, .failed: model.connect()
                    default: break
                    }
                }
            default:
                break
            }
        }
    }

    /// Keep the screen on while something is playing.
    private func updateIdleTimer() {
        switch model.state {
        case .connected: UIApplication.shared.isIdleTimerDisabled = true
        case .playingFile: UIApplication.shared.isIdleTimerDisabled = !model.isFilePaused
        default: UIApplication.shared.isIdleTimerDisabled = false
        }
    }
}
