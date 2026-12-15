#if !canImport(Darwin)
import CFFmpeg

/// A decoded picture on Android: a reference to FFmpeg's frame in planar 8-bit YUV 4:2:0 (I420),
/// released when this object goes away. The pixels are not copied; they stay valid and unchanged
/// for the object's lifetime.
public final class VideoFrame: @unchecked Sendable {
    /// Colour matrix of the YUV values.
    public enum Matrix: Sendable {
        case bt601, bt709, bt2020
    }

    private let raw: OpaquePointer
    public let width: Int
    public let height: Int
    /// From the stream; (0, 0) or (n, 0) when unknown, which means square pixels.
    public let sampleAspectRatio: (num: Int, den: Int)

    package init(owning raw: OpaquePointer, sampleAspectRatio: (Int, Int)) {
        self.raw = raw
        width = Int(tv_frame_width(raw))
        height = Int(tv_frame_height(raw))
        self.sampleAspectRatio = sampleAspectRatio
    }

    deinit { tv_frame_release(raw) }

    /// Plane 0 = Y (width × height), 1 = U, 2 = V (each (width+1)/2 × (height+1)/2).
    public func plane(_ index: Int) -> UnsafePointer<UInt8>? {
        tv_frame_plane(raw, Int32(index))
    }

    /// Bytes per row of a plane.
    public func stride(_ index: Int) -> Int {
        Int(tv_frame_stride(raw, Int32(index)))
    }

    public var matrix: Matrix {
        switch Int(tv_frame_matrix(raw)) {
        case Int(TV_MATRIX_BT709): .bt709
        case Int(TV_MATRIX_BT2020): .bt2020
        default: .bt601
        }
    }

    /// Full 0–255 range (JPEG) rather than video range (16–235).
    public var isFullRange: Bool { tv_frame_full_range(raw) != 0 }

    /// Width the picture is shown at: `width` scaled by the sample aspect ratio (1440×1080 at
    /// 4:3 → 1920).
    public var displayWidth: Int {
        let (n, d) = sampleAspectRatio
        guard n > 0, d > 0 else { return width }
        // Bounded: a corrupt ratio must not make the picture absurdly wide or narrow.
        let ratio = min(max(Double(n) / Double(d), 0.25), 4)
        return Int((Double(width) * ratio).rounded())
    }
}
#endif
