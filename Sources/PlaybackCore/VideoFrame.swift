#if !canImport(Darwin)
import CFFmpeg
import CoreSupport

/// A decoded picture on Android: a reference to FFmpeg's frame in planar 8-bit YUV 4:2:0 (I420),
/// released when this object goes away. The pixels are not copied; they stay valid and unchanged
/// for the object's lifetime.
public final class VideoFrame: @unchecked Sendable {
    /// Colour matrix of the YUV values.
    public enum Matrix: Sendable {
        case bt601, bt709, bt2020
    }

    private let raw: OpaquePointer
    /// Unique in the process: lets the renderer recognise a frame it has already uploaded.
    public let id: Int64
    public let width: Int
    public let height: Int
    /// From the stream; (0, 0) or (n, 0) when unknown, which means square pixels.
    public let sampleAspectRatio: (num: Int, den: Int)

    package init(owning raw: OpaquePointer, sampleAspectRatio: (Int, Int)) {
        self.raw = raw
        id = Self.nextID()
        width = Int(tv_frame_width(raw))
        height = Int(tv_frame_height(raw))
        self.sampleAspectRatio = sampleAspectRatio
    }

    deinit { tv_frame_release(raw) }

    private static let idLock = Lock()
    nonisolated(unsafe) private static var lastID: Int64 = 0
    private static func nextID() -> Int64 { idLock.withLock { lastID += 1; return lastID } }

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

    /// The field that comes first in an interlaced frame; nil for a progressive one.
    var firstField: PictureField? {
        switch Int(tv_frame_fields(raw)) {
        case Int(TV_FIELDS_TOP_FIRST): .top
        case Int(TV_FIELDS_BOTTOM_FIRST): .bottom
        default: nil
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

/// A picture to show: a frame, or one field of an interlaced frame that the renderer completes with
/// the lines of the fields around it (`FieldSequencer`).
public struct VideoPicture: Sendable {
    public let frame: VideoFrame
    /// The field to show; nil: the whole frame.
    public let field: PictureField?
    /// Whether `field` is the later one of the frame.
    public let isSecondField: Bool
    /// The adjacent frames; nil next to a gap (the filter then works within the field).
    public let previous: VideoFrame?
    public let next: VideoFrame?

    init(_ output: FieldSequencer<VideoFrame>.Output) {
        frame = output.frame
        field = output.field
        isSecondField = output.isSecondField
        previous = output.previous
        next = output.next
    }

    public var displayWidth: Int { frame.displayWidth }
    public var height: Int { frame.height }
}
#endif
