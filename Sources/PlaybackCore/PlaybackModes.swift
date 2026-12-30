import CFFmpeg

/// How interlaced, software-decoded video (MPEG-2 1080i) is deinterlaced: with bwdif in the decoder on
/// Apple platforms, by the renderer on Android (`FieldSequencer`, `gl.c`).
public enum DeinterlaceMode: String, CaseIterable, Sendable {
    case off
    /// One frame per frame (29.97p): roughly half the deinterlace / conversion / display work.
    case frameRate
    /// One frame per field (59.94p): smoothest motion.
    case fieldRate

    var cValue: Int32 {
        switch self {
        case .off: Int32(TV_DEINTERLACE_OFF)
        case .frameRate: Int32(TV_DEINTERLACE_FRAME_RATE)
        case .fieldRate: Int32(TV_DEINTERLACE_FIELD_RATE)
        }
    }
}

/// 二重音声 (dual-mono) output selection.
public enum DualMonoMode: Int32, CaseIterable, Sendable {
    case both = 0
    case main = 1
    case sub = 2

    /// Short form for the toolbar switch.
    public var shortLabel: String {
        switch self {
        case .both: return "主+副"
        case .main: return "主"
        case .sub: return "副"
        }
    }

    public var label: String {
        switch self {
        case .both: return "主+副"
        case .main: return "主音声"
        case .sub: return "副音声"
        }
    }

    /// Label of this choice, with the two languages from the EIT when they are known (日本語 / 英語):
    /// `AudioComponent.dualMonoNames`.
    public func label(languages: (main: String, sub: String)?, short: Bool = false) -> String {
        switch (self, languages) {
        case (.main, let n?): return n.main
        case (.sub, let n?): return n.sub
        default: return short ? shortLabel : label
        }
    }
}
