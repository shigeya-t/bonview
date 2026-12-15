import CZlib
#if canImport(Darwin)
import Foundation
#else
import FoundationEssentials
#endif

// Satellite (BS / CS) broadcaster logos, ARIB TR-B15 / STD-B21 全受信機共通データ.
//
// BS / CS send no CDT. Their logos come in a DSM-CC data carousel of the engineering service
// (service 929 on one BS transponder, e.g. NHK BS's): the PMT lists one ES for BS logos
// (stream_type 0x0D, component_tag 0x79) and one for CS logos (0x7A). The carousel only flows
// during the broadcaster's download periods, in bursts; outside them those ESs are silent.
//
//   DII (table 0x3B): dsmccMessageHeader (protocolDiscriminator 0x11, dsmccType 0x03,
//     messageId 0x1002, transaction_id(32), reserved(8), adaptationLength(8), messageLength(16),
//     adaptation), downloadId(32), blockSize(16), windowSize(8), ackPeriod(8),
//     tCDownloadWindow(32), tCDownloadScenario(32), compatibilityDescriptor (length(16) + bytes),
//     numberOfModules(16), per module: moduleId(16), moduleSize(32), moduleVersion(8),
//     moduleInfoLength(8), moduleInfo (descriptors: 0x02 name, 0xC2 compression type)
//   DDB (table 0x3C, table_id_extension = moduleId): dsmccDownloadDataHeader (messageId 0x1003,
//     downloadId(32), reserved(8), adaptationLength(8), messageLength(16), adaptation),
//     moduleId(16), moduleVersion(8), reserved(8), blockNumber(16), blockData
//   Logo modules are named "LOGO-0n" (BS) / "CS_LOGO-0n" (CS), n = logo_type:
//     logo_type(8), number_of_loop(16), per logo: reserved(7) logo_id(9), number_of_services(8),
//     per service: original_network_id(16) transport_stream_id(16) service_id(16),
//     data_size(16), data_byte (PNG without palette, see `LogoPNG`)

/// The component tags of the logo ESs of the engineering service.
public enum LogoCarouselES {
    public static let componentTags: Set<UInt8> = [0x79, 0x7A]

    public static func isLogoCarousel(_ es: ElementaryStreamInfo) -> Bool {
        es.streamType == 0x0D && es.componentTag.map(componentTags.contains) == true
    }
}

/// DownloadInfoIndication.
public struct DSMCCDownloadInfo: Equatable, Sendable {
    public struct Module: Equatable, Sendable {
        public var id: UInt16
        public var size: Int
        public var version: UInt8
        public var name: String
        /// Compression type descriptor (0xC2) present: zlib.
        public var compressed: Bool
    }

    public var downloadID: UInt32
    public var blockSize: Int
    public var modules: [Module]

    public init?(_ s: [UInt8]) {
        guard let h = SectionHeader(s), h.tableID == 0x3B, s.count >= 8 + 12 + 20 + 4 else { return nil }
        let end = s.count - 4
        var i = 8
        guard s[i] == 0x11, s[i + 1] == 0x03, s.u16(i + 2) == 0x1002 else { return nil }
        let adaptation = Int(s[i + 9])
        i += 12 + adaptation
        guard i + 20 + 2 <= end else { return nil }
        downloadID = UInt32(s[i]) << 24 | UInt32(s[i + 1]) << 16 | UInt32(s[i + 2]) << 8 | UInt32(s[i + 3])
        blockSize = Int(s.u16(i + 4))
        i += 4 + 2 + 1 + 1 + 4 + 4
        i += 2 + Int(s.u16(i)) // compatibilityDescriptor
        guard blockSize > 0, i + 2 <= end else { return nil }
        let count = Int(s.u16(i))
        i += 2
        modules = []
        for _ in 0..<count {
            guard i + 8 <= end else { return nil }
            let id = s.u16(i)
            let size = Int(s[i + 2]) << 24 | Int(s[i + 3]) << 16 | Int(s[i + 4]) << 8 | Int(s[i + 5])
            let version = s[i + 6]
            let infoLength = Int(s[i + 7])
            i += 8
            guard i + infoLength <= end else { return nil }
            var name = "", compressed = false
            var k = i
            while k + 2 <= i + infoLength {
                let tag = s[k], len = Int(s[k + 1])
                guard k + 2 + len <= i + infoLength else { break }
                if tag == 0x02 { name = String(decoding: s[(k + 2)..<(k + 2 + len)], as: UTF8.self) }
                if tag == 0xC2 { compressed = true }
                k += 2 + len
            }
            modules.append(Module(id: id, size: size, version: version, name: name, compressed: compressed))
            i += infoLength
        }
    }
}

/// DownloadDataBlock.
public struct DSMCCDataBlock: Sendable {
    public var downloadID: UInt32
    public var moduleID: UInt16
    public var moduleVersion: UInt8
    public var blockNumber: Int
    public var data: ArraySlice<UInt8>

    public init?(_ s: [UInt8]) {
        guard let h = SectionHeader(s), h.tableID == 0x3C, s.count >= 8 + 12 + 6 + 4 else { return nil }
        var i = 8
        guard s[i] == 0x11, s[i + 1] == 0x03, s.u16(i + 2) == 0x1003 else { return nil }
        downloadID = UInt32(s[i + 4]) << 24 | UInt32(s[i + 5]) << 16 | UInt32(s[i + 6]) << 8 | UInt32(s[i + 7])
        i += 12 + Int(s[i + 9])
        guard i + 6 <= s.count - 4 else { return nil }
        moduleID = s.u16(i)
        moduleVersion = s[i + 2]
        blockNumber = Int(s.u16(i + 4))
        data = s[(i + 6)..<(s.count - 4)]
    }
}

/// One logo of a logo module, with the services that use it.
public struct CarouselLogo: Equatable, Sendable {
    public struct Service: Hashable, Sendable {
        public var originalNetworkID: UInt16
        public var transportStreamID: UInt16
        public var serviceID: UInt16
    }

    public var logoType: UInt8
    public var logoID: UInt16
    public var services: [Service]
    /// Complete PNG (palette added).
    public var png: Data

    /// Parses the content of a "LOGO-0n" / "CS_LOGO-0n" module. Logos whose image is not a PNG,
    /// or only the tiny blank placeholder sent for stations without that logo size, are left out.
    public static func parseModule(_ d: [UInt8]) -> [CarouselLogo] {
        guard d.count >= 3 else { return [] }
        let type = d[0]
        guard type <= 5 else { return [] }
        let count = Int(d.u16(1))
        var out: [CarouselLogo] = []
        var i = 3
        for _ in 0..<count {
            guard i + 3 <= d.count else { break }
            let logoID = d.u16(i) & 0x01FF
            let n = Int(d[i + 2])
            i += 3
            guard i + n * 6 + 2 <= d.count else { break }
            var services: [Service] = []
            for k in 0..<n {
                let p = i + k * 6
                services.append(Service(originalNetworkID: d.u16(p), transportStreamID: d.u16(p + 2), serviceID: d.u16(p + 4)))
            }
            i += n * 6
            let size = Int(d.u16(i))
            i += 2
            guard i + size <= d.count else { break }
            if size > LogoPNG.placeholderMaxSize, let png = LogoPNG.complete(d[i..<(i + size)]) {
                out.append(CarouselLogo(logoType: type, logoID: logoID, services: services, png: png))
            }
            i += size
        }
        return out
    }
}

extension LogoStore {
    /// Adds the logo for each of its services (the module's services may be on several networks:
    /// CS logos cover networks 6 and 7). Returns true when something changed.
    @discardableResult
    public mutating func add(_ logo: CarouselLogo, version: UInt16) -> Bool {
        var changed = false
        for s in logo.services {
            let key = LogoKey(originalNetworkID: s.originalNetworkID, logoID: logo.logoID)
            if add(Image(type: logo.logoType, version: version, png: logo.png), for: key) { changed = true }
            if setLogo(logo.logoID, originalNetworkID: s.originalNetworkID, serviceID: s.serviceID) { changed = true }
        }
        return changed
    }
}

/// Assembles the logo modules of the engineering service's carousel from DII / DDB sections.
/// Blocks received before their DII are kept (bounded), and progress survives retuning: a burst
/// may be split across several visits of the transponder. Not thread-safe.
public struct LogoCarouselAssembler: Sendable {
    struct ModuleKey: Hashable, Sendable {
        var downloadID: UInt32
        var moduleID: UInt16
        var version: UInt8
    }

    struct Module: Sendable {
        var info: DSMCCDownloadInfo.Module?
        var blockSize: Int?
        var blocks: [Int: [UInt8]] = [:]
        var bytes = 0
    }

    private var modules: [ModuleKey: Module] = [:]
    /// Modules already assembled (they repeat in every cycle of the carousel).
    private var done: Set<ModuleKey> = []
    private(set) var totalBytes = 0
    var moduleCount: Int { modules.count }
    /// Most block data kept for incomplete modules (a whole BS + CS cycle is a few hundred KB).
    static let maxBytes = 8 << 20
    static let maxModuleSize = 1 << 20
    /// Most incomplete modules kept, and most completed ones remembered (a carousel has a dozen
    /// logo modules; versions change rarely).
    static let maxModules = 256
    static let maxDone = 1024

    public init() {}

    /// Whether a logo module announced by a DII is not complete yet (BS and CS modules may arrive
    /// at different times).
    public var isAssembling: Bool { modules.values.contains { $0.info != nil } }

    static func isLogoModule(_ name: String) -> Bool {
        name.hasPrefix("LOGO-") || name.hasPrefix("CS_LOGO-")
    }

    /// Feeds a DII or DDB section; returns the logos of modules completed by it, with their
    /// module version.
    public mutating func push(_ s: [UInt8]) -> [(logo: CarouselLogo, version: UInt16)] {
        switch s.first {
        case 0x3B:
            guard let dii = DSMCCDownloadInfo(s) else { return [] }
            var out: [(logo: CarouselLogo, version: UInt16)] = []
            // An empty module could never complete: it would stay "assembling" and hold a slot.
            for m in dii.modules where Self.isLogoModule(m.name) && (1...Self.maxModuleSize).contains(m.size) {
                let key = ModuleKey(downloadID: dii.downloadID, moduleID: m.id, version: m.version)
                guard !done.contains(key) else { continue }
                // A new version replaces what was collected of older ones.
                for k in modules.keys where k.downloadID == key.downloadID && k.moduleID == key.moduleID && k.version != key.version {
                    totalBytes -= modules.removeValue(forKey: k)?.bytes ?? 0
                }
                if modules[key] == nil, modules.count >= Self.maxModules { dropUnclaimed(untilFree: 0) }
                guard var module = modules.removeValue(forKey: key) ?? (modules.count < Self.maxModules ? Module() : nil) else { continue }
                module.info = m
                module.blockSize = dii.blockSize
                // Blocks received before the DII that do not fit the announced module.
                let count = (m.size + dii.blockSize - 1) / dii.blockSize
                for (n, block) in module.blocks where n >= count || block.count > dii.blockSize {
                    module.blocks[n] = nil
                    module.bytes -= block.count
                    totalBytes -= block.count
                }
                modules[key] = module
                out += complete(key)
            }
            return out
        case 0x3C:
            guard let ddb = DSMCCDataBlock(s) else { return [] }
            let key = ModuleKey(downloadID: ddb.downloadID, moduleID: ddb.moduleID, version: ddb.moduleVersion)
            guard !ddb.data.isEmpty, !done.contains(key) else { return [] }
            guard var module = modules[key] ?? (modules.count < Self.maxModules ? Module() : nil) else { return [] }
            guard module.blocks[ddb.blockNumber] == nil else { return [] }
            if let info = module.info, let blockSize = module.blockSize {
                // Only the blocks the DII announced, each at most one block long.
                guard ddb.blockNumber < (info.size + blockSize - 1) / blockSize, ddb.data.count <= blockSize else { return [] }
            }
            // A logo module's block makes room by dropping modules no DII has claimed yet;
            // otherwise, without room, the block is dropped (it comes round again next cycle).
            if module.info != nil, totalBytes + ddb.data.count > Self.maxBytes { dropUnclaimed(untilFree: ddb.data.count) }
            guard totalBytes + ddb.data.count <= Self.maxBytes else { return [] }
            modules[key] = nil
            module.blocks[ddb.blockNumber] = Array(ddb.data)
            module.bytes += ddb.data.count
            totalBytes += ddb.data.count
            modules[key] = module
            return complete(key)
        default:
            return []
        }
    }

    /// Drops modules no DII has claimed as logo modules until `bytes` more fit and there is room
    /// for one more module.
    private mutating func dropUnclaimed(untilFree bytes: Int) {
        for (k, m) in modules where m.info == nil {
            modules[k] = nil
            totalBytes -= m.bytes
            if totalBytes + bytes <= Self.maxBytes, modules.count < Self.maxModules { return }
        }
    }

    private mutating func complete(_ key: ModuleKey) -> [(logo: CarouselLogo, version: UInt16)] {
        guard let module = modules[key], let info = module.info, let blockSize = module.blockSize else { return [] }
        let count = (info.size + blockSize - 1) / blockSize
        guard count > 0, (0..<count).allSatisfy({ module.blocks[$0] != nil }) else { return [] }
        modules[key] = nil
        totalBytes -= module.bytes
        // Forgetting what was done only means assembling a module once more.
        if done.count >= Self.maxDone { done.removeAll() }
        done.insert(key)
        var data: [UInt8] = []
        data.reserveCapacity(info.size)
        for n in 0..<count { data += module.blocks[n]! }
        if data.count > info.size { data.removeLast(data.count - info.size) }
        if info.compressed {
            guard let inflated = Self.inflate(data) else { return [] }
            data = inflated
        }
        return CarouselLogo.parseModule(data).map { ($0, UInt16(info.version)) }
    }

    /// zlib (RFC 1950) → bytes, at most `maxOutput` of them (the input is broadcast data, so a
    /// tiny module must not be able to inflate into gigabytes). Raw deflate after the 2-byte header;
    /// the Adler-32 trailer is not checked (the module's CRC already was).
    static func inflate(_ d: [UInt8], maxOutput: Int = maxModuleSize) -> [UInt8]? {
        guard d.count > 6, d[0] & 0x0F == 8 else { return nil }
        var stream = z_stream()
        // inflateInit2 is a macro; -15: raw deflate with a 32 KiB window.
        guard inflateInit2_(&stream, -15, zlibVersion(), Int32(MemoryLayout<z_stream>.size)) == Z_OK else { return nil }
        defer { inflateEnd(&stream) }
        var input = Array(d.dropFirst(2))
        var out: [UInt8] = []
        var chunk = [UInt8](repeating: 0, count: 16 * 1024)
        let inputCount = input.count
        return input.withUnsafeMutableBufferPointer { inBuf -> [UInt8]? in
            stream.next_in = inBuf.baseAddress
            stream.avail_in = uInt(inputCount)
            while true {
                let (rc, produced) = chunk.withUnsafeMutableBufferPointer { outBuf -> (Int32, Int) in
                    stream.next_out = outBuf.baseAddress
                    stream.avail_out = uInt(outBuf.count)
                    let rc = CZlib.inflate(&stream, Z_NO_FLUSH)
                    return (rc, outBuf.count - Int(stream.avail_out))
                }
                guard rc == Z_OK || rc == Z_STREAM_END else { return nil }
                guard out.count + produced <= maxOutput else { return nil }
                out += chunk[0..<produced]
                if rc == Z_STREAM_END { return out }
                // Input used up without the end of the stream: truncated module.
                if produced == 0 && stream.avail_in == 0 { return nil }
            }
        }
    }
}
