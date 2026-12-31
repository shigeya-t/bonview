#if canImport(Darwin)
import Foundation
#else
import FoundationEssentials
#endif

/// Where the seconds of a recorded TS are in the file: its duration, the time of a byte offset and
/// the offset of a time.
///
/// Built from the PCR at a few places spread over the file (reading it all would take minutes).
/// Between two of them the time follows the PCR, however the bit rate varies; where the PCR
/// jumps (recordings joined together, a wrap is not a jump) it is estimated from the usual bit rate.
public struct TSFileIndex: Sendable {
    /// Reads up to `count` bytes at `offset`; empty at the end of the file, nil on an error.
    public typealias Read = (_ offset: Int64, _ count: Int) -> Data?

    public struct PCR: Equatable, Sendable {
        /// Of the packet carrying it.
        public var offset: Int64
        public var pid: UInt16
        /// Seconds, wrapping at `wrap`.
        public var seconds: Double

        public init(offset: Int64, pid: UInt16, seconds: Double) {
            self.offset = offset
            self.pid = pid
            self.seconds = seconds
        }
    }

    private struct Segment: Sendable {
        var start: PCR
        var end: Int64
        /// Seconds from the start of the file.
        var time: Double
        var length: Double
        /// The PCR runs through from `start` to `end`.
        var isContinuous: Bool
    }

    /// The PCR and PTS clocks start again from 0 after this many seconds (26.5 hours).
    public static let wrap = Double(Int64(1) << 33) / 90000

    public let duration: Double
    /// Usual bit rate of the file.
    public let bytesPerSecond: Double
    private let segments: [Segment]

    private static let blockSize = tsPacketSize * 1024
    /// The PCR comes at least every 100 ms: about 200 KB of a terrestrial channel.
    private static let maxScan: Int64 = 4 << 20
    private static let maxSegments: Int64 = 64

    /// nil when the file has no usable PCR.
    public init?(size: Int64, read: Read) {
        guard let first = Self.firstPCR(from: 0, to: size, pid: nil, read: read),
              let last = Self.lastPCR(size: size, pid: first.pid, read: read), last.offset > first.offset else { return nil }
        let length = last.offset - first.offset
        let count = min(max(length / (2 << 20), 1), Self.maxSegments)
        var points = [first]
        for i in 1..<max(count, 1) {
            let from = first.offset + length / count * i
            if let p = Self.firstPCR(from: from, to: last.offset, pid: first.pid, read: read), p.offset > points[points.count - 1].offset {
                points.append(p)
            }
        }
        if last.offset > points[points.count - 1].offset { points.append(last) }

        // Seconds per byte of each stretch, where the PCR gives a believable one (100 kbps – 200 Mbps).
        let stretches = zip(points, points.dropFirst()).map { a, b -> (a: PCR, b: PCR, rate: Double?) in
            let bytes = Double(b.offset - a.offset), seconds = Self.elapsed(from: a.seconds, to: b.seconds)
            guard a.pid == b.pid, seconds > 0, (12_500...25_000_000).contains(bytes / seconds) else { return (a, b, nil) }
            return (a, b, seconds / bytes)
        }
        let rates = stretches.compactMap(\.rate).sorted()
        guard !rates.isEmpty else { return nil }
        let usual = rates[rates.count / 2]

        var segments: [Segment] = []
        var time = 0.0
        for s in stretches {
            let bytes = Double(s.b.offset - s.a.offset)
            // A jump inside the stretch shows as a bit rate far from the others.
            let rate = s.rate.flatMap { $0 > usual / 6 && $0 < usual * 6 ? $0 : nil }
            segments.append(Segment(start: s.a, end: s.b.offset, time: time, length: bytes * (rate ?? usual), isContinuous: rate != nil))
            time += segments[segments.count - 1].length
        }
        self.segments = segments
        duration = time
        bytesPerSecond = 1 / usual
    }

    /// Seconds from the start of the file at a PCR read from it.
    public func time(of pcr: PCR) -> Double {
        let s = segments[segments.lastIndex { $0.start.offset <= pcr.offset } ?? 0]
        if s.isContinuous, s.start.pid == pcr.pid {
            let t = Self.difference(pcr.seconds, s.start.seconds)
            if t > -1, t < s.length + 1 { return min(max(s.time + t, 0), duration) }
        }
        let part = Double(pcr.offset - s.start.offset) / Double(max(s.end - s.start.offset, 1))
        return s.time + s.length * min(max(part, 0), 1)
    }

    /// Where to start reading to play from `time`: at or shortly before it.
    public func offset(of time: Double, read: Read) -> Int64 {
        guard time > 0 else { return 0 }
        let s = segments[segments.lastIndex { $0.time <= time } ?? 0]
        let target = min(time - s.time, s.length)
        var low = (offset: s.start.offset, time: 0.0), high = (offset: s.end, time: s.length)
        guard s.isContinuous else {
            return s.start.offset + Int64(Double(s.end - s.start.offset) * target / max(s.length, 0.001))
        }
        // Narrowed down by the PCR: the bit rate varies within a stretch.
        for _ in 0..<12 where target - low.time > 0.2 && high.offset - low.offset > Int64(Self.blockSize) {
            let part = min(max((target - low.time) / max(high.time - low.time, 0.001), 0.05), 0.95)
            let middle = low.offset + Int64(Double(high.offset - low.offset) * part)
            guard let p = Self.firstPCR(from: middle, to: high.offset, pid: s.start.pid, read: read), p.pid == s.start.pid else {
                high.offset = middle
                continue
            }
            let t = Self.elapsed(from: s.start.seconds, to: p.seconds)
            guard t >= low.time, t <= high.time else { break } // a stray PCR
            if t <= target { low = (p.offset, t) } else { high = (middle, t) }
        }
        return low.offset
    }

    // MARK: - PCR arithmetic

    /// Seconds from `a` forward to `b`, over a wrap if needed.
    private static func elapsed(from a: Double, to b: Double) -> Double { b >= a ? b - a : b - a + wrap }

    /// `a` − `b`, the shorter way around the wrap. Both may be unwrapped timestamps.
    public static func difference(_ a: Double, _ b: Double) -> Double {
        let d = (a - b).truncatingRemainder(dividingBy: wrap)
        return d > wrap / 2 ? d - wrap : d < -wrap / 2 ? d + wrap : d
    }

    // MARK: - Reading

    /// The first PCR on `pid` in `from..<to`, looking at `maxScan` bytes at most; if there is none
    /// (or `pid` is nil), the first one on any PID.
    private static func firstPCR(from: Int64, to: Int64, pid: UInt16?, read: Read) -> PCR? {
        var offset = max(from, 0)
        let end = min(to, offset + maxScan)
        var other: PCR?
        while offset < end, let data = read(offset, blockSize), data.count >= tsPacketSize {
            var found: PCR?
            let next = packets(in: data) { p, i in
                guard let pcr = p.pcr else { return true }
                let here = PCR(offset: offset + Int64(i), pid: p.pid, seconds: pcr)
                if pid == nil || pid == p.pid { found = here; return false }
                if other == nil { other = here }
                return true
            }
            if let found { return found.offset < to ? found : nil }
            guard next > 0 else { break }
            offset += Int64(next)
        }
        return other.flatMap { $0.offset < to ? $0 : nil }
    }

    /// The last PCR on `pid` in the file, or the last one on any PID when it is not near the end.
    private static func lastPCR(size: Int64, pid: UInt16, read: Read) -> PCR? {
        var end = size
        var other: PCR?
        while end > 0, size - end < maxScan {
            let start = max(end - Int64(blockSize), 0)
            guard let data = read(start, Int(end - start)) else { return other }
            var found: PCR?
            _ = packets(in: data) { p, i in
                guard let pcr = p.pcr else { return true }
                let here = PCR(offset: start + Int64(i), pid: p.pid, seconds: pcr)
                if p.pid == pid { found = here } else if other == nil { other = here }
                return true
            }
            if let found { return found }
            if start == 0 { break }
            end = start + Int64(tsPacketSize) // a packet across the block boundary
        }
        return other
    }

    /// Calls `body` with each whole packet and its position until it returns false. Returns where
    /// to go on reading (0: nothing found in `data`).
    private static func packets(in data: Data, _ body: (TSPacket, Int) -> Bool) -> Int {
        data.withUnsafeBytes { buf in
            let n = buf.count
            var i = 0
            var synced = false
            while i + tsPacketSize <= n {
                // In step while the sync bytes line up; finding the step takes three of them, as 0x47
                // is also ordinary data (fewer at the end of the block).
                let follows = i + tsPacketSize >= n || buf[i + tsPacketSize] == 0x47
                let sure = synced || i + 2 * tsPacketSize >= n || buf[i + 2 * tsPacketSize] == 0x47
                guard buf[i] == 0x47, follows, sure else {
                    synced = false
                    i += 1
                    continue
                }
                synced = true
                if !body(TSPacket(UnsafeRawBufferPointer(rebasing: buf[i..<(i + tsPacketSize)])), i) { return i + tsPacketSize }
                i += tsPacketSize
            }
            return i
        }
    }
}
