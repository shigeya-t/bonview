/// Unwraps 33-bit 90 kHz timestamps into a continuous 64-bit timeline. Applied to PES
/// timestamps before decoding, so the decoders and filters (bwdif interpolates field times)
/// never see the wrap.
package struct PTSUnwrapper {
    private var offset: Int64 = 0
    private var last: Int64?
    package static let wrap: Int64 = 1 << 33

    package init() {}

    package mutating func reset() { offset = 0; last = nil }

    /// Unwraps an audio/video PTS and moves the timeline along.
    package mutating func ticks(_ raw: Int64) -> Int64 {
        let v = peek(raw)
        offset = v - (raw & (Self.wrap - 1))
        last = v
        return v
    }

    /// The unwrapped value nearest the timeline, without moving it (DTS, caption PTS: a bogus
    /// value there cannot shift audio and video).
    package func peek(_ raw: Int64) -> Int64 {
        var v = (raw & (Self.wrap - 1)) + offset
        if let l = last {
            if v - l < -(Self.wrap / 2) { v += Self.wrap }
            else if v - l > Self.wrap / 2 { v -= Self.wrap }
        }
        return v
    }
}
