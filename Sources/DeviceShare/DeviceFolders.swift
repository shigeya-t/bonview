import Compression
import Foundation

/// Files shared between a user's devices through a folder that iCloud Drive keeps in sync (the
/// app's ubiquity container, or any directory in tests).
///
/// Every device writes only to its own subfolder, `Devices/<device ID>/`, and reads the others',
/// so two devices never write the same file and iCloud never has a conflict to resolve. Files are
/// stored LZFSE-compressed with a `.lzfse` suffix; names may contain subfolders (`EPG/<id>.json`).
///
/// Reads and writes go through `NSFileCoordinator`, as iCloud requires. Files of other devices
/// that are not downloaded yet are requested and reported on a later call. Not thread-safe: use
/// from one queue.
public final class DeviceFolders {
    public let root: URL
    public let deviceID: String
    static let suffix = ".lzfse"
    /// Largest file read from another device, compressed and decompressed. Guide files are a few
    /// MB; the folder syncs from the user's other devices, but a corrupt or crafted file must not
    /// take all memory (LZFSE expands a lot).
    public static let maxCompressedSize = 64 << 20
    public static let maxSize = 256 << 20

    public init(root: URL, deviceID: String) {
        self.root = root
        self.deviceID = deviceID
    }

    var devicesFolder: URL { root.appendingPathComponent("Devices", isDirectory: true) }
    public var ownFolder: URL { devicesFolder.appendingPathComponent(deviceID, isDirectory: true) }

    /// Write `data` as this device's copy of `name`.
    public func write(_ data: Data, as name: String) throws {
        let compressed = try (data as NSData).compressed(using: .lzfse) as Data
        let url = ownFolder.appendingPathComponent(name + Self.suffix)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var coordinationError: NSError?
        var writeError: Error?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &coordinationError) { url in
            do { try compressed.write(to: url, options: .atomic) } catch { writeError = error }
        }
        if let e = coordinationError ?? writeError { throw e }
    }

    /// Remove this device's copy of `name`.
    public func remove(_ name: String) {
        let url = ownFolder.appendingPathComponent(name + Self.suffix)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forDeleting, error: nil) { url in
            try? FileManager.default.removeItem(at: url)
        }
    }

    public struct Entry: Equatable, Sendable {
        public var device: String
        /// The shared name, without the device folder and the suffix (`EPG/<id>.json`).
        public var name: String
        public var url: URL
        public var modified: Date
    }

    /// The other devices' files that are available locally. Those still in the cloud only are
    /// asked to download (they show up in a later call).
    public func otherDevicesFiles() -> [Entry] {
        let fm = FileManager.default
        // A link would read another folder than the one iCloud syncs.
        guard !Self.isSymbolicLink(devicesFolder),
              let devices = try? fm.contentsOfDirectory(at: devicesFolder, includingPropertiesForKeys: nil) else { return [] }
        var result: [Entry] = []
        for device in devices where device.lastPathComponent != deviceID && !device.lastPathComponent.hasPrefix(".")
            && !Self.isSymbolicLink(device) {
            let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey,
                                          .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]
            guard let walker = fm.enumerator(at: device, includingPropertiesForKeys: keys) else { continue }
            let base = device.standardizedFileURL.path + "/"
            for case let url as URL in walker {
                var file = url.lastPathComponent
                // Not downloaded (older iCloud): a hidden `.<name>.icloud` placeholder.
                if file.hasPrefix("."), file.hasSuffix(".icloud") {
                    file = String(file.dropFirst().dropLast(".icloud".count))
                    if file.hasSuffix(Self.suffix) {
                        try? fm.startDownloadingUbiquitousItem(at: url.deletingLastPathComponent().appendingPathComponent(file))
                    }
                    continue
                }
                guard file.hasSuffix(Self.suffix),
                      let v = try? url.resourceValues(forKeys: Set(keys)), v.isRegularFile == true, v.isSymbolicLink != true,
                      let modified = v.contentModificationDate else { continue }
                if v.isUbiquitousItem == true, v.ubiquitousItemDownloadingStatus != .current {
                    try? fm.startDownloadingUbiquitousItem(at: url)
                    continue
                }
                let path = url.standardizedFileURL.path
                guard path.hasPrefix(base) else { continue }
                let name = String(path.dropFirst(base.count).dropLast(Self.suffix.count))
                result.append(Entry(device: device.lastPathComponent, name: name, url: url, modified: modified))
            }
        }
        return result.sorted { ($0.modified, $0.name) < ($1.modified, $1.name) }
    }

    /// The decompressed content of a file (nil when it cannot be read, is not compressed data, is
    /// a symbolic link or is larger than `maxCompressedSize` / `maxSize`).
    public static func read(_ url: URL) -> Data? {
        var data: Data?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: nil) { url in
            guard !isSymbolicLink(url), let handle = try? FileHandle(forReadingFrom: url) else { return }
            defer { try? handle.close() }
            data = try? handle.read(upToCount: maxCompressedSize + 1)
        }
        guard let data, data.count <= maxCompressedSize else { return nil }
        return decompress(data, limit: maxSize)
    }

    static func isSymbolicLink(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
    }

    /// LZFSE-decompresses `data` (as `NSData.compressed(using: .lzfse)` writes it), giving up past
    /// `limit` bytes of output.
    static func decompress(_ data: Data, limit: Int) -> Data? {
        let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { stream.deallocate() }
        guard compression_stream_init(stream, COMPRESSION_STREAM_DECODE, COMPRESSION_LZFSE) == COMPRESSION_STATUS_OK else {
            return nil
        }
        defer { compression_stream_destroy(stream) }
        let chunk = 1 << 16
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: chunk)
        defer { buffer.deallocate() }
        var output = Data()
        return data.withUnsafeBytes { (input: UnsafeRawBufferPointer) -> Data? in
            guard let base = input.bindMemory(to: UInt8.self).baseAddress else { return nil }
            stream.pointee.src_ptr = base
            stream.pointee.src_size = input.count
            while true {
                stream.pointee.dst_ptr = buffer
                stream.pointee.dst_size = chunk
                let status = compression_stream_process(stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                let produced = chunk - stream.pointee.dst_size
                guard output.count + produced <= limit else { return nil }
                output.append(buffer, count: produced)
                switch status {
                case COMPRESSION_STATUS_END: return output
                case COMPRESSION_STATUS_OK:
                    // No progress with all input given: truncated data.
                    if produced == 0 && stream.pointee.src_size == 0 { return nil }
                default: return nil
                }
            }
        }
    }

    /// Delete the folders of other devices that wrote nothing since `date` (an app deleted and
    /// installed again comes back as a new device).
    public func removeDevices(notUpdatedSince date: Date) {
        let fm = FileManager.default
        guard let devices = try? fm.contentsOfDirectory(at: devicesFolder, includingPropertiesForKeys: nil) else { return }
        for device in devices where device.lastPathComponent != deviceID && !device.lastPathComponent.hasPrefix(".") {
            var newest = Date.distantPast
            if let walker = fm.enumerator(at: device, includingPropertiesForKeys: [.contentModificationDateKey]) {
                for case let url as URL in walker {
                    if let d = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, d > newest {
                        newest = d
                    }
                }
            }
            guard newest < date else { continue }
            NSFileCoordinator().coordinate(writingItemAt: device, options: .forDeleting, error: nil) { url in
                try? fm.removeItem(at: url)
            }
        }
    }
}
