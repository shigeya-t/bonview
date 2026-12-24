#if canImport(Darwin)
import Foundation
#else
import FoundationEssentials
#endif

// Broadcaster logos (局ロゴ), ARIB TR-B14 / TR-B15.
//
// - SDT (actual 0x42 / other 0x46) carries a logo_transmission_descriptor (0xCF) per service:
//     logo_transmission_type 0x01: reserved(7) logo_id(9) reserved(4) logo_version(12) download_data_id(16)
//     logo_transmission_type 0x02: reserved(7) logo_id(9)
//     logo_transmission_type 0x03: simple logo characters (not used here)
// - CDT (table 0xC8, PID 0x0029) carries the logo images (terrestrial):
//     table_id_extension = download_data_id, original_network_id(16), data_type(8) (0x01 = logo),
//     reserved(4) descriptors_loop_length(12), descriptors, then the data module:
//     logo_type(8) reserved(7) logo_id(9) reserved(4) logo_version(12) data_size(16) data_byte (PNG)
// - The PNG has no PLTE / tRNS chunks: receivers apply the ARIB common fixed CLUT (the same
//   128 colours as captions), which `LogoPNG.complete` inserts.
//
// logo_type gives the size in the coded picture: 0 = 48×24, 1 = 36×24, 2 = 48×27 (HD),
// 3 = 72×36, 4 = 54×36, 5 = 64×36 (HD). All are shown at about 16:9 on screen.

/// A service's logo, from the SDT's logo_transmission_descriptor.
public struct LogoReference: Equatable, Sendable {
    public var logoID: UInt16
    public var version: UInt16?
    public var downloadDataID: UInt16?

    /// Parses descriptor 0xCF; nil for simple logos (type 0x03) and malformed data.
    public init?(descriptor b: ArraySlice<UInt8>) {
        let b = Array(b)
        guard b.count >= 3 else { return nil }
        switch b[0] {
        case 0x01 where b.count >= 7:
            logoID = UInt16(b[1] & 0x01) << 8 | UInt16(b[2])
            version = UInt16(b[3] & 0x0F) << 8 | UInt16(b[4])
            downloadDataID = UInt16(b[5]) << 8 | UInt16(b[6])
        case 0x02:
            logoID = UInt16(b[1] & 0x01) << 8 | UInt16(b[2])
        default:
            return nil
        }
    }

    public init(logoID: UInt16, version: UInt16? = nil, downloadDataID: UInt16? = nil) {
        self.logoID = logoID
        self.version = version
        self.downloadDataID = downloadDataID
    }
}

/// One logo image from a CDT section.
public struct CDTLogo: Equatable, Sendable {
    public var originalNetworkID: UInt16
    public var downloadDataID: UInt16
    public var logoType: UInt8
    public var logoID: UInt16
    public var version: UInt16
    /// Complete PNG (palette added).
    public var png: Data

    public init?(_ s: [UInt8]) {
        guard let h = SectionHeader(s), h.tableID == 0xC8, s.count >= 17 else { return nil }
        downloadDataID = h.tableIDExtension
        originalNetworkID = s.u16(8)
        guard s[10] == 0x01 else { return nil } // data_type: logo
        let end = s.count - 4
        var i = 13 + s.u12(11)
        guard i + 7 <= end else { return nil }
        logoType = s[i]
        logoID = UInt16(s[i + 1] & 0x01) << 8 | UInt16(s[i + 2])
        version = UInt16(s[i + 3] & 0x0F) << 8 | UInt16(s[i + 4])
        let size = Int(s.u16(i + 5))
        i += 7
        guard logoType <= 5, size > LogoPNG.placeholderMaxSize, i + size <= end, let png = LogoPNG.complete(s[i..<(i + size)]) else { return nil }
        self.png = png
    }
}

public enum LogoPNG {
    static let signature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    /// The satellite carousel sends a blank 78-byte image for stations without a logo of that
    /// size; anything this small is not a real logo.
    public static let placeholderMaxSize = 93
    /// Largest width or height accepted. Broadcast logos are at most 72×36; anything much larger
    /// is not a logo, and decoding it could take a lot of memory (a few hundred bytes of PNG can
    /// describe a gigabyte of pixels).
    public static let maxDimension = 256

    /// Width and height from the IHDR chunk, nil when it is missing, malformed or larger than
    /// `maxDimension`.
    public static func dimensions<C: Collection>(_ bytes: C) -> (width: Int, height: Int)? where C.Element == UInt8 {
        let b = Array(bytes.prefix(8 + 8 + 13))
        guard b.count == 8 + 8 + 13, Array(b[0..<8]) == signature,
              b[8..<12].elementsEqual([0, 0, 0, 13]), b[12..<16].elementsEqual(Array("IHDR".utf8)) else { return nil }
        func be32(_ i: Int) -> Int { Int(b[i]) << 24 | Int(b[i + 1]) << 16 | Int(b[i + 2]) << 8 | Int(b[i + 3]) }
        let width = be32(16), height = be32(20)
        guard (1...maxDimension).contains(width), (1...maxDimension).contains(height) else { return nil }
        return (width, height)
    }

    /// Adds the ARIB common fixed CLUT as PLTE + tRNS after IHDR when the PNG has no palette.
    /// nil when the data is not a PNG.
    public static func complete<C: Collection>(_ bytes: C) -> Data? where C.Element == UInt8 {
        let b = Array(bytes)
        guard b.count >= 8 + 25, dimensions(b) != nil else { return nil }
        // Walk the chunks: IHDR must come first; keep the image as is when it has a palette.
        var i = 8
        var ihdrEnd: Int?
        var hasPalette = false
        while i + 12 <= b.count {
            let len = Int(b[i]) << 24 | Int(b[i + 1]) << 16 | Int(b[i + 2]) << 8 | Int(b[i + 3])
            guard len >= 0, i + 12 + len <= b.count else { break }
            let type = String(decoding: b[(i + 4)..<(i + 8)], as: UTF8.self)
            if ihdrEnd == nil {
                guard type == "IHDR" else { return nil }
                ihdrEnd = i + 12 + len
            }
            if type == "PLTE" { hasPalette = true }
            if type == "IEND" { break }
            i += 12 + len
        }
        guard let ihdrEnd else { return nil }
        if hasPalette { return Data(b) }
        return Data(b[0..<ihdrEnd] + paletteChunks + b[ihdrEnd...])
    }

    private static let paletteChunks = paletteChunks(CaptionColor.clut)

    /// What `complete` inserted up to 0.1.21, when colours 64–127 were off by one: 64–127 repeated
    /// 0–63 at half opacity, the transparent one included.
    static let oldPaletteChunks: [UInt8] = {
        let opaque = CaptionColor.clut[..<64]
        return paletteChunks(opaque + opaque.map { $0.isTransparent ? $0 : CaptionColor($0.r, $0.g, $0.b, 128) })
    }()

    private static func paletteChunks<C: Collection>(_ clut: C) -> [UInt8] where C.Element == CaptionColor {
        chunk("PLTE", clut.flatMap { [$0.r, $0.g, $0.b] }) + chunk("tRNS", clut.map(\.a))
    }

    /// Replaces the wrong palette of a logo saved (or shared by another device) by an older version;
    /// any other image is returned as is.
    static func repairingPalette(_ png: Data) -> Data {
        let start = signature.count + 25, old = oldPaletteChunks // after IHDR
        guard png.count >= start + old.count, png.dropFirst(start).prefix(old.count).elementsEqual(old) else { return png }
        return Data(png.prefix(start) + paletteChunks + png.dropFirst(start + old.count))
    }

    static func chunk(_ type: String, _ data: [UInt8]) -> [UInt8] {
        let n = UInt32(data.count)
        let body = Array(type.utf8) + data
        let crc = CRC32PNG.checksum(body)
        return [UInt8(n >> 24), UInt8(n >> 16 & 0xFF), UInt8(n >> 8 & 0xFF), UInt8(n & 0xFF)] + body
            + [UInt8(crc >> 24), UInt8(crc >> 16 & 0xFF), UInt8(crc >> 8 & 0xFF), UInt8(crc & 0xFF)]
    }
}

/// zlib / PNG CRC-32 (reflected, 0xEDB88320).
enum CRC32PNG {
    private static let table: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 { c = c & 1 != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
        return c
    }

    static func checksum(_ bytes: [UInt8]) -> UInt32 {
        var c: UInt32 = 0xFFFF_FFFF
        for b in bytes { c = table[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) }
        return c ^ 0xFFFF_FFFF
    }
}

// MARK: - Store

/// Logos collected from broadcasts: images per (network, logo ID) and the logo of each service.
public struct LogoStore: Sendable, Equatable, Codable {
    public struct LogoKey: Hashable, Sendable, Codable {
        public var originalNetworkID: UInt16
        public var logoID: UInt16
        public init(originalNetworkID: UInt16, logoID: UInt16) {
            self.originalNetworkID = originalNetworkID
            self.logoID = logoID
        }
    }

    public struct ServiceKey: Hashable, Sendable, Codable {
        public var originalNetworkID: UInt16
        public var serviceID: UInt16
        public init(originalNetworkID: UInt16, serviceID: UInt16) {
            self.originalNetworkID = originalNetworkID
            self.serviceID = serviceID
        }
    }

    public struct Image: Equatable, Sendable, Codable {
        public var type: UInt8
        public var version: UInt16
        public var png: Data
    }

    public struct Logo: Equatable, Sendable, Codable {
        public var key: LogoKey
        public var images: [Image]
    }

    public struct Service: Equatable, Sendable, Codable {
        public var key: ServiceKey
        public var logoID: UInt16
    }

    private var logos: [LogoKey: [UInt8: Image]] = [:]
    private var services: [ServiceKey: UInt16] = [:]

    public init() {}

    public var isEmpty: Bool { logos.isEmpty && services.isEmpty }
    public var logoCount: Int { logos.count }

    /// Display preference: HD large, HD small, then the SD sizes (largest first).
    static let typePreference: [UInt8] = [5, 2, 3, 4, 0, 1]

    /// Returns true when something changed.
    @discardableResult
    public mutating func add(_ logo: CDTLogo) -> Bool {
        let key = LogoKey(originalNetworkID: logo.originalNetworkID, logoID: logo.logoID)
        let image = Image(type: logo.logoType, version: logo.version, png: logo.png)
        return add(image, for: key)
    }

    @discardableResult
    mutating func add(_ image: Image, for key: LogoKey) -> Bool {
        // Also guards images read from a saved or shared file, which did not come through
        // `LogoPNG.complete` here.
        guard LogoPNG.dimensions(image.png) != nil else { return false }
        var image = image
        image.png = LogoPNG.repairingPalette(image.png)
        if logos[key]?[image.type] == image { return false }
        // Untrusted input: logos of endless (network, logo ID) pairs are not kept.
        guard logos[key] != nil || logos.count < Self.maxEntries else { return false }
        logos[key, default: [:]][image.type] = image
        return true
    }

    @discardableResult
    public mutating func setLogo(_ logoID: UInt16, originalNetworkID: UInt16, serviceID: UInt16) -> Bool {
        let key = ServiceKey(originalNetworkID: originalNetworkID, serviceID: serviceID)
        if services[key] == logoID { return false }
        guard services[key] != nil || services.count < Self.maxEntries else { return false }
        services[key] = logoID
        return true
    }

    /// Logos and services kept, each (all networks together carry a few hundred).
    static let maxEntries = 4096

    /// Add everything from `other` (its data wins).
    public mutating func merge(_ other: LogoStore) {
        for (key, images) in other.logos {
            for image in images.values { add(image, for: key) }
        }
        for (key, id) in other.services { setLogo(id, originalNetworkID: key.originalNetworkID, serviceID: key.serviceID) }
    }

    public var allLogos: [Logo] {
        logos.map { Logo(key: $0.key, images: $0.value.values.sorted { $0.type < $1.type }) }
            .sorted { ($0.key.originalNetworkID, $0.key.logoID) < ($1.key.originalNetworkID, $1.key.logoID) }
    }

    public var allServices: [Service] {
        services.map { Service(key: $0.key, logoID: $0.value) }
            .sorted { ($0.key.originalNetworkID, $0.key.serviceID) < ($1.key.originalNetworkID, $1.key.serviceID) }
    }

    public func logoID(originalNetworkID: UInt16, serviceID: UInt16) -> UInt16? {
        services[ServiceKey(originalNetworkID: originalNetworkID, serviceID: serviceID)]
    }

    /// The best image of a service's logo. `originalNetworkID` nil (a channel scanned without
    /// one) matches any network.
    public func image(originalNetworkID: UInt16?, serviceID: UInt16) -> Image? {
        let keys = originalNetworkID.map { [ServiceKey(originalNetworkID: $0, serviceID: serviceID)] }
            ?? services.keys.filter { $0.serviceID == serviceID }.sorted { $0.originalNetworkID < $1.originalNetworkID }
        for key in keys {
            guard let id = services[key], let images = logos[LogoKey(originalNetworkID: key.originalNetworkID, logoID: id)] else { continue }
            for t in Self.typePreference { if let i = images[t] { return i } }
        }
        return nil
    }

    // MARK: Codable

    private enum CodingKeys: String, CodingKey { case logos, services }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        for l in try c.decodeIfPresent([Logo].self, forKey: .logos) ?? [] {
            for i in l.images { add(i, for: l.key) }
        }
        for s in try c.decodeIfPresent([Service].self, forKey: .services) ?? [] {
            setLogo(s.logoID, originalNetworkID: s.key.originalNetworkID, serviceID: s.key.serviceID)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(allLogos, forKey: .logos)
        try c.encode(allServices, forKey: .services)
    }
}
