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
        guard let devices = try? fm.contentsOfDirectory(at: devicesFolder, includingPropertiesForKeys: nil) else { return [] }
        var result: [Entry] = []
        for device in devices where device.lastPathComponent != deviceID && !device.lastPathComponent.hasPrefix(".") {
            let keys: [URLResourceKey] = [.isRegularFileKey, .contentModificationDateKey, .isUbiquitousItemKey,
                                          .ubiquitousItemDownloadingStatusKey]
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
                      let v = try? url.resourceValues(forKeys: Set(keys)), v.isRegularFile == true,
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

    /// The decompressed content of a file (nil when it cannot be read or is not compressed data).
    public static func read(_ url: URL) -> Data? {
        var data: Data?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: nil) { url in
            data = try? Data(contentsOf: url)
        }
        guard let data else { return nil }
        return try? (data as NSData).decompressed(using: .lzfse) as Data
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
