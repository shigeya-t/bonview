import CoreGraphics
import PlaybackCore

/// The Apple player: the shared pipeline presenting through `AVPresenter`.
public typealias TSPlayer = MediaPipeline<AVPresenter>

extension AVPresenter: MediaPresenter {
    public typealias VideoSize = CGSize
}

extension MediaPipeline where Presenter == AVPresenter {
    /// Callbacks on the main queue.
    public convenience init() {
        self.init(presenter: AVPresenter())
    }
}
