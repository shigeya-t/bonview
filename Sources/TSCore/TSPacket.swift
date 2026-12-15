#if canImport(Darwin)
import Foundation
#else
import FoundationEssentials
#endif

public let tsPacketSize = 188

/// View over one 188-byte transport stream packet.
public struct TSPacket {
    public let bytes: UnsafeRawBufferPointer

    @inline(__always) public init(_ bytes: UnsafeRawBufferPointer) { self.bytes = bytes }

    @inline(__always) public var transportError: Bool { bytes[1] & 0x80 != 0 }
    @inline(__always) public var payloadUnitStart: Bool { bytes[1] & 0x40 != 0 }
    @inline(__always) public var pid: UInt16 { UInt16(bytes[1] & 0x1F) << 8 | UInt16(bytes[2]) }
    @inline(__always) public var scramblingControl: UInt8 { bytes[3] >> 6 }
    @inline(__always) public var adaptationFieldControl: UInt8 { (bytes[3] >> 4) & 0x03 }
    @inline(__always) public var continuityCounter: UInt8 { bytes[3] & 0x0F }
    @inline(__always) public var hasPayload: Bool { adaptationFieldControl & 0x01 != 0 }

    public var discontinuityIndicator: Bool {
        guard adaptationFieldControl & 0x02 != 0, bytes[4] > 0 else { return false }
        return bytes[5] & 0x80 != 0
    }

    /// Program clock reference in seconds (27 MHz: base × 300 + extension), if this packet carries one.
    public var pcr: Double? {
        guard adaptationFieldControl & 0x02 != 0, bytes[4] >= 7, bytes[5] & 0x10 != 0 else { return nil }
        let base = Int64(bytes[6]) << 25 | Int64(bytes[7]) << 17 | Int64(bytes[8]) << 9 | Int64(bytes[9]) << 1 | Int64(bytes[10] >> 7)
        let ext = Int64(bytes[10] & 0x01) << 8 | Int64(bytes[11])
        return Double(base * 300 + ext) / 27_000_000
    }

    /// Payload bytes, or nil if the packet carries none (or the adaptation field is broken).
    public var payload: UnsafeRawBufferPointer? {
        guard hasPayload else { return nil }
        var offset = 4
        if adaptationFieldControl & 0x02 != 0 {
            offset += 1 + Int(bytes[4])
        }
        guard offset < tsPacketSize else { return nil }
        return UnsafeRawBufferPointer(rebasing: bytes[offset..<tsPacketSize])
    }
}

/// Splits an arbitrary byte stream into aligned TS packets, re-synchronising on 0x47.
public struct TSPacketSplitter {
    private var carry: [UInt8] = []
    public private(set) var syncLossCount = 0

    public init() {}

    public mutating func reset() {
        carry.removeAll(keepingCapacity: true)
        syncLossCount = 0
    }

    public mutating func split(_ data: Data, _ body: (TSPacket) -> Void) {
        if carry.isEmpty {
            data.withUnsafeBytes { _ = consume($0, body, keepTail: true) }
            return
        }
        // Join the carried bytes with the start of `data` only (not all of it: copying every
        // chunk while a partial packet is pending costs as much as the demuxing).
        let headCount = min(data.count, 2 * tsPacketSize)
        var head = carry
        head.append(contentsOf: data.prefix(headCount))
        let carried = carry.count
        carry.removeAll(keepingCapacity: true)
        guard headCount < data.count else {
            head.withUnsafeBytes { _ = consume($0, body, keepTail: true) }
            return
        }
        // With two packets' worth of `data` in `head`, consumption always stops inside `data`.
        let stop = head.withUnsafeBytes { consume($0, body, keepTail: false) }
        let offset = max(stop - carried, 0)
        data.withUnsafeBytes { all in
            _ = consume(UnsafeRawBufferPointer(rebasing: all[offset...]), body, keepTail: true)
        }
    }

    /// Emits the packets in `buf`; returns where it stopped. With `keepTail` the rest is carried
    /// over to the next call.
    private mutating func consume(_ buf: UnsafeRawBufferPointer, _ body: (TSPacket) -> Void, keepTail: Bool) -> Int {
        var i = 0
        let n = buf.count
        scan: while i + tsPacketSize <= n {
            if buf[i] != 0x47 || (i + tsPacketSize < n && buf[i + tsPacketSize] != 0x47) {
                // Find the next position where two consecutive sync bytes line up. A candidate
                // whose follower is not here yet waits for more data (a lone 0x47 in garbage
                // would otherwise be taken as a packet).
                syncLossCount += 1
                var j = i + 1
                while j + tsPacketSize < n {
                    if buf[j] == 0x47 && buf[j + tsPacketSize] == 0x47 { break }
                    j += 1
                }
                i = j
                if j + tsPacketSize >= n { break scan }
                continue
            }
            body(TSPacket(UnsafeRawBufferPointer(rebasing: buf[i..<(i + tsPacketSize)])))
            i += tsPacketSize
        }
        if keepTail && i < n { carry.append(contentsOf: buf[i..<n]) }
        return i
    }
}
