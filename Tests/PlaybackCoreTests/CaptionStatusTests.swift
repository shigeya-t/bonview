import CoreSupport
import Dispatch
import Foundation
@testable import PlaybackCore
import Testing
@testable import TSCore

/// `PlayerStatus.isReceivingCaptions`: broadcasters keep the caption ES (with its management data)
/// during programmes without captions, so only statements with text count.
@Suite struct CaptionStatusTests {
    /// One TS packet: a PSI section or PES that fits, padded with an adaptation field.
    private static func packet(pid: UInt16, _ payload: [UInt8], cc: UInt8) -> [UInt8] {
        let stuffing = 183 - payload.count
        return [0x47, 0x40 | UInt8(pid >> 8), UInt8(pid & 0xFF), 0x30 | cc, UInt8(stuffing), 0x00]
            + [UInt8](repeating: 0xFF, count: stuffing - 1) + payload
    }

    private static func section(tableID: UInt8, ext: UInt16, body: [UInt8]) -> [UInt8] {
        var s: [UInt8] = [tableID, 0xB0, UInt8(body.count + 9), UInt8(ext >> 8), UInt8(ext & 0xFF), 0xC1, 0, 0] + body
        let crc = CRC32MPEG2.checksum(s)
        s += [UInt8(crc >> 24), UInt8(crc >> 16 & 0xFF), UInt8(crc >> 8 & 0xFF), UInt8(crc & 0xFF)]
        return [0] + s // pointer_field
    }

    /// PAT and a PMT with nothing but a caption ES (PID 0x130, component_tag 0x30).
    private static let tables = packet(pid: 0, section(tableID: 0, ext: 1, body: [0x04, 0x00, 0xE1, 0xF0]), cc: 0)
        + packet(pid: 0x1F0, section(tableID: 2, ext: 0x400, body: [0xE1, 0x00, 0xF0, 0x00, 0x06, 0xE1, 0x30, 0xF0, 0x03, 0x52, 0x01, 0x30]), cc: 0)

    private static func caption(group: UInt8, _ data: [UInt8], cc: UInt8) -> [UInt8] {
        var g: [UInt8] = [group << 2, 0, 0, 0, UInt8(data.count)] + data
        let crc = CRC16.ccitt(g)
        g += [UInt8(crc >> 8), UInt8(crc & 0xFF)]
        let payload: [UInt8] = [0x80, 0xFF, 0xF0] + g
        return packet(pid: 0x130, [0, 0, 1, 0xBD, 0, UInt8(8 + payload.count), 0x80, 0x80, 5, 0x21, 0, 1, 0, 1] + payload, cc: cc)
    }

    private static func statement(_ body: [UInt8], cc: UInt8) -> [UInt8] {
        caption(group: 1, [0x3F, 0, 0, UInt8(body.count + 5), 0x1F, 0x20, 0, 0, UInt8(body.count)] + body, cc: cc)
    }

    @Test func onlyCaptionTextCounts() {
        let player = MediaPipeline(presenter: PlaybackTests.makePresenter(), callbackQueue: DispatchQueue(label: "test callbacks"))
        let lock = Lock()
        var last: PlayerStatus?
        var languages: [CaptionLanguage] = []
        player.onStatus = { s in lock.withLock { last = s } }
        player.onCaptionLanguages = { l in lock.withLock { languages = l } }
        /// Feeds `ts`, then waits for the next status (made about every second, while fed).
        func status(after ts: [UInt8]) -> PlayerStatus? {
            player.feed(Data(ts))
            WorkerThread.sleep(seconds: 1.1)
            lock.withLock { last = nil }
            player.feed(Data(Self.tables))
            for _ in 0..<100 where lock.withLock({ last }) == nil { WorkerThread.sleep(seconds: 0.02) }
            return lock.withLock { last }
        }

        let management = Self.caption(group: 0, [0x3F, 1, 0x1A] + Array("jpn".utf8) + [0x70, 0, 0, 0], cc: 0)
        #expect(status(after: Self.tables + management + Self.statement([0x0C], cc: 1))?.isReceivingCaptions == false)
        #expect(lock.withLock { languages.map(\.code) } == ["jpn"]) // the caption ES was being decoded

        #expect(status(after: Self.statement([0x0C, 0x3B, 0x7A, 0x4B, 0x6B], cc: 2))?.isReceivingCaptions == true) // 字幕

        player.reset()
        #expect(status(after: Self.tables)?.isReceivingCaptions == false)
        player.stop()
    }
}
