import Foundation
#if canImport(ImageIO)
import ImageIO
#endif
import Testing
@testable import TSCore

enum LogoBuilder {
    /// An indexed-colour PNG without PLTE (as broadcast), stored (uncompressed) deflate.
    static func png(width: Int, height: Int, index: UInt8) -> [UInt8] {
        let ihdr: [UInt8] = be32(width) + be32(height) + [8, 3, 0, 0, 0]
        var raw: [UInt8] = []
        for _ in 0..<height { raw += [0] + [UInt8](repeating: index, count: width) }
        var a: UInt32 = 1, b: UInt32 = 0
        for x in raw { a = (a + UInt32(x)) % 65521; b = (b + a) % 65521 }
        let n = UInt16(raw.count)
        let zlib: [UInt8] = [0x78, 0x01, 0x01, UInt8(n & 0xFF), UInt8(n >> 8), UInt8(~n & 0xFF), UInt8(~n >> 8)] + raw
            + [UInt8(b >> 8), UInt8(b & 0xFF), UInt8(a >> 8), UInt8(a & 0xFF)] // Adler-32 (does not fit a 32-bit Int)
        return LogoPNG.signature + LogoPNG.chunk("IHDR", ihdr) + LogoPNG.chunk("IDAT", zlib) + LogoPNG.chunk("IEND", [])
    }

    static func be32(_ v: Int) -> [UInt8] { [UInt8(v >> 24 & 0xFF), UInt8(v >> 16 & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)] }

    static func cdt(onid: UInt16, downloadDataID: UInt16, type: UInt8, logoID: UInt16, version: UInt16, png: [UInt8]) -> [UInt8] {
        let module: [UInt8] = [type, 0xFE | UInt8(logoID >> 8), UInt8(logoID & 0xFF),
                               0xF0 | UInt8(version >> 8), UInt8(version & 0xFF), UInt8(png.count >> 8), UInt8(png.count & 0xFF)] + png
        let body: [UInt8] = [UInt8(onid >> 8), UInt8(onid & 0xFF), 0x01, 0xF0, 0x00] + module
        return TSBuilder.section(tableID: 0xC8, ext: downloadDataID, body: body)
    }

    /// SDT actual with one service and a logo_transmission_descriptor of type 1.
    static func sdt(tsid: UInt16, onid: UInt16, sid: UInt16, logoID: UInt16, downloadDataID: UInt16) -> [UInt8] {
        let name = Array("Test".utf8)
        let service: [UInt8] = [0x48, UInt8(3 + name.count), 0x01, 0x00, UInt8(name.count)] + name
        let logo: [UInt8] = [0xCF, 7, 0x01, 0xFE | UInt8(logoID >> 8), UInt8(logoID & 0xFF), 0xF0, 0x02,
                             UInt8(downloadDataID >> 8), UInt8(downloadDataID & 0xFF)]
        let descs = service + logo
        let entry: [UInt8] = [UInt8(sid >> 8), UInt8(sid & 0xFF), 0xFD, 0x80 | UInt8(descs.count >> 8), UInt8(descs.count & 0xFF)] + descs
        return TSBuilder.section(tableID: 0x42, ext: tsid, body: [UInt8(onid >> 8), UInt8(onid & 0xFF), 0xFF] + entry)
    }
}

@Suite struct LogoTests {
    @Test func logoTransmissionDescriptor() throws {
        let t1 = try #require(LogoReference(descriptor: [0x01, 0xFF, 0x23, 0xF0, 0x05, 0x12, 0x34][...]))
        #expect(t1 == LogoReference(logoID: 0x123, version: 5, downloadDataID: 0x1234))
        let t2 = try #require(LogoReference(descriptor: [0x02, 0xFE, 0x07][...]))
        #expect(t2.logoID == 7 && t2.downloadDataID == nil)
        #expect(LogoReference(descriptor: [0x03, 0x41, 0x42][...]) == nil)
        #expect(LogoReference(descriptor: [0x01, 0x00][...]) == nil)
    }

    @Test func cdtLogoGetsTheARIBPalette() throws {
        // Index 1 of the common fixed CLUT is red.
        let s = LogoBuilder.cdt(onid: 0x7FE0, downloadDataID: 3, type: 5, logoID: 0x101, version: 2,
                                png: LogoBuilder.png(width: 64, height: 36, index: 1))
        let logo = try #require(CDTLogo(s))
        #expect(logo.originalNetworkID == 0x7FE0 && logo.downloadDataID == 3)
        #expect(logo.logoType == 5 && logo.logoID == 0x101 && logo.version == 2)

        #if canImport(ImageIO)
        let source = try #require(CGImageSourceCreateWithData(logo.png as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(image.width == 64 && image.height == 36)
        var pixel = [UInt8](repeating: 0, count: 4)
        let ctx = try #require(CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                         space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        #expect(pixel[0] > 240 && pixel[1] < 15 && pixel[2] < 15 && pixel[3] == 255)
        #endif
    }

    @Test func oversizedPNGIsRefused() throws {
        // A PNG this large would decode into a gigabyte; it is not a logo.
        var png = LogoBuilder.png(width: 2, height: 2, index: 0)
        #expect(LogoPNG.dimensions(png)! == (2, 2))
        png.replaceSubrange(16..<24, with: LogoBuilder.be32(16384) + LogoBuilder.be32(16384))
        #expect(LogoPNG.dimensions(png) == nil)
        #expect(LogoPNG.complete(png) == nil)
        // Nor is one that reached a saved or shared file some other way.
        let key = LogoStore.LogoKey(originalNetworkID: 4, logoID: 1)
        var store = LogoStore()
        let added = store.add(LogoStore.Image(type: 5, version: 0, png: Data(png)), for: key)
        #expect(!added && store.logoCount == 0)
        let json = #"{"logos":[{"key":{"originalNetworkID":4,"logoID":1},"images":[{"type":5,"version":0,"png":"\#(Data(png).base64EncodedString())"}]}],"services":[]}"#
        let decoded = try JSONDecoder().decode(LogoStore.self, from: Data(json.utf8))
        #expect(decoded.logoCount == 0)
    }

    @Test func hugeChunkLengthIsRefused() {
        // The IDAT length is the largest positive 32-bit number: adding to it must not overflow a 32-bit Int.
        var png = LogoBuilder.png(width: 2, height: 2, index: 0)
        png.replaceSubrange(33..<37, with: [0x7F, 0xFF, 0xFF, 0xFF])
        // The walk stops at the broken chunk; the palette still goes after IHDR.
        #expect(LogoPNG.complete(png)?.count == png.count + 12 + 128 * 3 + 12 + 128)
    }

    @Test func pngWithPaletteIsKept() throws {
        var png = LogoBuilder.png(width: 2, height: 2, index: 0)
        let completed = try #require(LogoPNG.complete(png))
        #expect(completed.count == png.count + 12 + 128 * 3 + 12 + 128)
        #expect(LogoPNG.complete(completed) == completed)
        png[1] = 0 // not a PNG
        #expect(LogoPNG.complete(png) == nil)
    }

    /// Logos saved by 0.1.21 and earlier carry a palette whose colours 64–127 are off by one.
    @Test func savedLogoWithTheOldPaletteIsRepaired() throws {
        let png = LogoBuilder.png(width: 2, height: 2, index: 65)
        let right = try #require(LogoPNG.complete(png))
        let old = Data(png[..<33] + LogoPNG.oldPaletteChunks + png[33...])
        #expect(old != right && old.count == right.count)
        #expect(LogoPNG.repairingPalette(old) == right)
        #expect(LogoPNG.repairingPalette(right) == right)
        #expect(LogoPNG.repairingPalette(Data(png)) == Data(png))

        let json = #"{"logos":[{"key":{"originalNetworkID":4,"logoID":1},"images":[{"type":5,"version":0,"png":"\#(old.base64EncodedString())"}]}],"services":[{"key":{"originalNetworkID":4,"serviceID":101},"logoID":1}]}"#
        let decoded = try JSONDecoder().decode(LogoStore.self, from: Data(json.utf8))
        #expect(decoded.image(originalNetworkID: 4, serviceID: 101)?.png == right)
    }

    @Test func malformedCDTIsRejected() {
        let png = LogoBuilder.png(width: 2, height: 2, index: 0)
        var s = LogoBuilder.cdt(onid: 1, downloadDataID: 1, type: 9, logoID: 1, version: 1, png: png)
        #expect(CDTLogo(s) == nil) // logo_type out of range
        s = LogoBuilder.cdt(onid: 1, downloadDataID: 1, type: 0, logoID: 1, version: 1, png: Array(png.prefix(20)))
        #expect(CDTLogo(s) == nil) // truncated PNG
    }

    @Test func storePrefersHDAndMerges() throws {
        var store = LogoStore()
        let small = try #require(CDTLogo(LogoBuilder.cdt(onid: 1, downloadDataID: 1, type: 0, logoID: 5, version: 1,
                                                         png: LogoBuilder.png(width: 48, height: 24, index: 2))))
        let hd = try #require(CDTLogo(LogoBuilder.cdt(onid: 1, downloadDataID: 1, type: 5, logoID: 5, version: 1,
                                                      png: LogoBuilder.png(width: 64, height: 36, index: 2))))
        let added = store.add(small), again = store.add(small)
        #expect(added && !again)
        #expect(store.image(originalNetworkID: 1, serviceID: 1024) == nil) // no service → logo yet
        let set = store.setLogo(5, originalNetworkID: 1, serviceID: 1024)
        #expect(set)
        #expect(store.image(originalNetworkID: 1, serviceID: 1024)?.type == 0)

        var other = LogoStore()
        other.add(hd)
        store.merge(other)
        #expect(store.image(originalNetworkID: 1, serviceID: 1024)?.type == 5)
        #expect(store.image(originalNetworkID: nil, serviceID: 1024)?.type == 5)
        #expect(store.image(originalNetworkID: 2, serviceID: 1024) == nil)

        let decoded = try JSONDecoder().decode(LogoStore.self, from: JSONEncoder().encode(store))
        #expect(decoded == store)
    }

    @Test func collectorPicksUpLogosFromTheStream() throws {
        let collector = EPGCollector()
        let sdt = LogoBuilder.sdt(tsid: 0x7FE0, onid: 0x7FE0, sid: 1024, logoID: 0x10, downloadDataID: 1)
        let cdt = LogoBuilder.cdt(onid: 0x7FE0, downloadDataID: 1, type: 2, logoID: 0x10, version: 1,
                                  png: LogoBuilder.png(width: 48, height: 27, index: 7))
        collector.feed(EITBuilder.packets([sdt, sdt], pid: 0x11))
        collector.feed(EITBuilder.packets([cdt], pid: 0x29))
        collector.flush()
        let logos = collector.takeLogoUpdates()
        #expect(logos.logoID(originalNetworkID: 0x7FE0, serviceID: 1024) == 0x10)
        #expect(logos.image(originalNetworkID: 0x7FE0, serviceID: 1024)?.type == 2)
        // Taken: the same sections again are not reported twice.
        collector.feed(EITBuilder.packets([cdt], pid: 0x29))
        collector.flush()
        #expect(collector.takeLogoUpdates().isEmpty)
    }

    @Test func sdtCarriesTheLogoReference() throws {
        let sdt = try #require(SDT(LogoBuilder.sdt(tsid: 1, onid: 2, sid: 3, logoID: 0x1FF, downloadDataID: 9)))
        #expect(sdt.tableID == 0x42)
        #expect(sdt.services.first?.logo == LogoReference(logoID: 0x1FF, version: 2, downloadDataID: 9))
    }
}
