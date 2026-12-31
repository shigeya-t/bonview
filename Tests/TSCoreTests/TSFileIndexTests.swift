import Foundation
import Testing
@testable import TSCore

@Suite struct TSFileIndexTests {
    /// A recording made of packets: a PCR every 0.1 s, padded with `packets(second)` null packets.
    private static func stream(seconds: Double, startPCR: Double = 1000, pid: UInt16 = 0x100,
                               packets: (Double) -> Int = { _ in 200 }) -> Data {
        var null = Data(repeating: 0xFF, count: 188)
        null.replaceSubrange(0..<4, with: [0x47, 0x1F, 0xFF, 0x10])
        var d = Data()
        for i in 0..<Int(seconds * 10) {
            let t = Double(i) / 10
            d += PCRPacerTests.pcrPacket(pid: pid, seconds: (startPCR + t).truncatingRemainder(dividingBy: TSFileIndex.wrap))
            for _ in 0..<packets(t) { d += null }
        }
        return d
    }

    private static func reader(_ d: Data) -> TSFileIndex.Read {
        { offset, count in
            guard offset < d.count else { return Data() }
            return d.subdata(in: Int(offset)..<min(Int(offset) + count, d.count))
        }
    }

    /// The first PCR from `offset` on.
    private static func pcr(_ d: Data, from offset: Int64) -> Double? {
        var found: Double?
        var s = TSPacketSplitter()
        s.split(d.subdata(in: Int(offset)..<min(Int(offset) + 188 * 2000, d.count))) { if found == nil { found = $0.pcr } }
        return found
    }

    @Test func durationAndSeeksWithVaryingBitRate() throws {
        // 120 s, five times the bit rate in the second half.
        let d = Self.stream(seconds: 120) { $0 < 60 ? 100 : 500 }
        let read = Self.reader(d)
        let index = try #require(TSFileIndex(size: Int64(d.count), read: read))
        #expect(abs(index.duration - 119.9) < 0.01)
        for t in [0.0, 1, 30, 59, 61, 100, 119] {
            let offset = index.offset(of: t, read: read)
            let at = try #require(Self.pcr(d, from: offset)) - 1000
            #expect(at <= t + 0.11 && at > t - 1, "\(t) s → \(at) s")
            #expect(abs(index.time(of: .init(offset: offset, pid: 0x100, seconds: 1000 + at)) - at) < 0.01)
        }
        #expect(index.offset(of: 0, read: read) == 0)
    }

    @Test func clockWrapIsNotAJump() throws {
        let d = Self.stream(seconds: 60, startPCR: TSFileIndex.wrap - 30)
        let read = Self.reader(d)
        let index = try #require(TSFileIndex(size: Int64(d.count), read: read))
        #expect(abs(index.duration - 59.9) < 0.01)
        let at = try #require(Self.pcr(d, from: index.offset(of: 45, read: read)))
        #expect(at <= 15.11 && at > 14)
        #expect(abs(TSFileIndex.difference(1, TSFileIndex.wrap - 1) - 2) < 1e-6)
        #expect(abs(TSFileIndex.difference(TSFileIndex.wrap - 1, 1) + 2) < 1e-6)
        #expect(abs(TSFileIndex.difference(TSFileIndex.wrap + 5, 3) - 2) < 1e-6)
    }

    @Test func joinedRecordings() throws {
        // The PCR jumps back, and the second part uses another PID.
        let d = Self.stream(seconds: 60, startPCR: 50_000) + Self.stream(seconds: 60, startPCR: 20, pid: 0x200)
        let read = Self.reader(d)
        let index = try #require(TSFileIndex(size: Int64(d.count), read: read))
        #expect(abs(index.duration - 120) < 3)
        let first = try #require(Self.pcr(d, from: index.offset(of: 30, read: read)))
        #expect(abs(first - 50_030) < 2)
        let second = try #require(Self.pcr(d, from: index.offset(of: 90, read: read)))
        #expect(abs(second - 50) < 3)
    }

    @Test func nothingToGoBy() {
        #expect(TSFileIndex(size: 0, read: Self.reader(Data())) == nil)
        let junk = Data((0..<500_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        #expect(TSFileIndex(size: Int64(junk.count), read: Self.reader(junk)) == nil)
        var null = Data(repeating: 0xFF, count: 188)
        null.replaceSubrange(0..<4, with: [0x47, 0x1F, 0xFF, 0x10])
        let noPCR = Data((0..<3000).flatMap { _ in null })
        #expect(TSFileIndex(size: Int64(noPCR.count), read: Self.reader(noPCR)) == nil)
        #expect(TSFileIndex(size: 1_000_000, read: { _, _ in nil }) == nil)
    }

    @Test func startsInTheMiddleOfAPacket() throws {
        let d = Self.stream(seconds: 30).dropFirst(77)
        let data = Data(d), read = Self.reader(data)
        let index = try #require(TSFileIndex(size: Int64(data.count), read: read))
        #expect(abs(index.duration - 29.8) < 0.11)
    }
}
