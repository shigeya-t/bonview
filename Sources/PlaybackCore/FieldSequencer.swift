/// One of the two fields of an interlaced frame: the even lines (0, 2, …) are the top field.
public enum PictureField: Sendable {
    case top, bottom

    var other: PictureField { self == .top ? .bottom : .top }
}

/// Turns decoded frames into the pictures to show when the renderer deinterlaces (Android): one per
/// field of an interlaced frame (59.94p), or its first field only (29.97p), together with the
/// neighbouring frames the filter looks at. An interlaced frame is therefore held until the next one
/// arrives; progressive frames pass straight through. Not thread-safe; one per decoder.
struct FieldSequencer<Frame> {
    struct Output {
        let frame: Frame
        /// The field to show; nil: the whole frame, as it is.
        let field: PictureField?
        /// Whether `field` is the later of the two: the other field's lines just before and after it
        /// are then in `frame` and `next`, else in `previous` and `frame`.
        var isSecondField = false
        /// The adjacent frames, unless there is a gap in the stream there.
        var previous: Frame?
        var next: Frame?
        /// 90 kHz.
        let pts: Int64?
    }

    private let mode: DeinterlaceMode
    private var held: (frame: Frame, first: PictureField, pts: Int64?)?
    /// The frame before `held` (or before the next one).
    private var previous: (frame: Frame, pts: Int64?)?
    /// Frame duration, for the second field when the next frame does not follow directly.
    private var duration: Int64 = 3003

    /// Frames further apart than this are not neighbours (a gap, a jump).
    private static var maxInterval: Int64 { 9000 }

    init(mode: DeinterlaceMode) { self.mode = mode }

    /// `firstField`: which field of an interlaced frame comes first; nil for a progressive frame.
    /// Frames come in presentation order.
    mutating func push(_ frame: Frame, firstField: PictureField?, pts: Int64?) -> [Output] {
        guard mode != .off else { return [Output(frame: frame, field: nil, pts: pts)] }
        var out: [Output] = []
        if let h = held {
            held = nil
            let follows = Self.follows(pts, h.pts)
            if follows, let a = h.pts, let b = pts { duration = b - a }
            out.append(Output(frame: h.frame, field: h.first, previous: previous?.frame,
                              next: follows ? frame : nil, pts: h.pts))
            if mode == .fieldRate {
                out.append(Output(frame: h.frame, field: h.first.other, isSecondField: true, previous: previous?.frame,
                                  next: follows ? frame : nil, pts: h.pts.map { $0 + duration / 2 }))
            }
            previous = (h.frame, h.pts)
        }
        if let p = previous, !Self.follows(pts, p.pts) { previous = nil }
        if let firstField {
            held = (frame, firstField, pts)
        } else {
            out.append(Output(frame: frame, field: nil, pts: pts))
            previous = (frame, pts)
        }
        return out
    }

    private static func follows(_ pts: Int64?, _ earlier: Int64?) -> Bool {
        guard let pts, let earlier else { return false }
        return pts > earlier && pts - earlier <= maxInterval
    }
}
