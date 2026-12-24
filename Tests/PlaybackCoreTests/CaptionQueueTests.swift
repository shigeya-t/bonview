import Testing
@testable import PlaybackCore
@testable import TSCore

struct CaptionQueueTests {
    /// Frames are told apart by their plane width.
    private func frame(_ n: Int) -> CaptionFrame {
        var f = CaptionFrame()
        f.planeWidth = Double(n)
        return f
    }

    private func steps(_ s: (Double, Int)...) -> [CaptionStep] { s.map { CaptionStep(delay: $0.0, frame: frame($0.1)) } }

    @Test func waitsRunFromThePresentationTime() {
        var q = CaptionQueue()
        q.add(steps((0, 1), (1.5, 2)), start: 10, superimpose: false, clock: 9)
        #expect(q.due(clock: 9.9).caption == nil)
        #expect(q.due(clock: 10).caption == frame(1))
        #expect(q.due(clock: 11.4).caption == nil)
        #expect(q.due(clock: 11.5).caption == frame(2))
        #expect(q.isEmpty)
    }

    /// The next statement ends the waits of the one before; otherwise its text would be cleared early.
    @Test func nextStatementCutsTheWait() {
        var q = CaptionQueue()
        q.add(steps((0, 1), (5, 2)), start: 10, superimpose: false, clock: 9)
        q.add(steps((0, 9)), start: 11, superimpose: true, clock: 9) // the other plane is left alone
        #expect(q.due(clock: 10).caption == frame(1))
        q.add(steps((0, 3)), start: 12, superimpose: false, clock: 10)
        #expect(q.due(clock: 12) == (frame(3), frame(9)))
        #expect(q.due(clock: 20).caption == nil && q.isEmpty)
        // One that starts after the wait leaves it in place.
        q.add(steps((0, 1), (1, 2)), start: 30, superimpose: false, clock: 29)
        q.add(steps((0, 3)), start: 33, superimpose: false, clock: 29)
        #expect(q.due(clock: 30).caption == frame(1))
        #expect(q.due(clock: 31).caption == frame(2))
        #expect(q.due(clock: 33).caption == frame(3))
    }

    /// Long waits are not mistaken for a bogus PTS, which is shown at once with its waits kept.
    @Test func longWaitsAndBogusTimes() {
        var q = CaptionQueue()
        q.add(steps((0, 1), (12.6, 2)), start: 10, superimpose: false, clock: 9)
        #expect(q.due(clock: 10).caption == frame(1))
        #expect(q.due(clock: 22.5).caption == nil)
        #expect(q.due(clock: 22.7).caption == frame(2))
        q.add(steps((0, 3), (2, 4)), start: 5000, superimpose: false, clock: 30)
        #expect(q.due(clock: 30).caption == frame(3))
        #expect(q.due(clock: 32).caption == frame(4))
    }

    /// No PTS (superimpose): from when it arrives, or from the first clock.
    @Test func withoutPresentationTime() {
        var q = CaptionQueue()
        q.add(steps((0, 1), (2, 2)), start: nil, superimpose: true, clock: nil)
        #expect(q.due(clock: 50).superimpose == frame(1))
        #expect(q.due(clock: 51.9).superimpose == nil)
        #expect(q.due(clock: 52).superimpose == frame(2))
        q.add(steps((0, 3)), start: nil, superimpose: true, clock: 60)
        #expect(q.due(clock: 60).superimpose == frame(3))
    }

    @Test func isBounded() {
        var q = CaptionQueue()
        for n in 0..<200 { q.add(steps((0, n)), start: Double(n), superimpose: false, clock: nil) }
        #expect(q.due(clock: 1000).caption == frame(199))
        #expect(q.isEmpty)
    }
}
