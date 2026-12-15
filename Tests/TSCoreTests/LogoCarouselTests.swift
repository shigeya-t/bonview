import Foundation
import Testing
@testable import TSCore

enum CarouselBuilder {
    static let downloadID: UInt32 = 0x6B0A_0400

    static func u16(_ v: Int) -> [UInt8] { [UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)] }
    static func u32(_ v: UInt32) -> [UInt8] { [UInt8(v >> 24), UInt8(v >> 16 & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)] }

    /// Logo module content: one logo per entry.
    static func module(type: UInt8, logos: [(id: UInt16, services: [(UInt16, UInt16, UInt16)], png: [UInt8])]) -> [UInt8] {
        var d: [UInt8] = [type] + u16(logos.count)
        for l in logos {
            d += [0xFE | UInt8(l.id >> 8), UInt8(l.id & 0xFF), UInt8(l.services.count)]
            for (onid, tsid, sid) in l.services { d += u16(Int(onid)) + u16(Int(tsid)) + u16(Int(sid)) }
            d += u16(l.png.count) + l.png
        }
        return d
    }

    static func dii(modules: [(id: UInt16, size: Int, version: UInt8, name: String, compressed: Bool)], blockSize: Int) -> [UInt8] {
        var body: [UInt8] = u32(downloadID) + u16(blockSize) + [0, 0] + u32(0) + u32(10000)
        body += u16(0) // compatibilityDescriptor
        body += u16(modules.count)
        for m in modules {
            var info: [UInt8] = [0x02, UInt8(m.name.utf8.count)] + Array(m.name.utf8)
            if m.compressed { info += [0xC2, 5, 0x00] + u32(UInt32(m.size)) }
            body += u16(Int(m.id)) + u32(UInt32(m.size)) + [m.version, UInt8(info.count)] + info
        }
        body += u16(0) // privateData
        let header: [UInt8] = [0x11, 0x03] + u16(0x1002) + u32(0x8000_0000) + [0xFF, 0] + u16(body.count)
        return TSBuilder.section(tableID: 0x3B, ext: 0, body: header + body)
    }

    static func ddb(module: UInt16, version: UInt8, block: Int, data: ArraySlice<UInt8>) -> [UInt8] {
        let body: [UInt8] = u16(Int(module)) + [version, 0xFF] + u16(block) + Array(data)
        let header: [UInt8] = [0x11, 0x03] + u16(0x1003) + u32(downloadID) + [0xFF, 0] + u16(body.count)
        return TSBuilder.section(tableID: 0x3C, ext: module, sectionNumber: UInt8(block & 0xFF), body: header + body)
    }

    static func blocks(module: UInt16, version: UInt8, content: [UInt8], blockSize: Int) -> [[UInt8]] {
        stride(from: 0, to: content.count, by: blockSize).enumerated().map { n, off in
            ddb(module: module, version: version, block: n, data: content[off..<min(off + blockSize, content.count)])
        }
    }

    /// PAT with the engineering service (929) and its PMT with the BS logo ES (tag 0x79).
    static func psi(esPID: UInt16) -> (pat: [UInt8], pmt: [UInt8], pmtPID: UInt16) {
        let pmtPID: UInt16 = 0x0701
        let pat = TSBuilder.section(tableID: 0x00, ext: 0x40F1, body: u16(929) + [0xE0 | UInt8(pmtPID >> 8), UInt8(pmtPID & 0xFF)])
        let es: [UInt8] = [0x0D, 0xE0 | UInt8(esPID >> 8), UInt8(esPID & 0xFF), 0xF0, 3, 0x52, 1, 0x79]
        let pmt = TSBuilder.section(tableID: 0x02, ext: 929, body: [0xFF, 0xFF, 0xF0, 0x00] + es)
        return (pat, pmt, pmtPID)
    }
}

@Suite struct LogoCarouselTests {
    static let png = LogoBuilder.png(width: 64, height: 36, index: 1)

    @Test func parsesLogoModule() throws {
        let content = CarouselBuilder.module(type: 5, logos: [
            (0x4A, [(4, 0x40F1, 211)], Self.png),
            (0x18, [(6, 0x6020, 101), (7, 0x7040, 101)], Self.png),
            (0x20, [(4, 0x40F1, 222)], Array(Self.png.prefix(60))), // placeholder-sized: left out
        ])
        let logos = CarouselLogo.parseModule(content)
        #expect(logos.map(\.logoID) == [0x4A, 0x18])
        #expect(logos[1].services.map(\.originalNetworkID) == [6, 7])
        #expect(logos.allSatisfy { $0.logoType == 5 })

        var store = LogoStore()
        for l in logos { store.add(l, version: 3) }
        #expect(store.image(originalNetworkID: 4, serviceID: 211)?.type == 5)
        #expect(store.image(originalNetworkID: 7, serviceID: 101)?.version == 3)
        #expect(store.image(originalNetworkID: 4, serviceID: 222) == nil)
        // Truncated content yields what is complete.
        #expect(CarouselLogo.parseModule(Array(content.prefix(content.count - 10))).count == 2)
    }

    @Test func assemblesModulesInAnyOrder() throws {
        let content = CarouselBuilder.module(type: 5, logos: [(0x4A, [(4, 0x40F1, 211)], Self.png)])
        let blockSize = 200
        let dii = CarouselBuilder.dii(modules: [(0, content.count, 1, "LOGO-05", false),
                                                (1, 50, 1, "OTHER", false)], blockSize: blockSize)
        let info = try #require(DSMCCDownloadInfo(dii))
        #expect(info.downloadID == CarouselBuilder.downloadID && info.blockSize == blockSize)
        #expect(info.modules.map(\.name) == ["LOGO-05", "OTHER"])

        var asm = LogoCarouselAssembler()
        let blocks = CarouselBuilder.blocks(module: 0, version: 1, content: content, blockSize: blockSize)
        #expect(blocks.count > 1)
        // Blocks before the DII are kept; duplicates are ignored.
        #expect(asm.push(blocks[1]).isEmpty)
        #expect(asm.push(blocks[1]).isEmpty)
        #expect(asm.push(dii).isEmpty)
        #expect(asm.isAssembling)
        var result: [(logo: CarouselLogo, version: UInt16)] = []
        for b in blocks where b != blocks[1] { result += asm.push(b) }
        #expect(result.map(\.logo.logoID) == [0x4A])
        #expect(result.first?.version == 1)
        #expect(!asm.isAssembling)
        // The next cycle of the carousel is not assembled again.
        #expect(asm.push(dii).isEmpty)
        #expect(blocks.flatMap { asm.push($0) }.isEmpty)
    }

    @Test func blocksOutsideTheAnnouncedModuleAreIgnored() throws {
        let content = CarouselBuilder.module(type: 5, logos: [(0x4A, [(4, 0x40F1, 211)], Self.png)])
        let blockSize = 200
        var asm = LogoCarouselAssembler()
        // Before the DII: an oversized block and one past the end are kept for now…
        _ = asm.push(CarouselBuilder.ddb(module: 0, version: 1, block: 0, data: [UInt8](repeating: 0, count: 300)[...]))
        _ = asm.push(CarouselBuilder.ddb(module: 0, version: 1, block: 500, data: [1, 2, 3][...]))
        #expect(asm.totalBytes == 303)
        // …and dropped when the DII says how big the module is.
        _ = asm.push(CarouselBuilder.dii(modules: [(0, content.count, 1, "LOGO-05", false)], blockSize: blockSize))
        #expect(asm.totalBytes == 0)
        // After it, blocks past the end, longer than a block or empty are not stored.
        _ = asm.push(CarouselBuilder.ddb(module: 0, version: 1, block: 65535, data: [UInt8](repeating: 0, count: 100)[...]))
        _ = asm.push(CarouselBuilder.ddb(module: 0, version: 1, block: 0, data: [UInt8](repeating: 0, count: 201)[...]))
        _ = asm.push(CarouselBuilder.ddb(module: 0, version: 1, block: 0, data: [][...]))
        #expect(asm.totalBytes == 0)
        // The real blocks still assemble the logo.
        let result = CarouselBuilder.blocks(module: 0, version: 1, content: content, blockSize: blockSize).flatMap { asm.push($0) }
        #expect(result.map(\.logo.logoID) == [0x4A])
        #expect(asm.totalBytes == 0 && asm.moduleCount == 0)
    }

    @Test func unclaimedModulesAreBoundedAndMakeWayForLogos() throws {
        var asm = LogoCarouselAssembler()
        // Blocks of modules no DII has claimed: at most maxModules of them, in maxBytes.
        for id in 0..<(LogoCarouselAssembler.maxModules + 50) {
            _ = asm.push(CarouselBuilder.ddb(module: UInt16(100 + id), version: 0, block: 0, data: [UInt8](repeating: 0, count: 4000)[...]))
        }
        #expect(asm.moduleCount == LogoCarouselAssembler.maxModules)
        #expect(asm.totalBytes <= LogoCarouselAssembler.maxBytes)
        // A logo module announced now still gets a place and is assembled.
        let content = CarouselBuilder.module(type: 5, logos: [(0x4A, [(4, 0x40F1, 211)], Self.png)])
        _ = asm.push(CarouselBuilder.dii(modules: [(0, content.count, 1, "LOGO-05", false)], blockSize: 4066))
        let result = CarouselBuilder.blocks(module: 0, version: 1, content: content, blockSize: 4066).flatMap { asm.push($0) }
        #expect(result.map(\.logo.logoID) == [0x4A])
    }

    @Test func emptyLogoModuleIsIgnored() throws {
        // Size 0: no block can complete it, so it must not be kept as a module being assembled.
        var asm = LogoCarouselAssembler()
        _ = asm.push(CarouselBuilder.dii(modules: [(0, 0, 1, "LOGO-05", false)], blockSize: 4066))
        #expect(!asm.isAssembling)
        #expect(asm.moduleCount == 0)
    }

    @Test func compressedModule() throws {
        let content = CarouselBuilder.module(type: 2, logos: [(7, [(4, 0x40F1, 101)], Self.png)])
        // zlib header + stored deflate block + Adler-32.
        var a: UInt32 = 1, b: UInt32 = 0
        for x in content { a = (a + UInt32(x)) % 65521; b = (b + a) % 65521 }
        let n = content.count
        let zlib: [UInt8] = [0x78, 0x01, 0x01, UInt8(n & 0xFF), UInt8(n >> 8), UInt8(~n & 0xFF), UInt8(~n >> 8 & 0xFF)] + content
            + CarouselBuilder.u32(b << 16 | a)
        var asm = LogoCarouselAssembler()
        _ = asm.push(CarouselBuilder.dii(modules: [(3, zlib.count, 0, "CS_LOGO-02", true)], blockSize: 4066))
        let result = CarouselBuilder.blocks(module: 3, version: 0, content: zlib, blockSize: 4066).flatMap { asm.push($0) }
        #expect(result.map(\.logo.logoID) == [7])
    }

    @Test func inflateHuffmanCodedData() throws {
        // Python: zlib.compress(b'BonView ' * 64, 9)
        let z: [UInt8] = [0x78, 0xDA, 0x73, 0xCA, 0xCF, 0x0B, 0xCB, 0x4C, 0x2D, 0x57, 0x70, 0x1A, 0xA5,
                          0x47, 0x24, 0x0D, 0x00, 0x01, 0xB9, 0xB6, 0x81]
        let expected = Array(String(repeating: "BonView ", count: 64).utf8)
        #expect(LogoCarouselAssembler.inflate(z) == expected)
        // Output beyond the limit (a decompression bomb) is refused, not truncated.
        #expect(LogoCarouselAssembler.inflate(z, maxOutput: 100) == nil)
        // A stream cut short never reaches its end: refused.
        #expect(LogoCarouselAssembler.inflate(Array(z.prefix(12))) == nil)
        // Not deflate (compression method 15).
        #expect(LogoCarouselAssembler.inflate([0x7F] + z.dropFirst()) == nil)
    }

    @Test func collectorFindsTheCarouselThroughThePMT() throws {
        let content = CarouselBuilder.module(type: 5, logos: [(0x4A, [(4, 0x40F1, 211)], Self.png)])
        let esPID: UInt16 = 0x0779
        let psi = CarouselBuilder.psi(esPID: esPID)
        let dii = CarouselBuilder.dii(modules: [(0, content.count, 0, "LOGO-05", false)], blockSize: 4066)
        let blocks = CarouselBuilder.blocks(module: 0, version: 0, content: content, blockSize: 4066)

        let collector = EPGCollector()
        // Without the PAT / PMT the carousel PID is not read.
        collector.feed(EITBuilder.packets([dii] + blocks, pid: esPID))
        collector.flush()
        #expect(collector.takeLogoUpdates().isEmpty)

        collector.feed(EITBuilder.packets([psi.pat], pid: 0))
        collector.feed(EITBuilder.packets([psi.pmt], pid: psi.pmtPID))
        collector.feed(EITBuilder.packets([dii], pid: esPID))
        collector.flush()
        #expect(collector.isAssemblingCarousel)
        #expect(collector.lastCarouselSection != nil)
        // A retune in the middle of the burst keeps what was read so far.
        collector.resetStream()
        collector.feed(EITBuilder.packets([psi.pat], pid: 0))
        collector.feed(EITBuilder.packets([psi.pmt], pid: psi.pmtPID))
        collector.feed(EITBuilder.packets(blocks, pid: esPID))
        collector.flush()
        let logos = collector.takeLogoUpdates()
        #expect(logos.image(originalNetworkID: 4, serviceID: 211)?.type == 5)
        #expect(!collector.isAssemblingCarousel)
    }
}
