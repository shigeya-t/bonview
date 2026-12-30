@testable import PlaybackCore
import Testing

@Suite struct FieldSequencerTests {
    /// "frame field pts previous next" of each picture; ' marks the second field.
    private func run(_ mode: DeinterlaceMode, _ frames: [(name: String, first: PictureField?, pts: Int64?)]) -> [String] {
        var s = FieldSequencer<String>(mode: mode)
        return frames.flatMap { s.push($0.name, firstField: $0.first, pts: $0.pts) }.map { o in
            let field = switch o.field { case .top: "top"; case .bottom: "bottom"; case nil: "whole" }
            return "\(o.frame) \(field)\(o.isSecondField ? "'" : "") \(o.pts.map { "\($0)" } ?? "-") \(o.previous ?? "-") \(o.next ?? "-")"
        }
    }

    @Test func fieldRateShowsBothFieldsWithTheirNeighbours() {
        #expect(run(.fieldRate, [("a", .top, 0), ("b", .top, 3003), ("c", .bottom, 6006), ("d", .top, 9009)]) == [
            "a top 0 - b", "a bottom' 1501 - b",
            "b top 3003 a c", "b bottom' 4504 a c",
            "c bottom 6006 b d", "c top' 7507 b d",
        ])
    }

    @Test func frameRateShowsTheFirstField() {
        #expect(run(.frameRate, [("a", .top, 0), ("b", .top, 3003), ("c", .top, 6006)]) == ["a top 0 - b", "b top 3003 a c"])
    }

    @Test func offAndProgressiveFramesPassWithoutDelay() {
        #expect(run(.off, [("a", .top, 0), ("b", nil, 3003)]) == ["a whole 0 - -", "b whole 3003 - -"])
        #expect(run(.fieldRate, [("a", nil, 0), ("b", nil, 1501)]) == ["a whole 0 - -", "b whole 1501 - -"])
        // Mixed: order is kept, and a progressive frame is as good a neighbour as any.
        #expect(run(.fieldRate, [("a", nil, 0), ("b", .top, 3003), ("c", nil, 6006)]) == [
            "a whole 0 - -", "b top 3003 a c", "b bottom' 4504 a c", "c whole 6006 - -",
        ])
    }

    @Test func framesAcrossAGapAreNotNeighbours() {
        // Forward, backward, and unknown times.
        #expect(run(.fieldRate, [("a", .top, 0), ("b", .top, 3600), ("c", .top, 900_000), ("d", .top, 90_000), ("e", .top, nil),
                                 ("f", .top, 93_000)]) == [
            "a top 0 - b", "a bottom' 1800 - b",
            "b top 3600 a -", "b bottom' 5400 a -",
            "c top 900000 - -", "c bottom' 901800 - -",
            "d top 90000 - -", "d bottom' 91800 - -",
            "e top - - -", "e bottom' - - -",
        ])
    }
}
