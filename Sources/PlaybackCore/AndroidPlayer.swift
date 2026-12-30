#if canImport(CAAudio)
import Dispatch

/// The Android player: the shared pipeline presenting through AAudio and the renderer's
/// `pictureForDisplay` calls.
public typealias AndroidPlayer = MediaPipeline<AudioClockPresenter<VideoPicture>>

extension AudioClockPresenter where Picture == VideoPicture {
    /// AAudio output (silent clock when there is no usable output).
    public convenience init() {
        self.init(output: { AAudioOutput() }, pictureSize: { PictureSize(width: $0.displayWidth, height: $0.height) })
    }
}

extension MediaPipeline where Presenter == AudioClockPresenter<VideoPicture> {
    /// There is no main dispatch queue to deliver to on Android: callbacks come on `callbackQueue`
    /// (serial), and the app hands them to its UI thread.
    public convenience init(callbackQueue: DispatchQueue = DispatchQueue(label: "bonview.player.callbacks")) {
        self.init(presenter: AudioClockPresenter(), callbackQueue: callbackQueue)
    }
}
#endif
