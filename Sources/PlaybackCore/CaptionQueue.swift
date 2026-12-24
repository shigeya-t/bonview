import TSCore

/// Caption and superimpose planes waiting for their presentation time.
struct CaptionQueue {
    private struct Entry {
        /// Stream time of the statement; nil = as soon as there is a clock (no PTS, usual for superimpose).
        var start: Double?
        /// TIME waits of the statement before this state.
        var delay: Double
        var superimpose: Bool
        var frame: CaptionFrame

        /// > 10 s ahead of the clock: bogus PTS, show now. The waits are not part of this: a
        /// statement may keep its text longer than that.
        mutating func settle(clock: Double) {
            if start.map({ $0 > clock + 10 }) ?? true { start = clock }
        }
    }

    private var entries: [Entry] = []
    static let maxEntries = 64

    var isEmpty: Bool { entries.isEmpty }

    /// Queues the states of one statement. What an earlier statement still had to do after a wait
    /// (usually clearing its text) is dropped when this one starts first.
    mutating func add(_ steps: [CaptionStep], start: Double?, superimpose: Bool, clock: Double?) {
        let new = steps.map { step -> Entry in
            var e = Entry(start: start, delay: step.delay, superimpose: superimpose, frame: step.frame)
            if let clock { e.settle(clock: clock) }
            return e
        }
        guard let first = new.first else { return }
        entries.removeAll { e in
            guard e.superimpose == superimpose, e.delay > 0 else { return false }
            guard let old = e.start, let start = first.start else { return true }
            return old + e.delay >= start
        }
        entries += new
        if entries.count > Self.maxEntries { entries.removeFirst(entries.count - Self.maxEntries) }
    }

    /// Takes what is due: per plane the due prefix (the latest state wins); the planes don't block
    /// each other.
    mutating func due(clock: Double) -> (caption: CaptionFrame?, superimpose: CaptionFrame?) {
        var caption: CaptionFrame?, sup: CaptionFrame?
        var blocked = (caption: false, superimpose: false)
        for i in entries.indices { entries[i].settle(clock: clock) }
        entries.removeAll { e in
            let isBlocked = e.superimpose ? blocked.superimpose : blocked.caption
            guard !isBlocked, (e.start ?? clock) + e.delay <= clock else {
                if e.superimpose { blocked.superimpose = true } else { blocked.caption = true }
                return false
            }
            if e.superimpose { sup = e.frame } else { caption = e.frame }
            return true
        }
        return (caption, sup)
    }

    mutating func removeAll() { entries.removeAll() }
    mutating func removeCaptions() { entries.removeAll { !$0.superimpose } }
}
