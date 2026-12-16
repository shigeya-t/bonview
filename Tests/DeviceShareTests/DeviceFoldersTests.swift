import Foundation
import Testing
@testable import DeviceShare

@Suite struct DeviceFoldersTests {
    static func tempRoot() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("DeviceFoldersTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func devicesSeeEachOthersFilesOnly() throws {
        let root = try Self.tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let mac = DeviceFolders(root: root, deviceID: "MAC")
        let phone = DeviceFolders(root: root, deviceID: "PHONE")
        let guide = Data(String(repeating: "番組表", count: 2000).utf8)
        try mac.write(guide, as: "EPG/0C0FFEE0-0000-4000-8000-000000000001.json")
        try mac.write(Data("{}".utf8), as: "Logos.json")
        try phone.write(Data("phone".utf8), as: "Logos.json")

        // Stored compressed.
        let stored = try Data(contentsOf: mac.ownFolder.appendingPathComponent("EPG/0C0FFEE0-0000-4000-8000-000000000001.json.lzfse"))
        #expect(stored.count < guide.count / 10)

        let seen = phone.otherDevicesFiles()
        #expect(Set(seen.map(\.name)) == ["EPG/0C0FFEE0-0000-4000-8000-000000000001.json", "Logos.json"])
        #expect(seen.allSatisfy { $0.device == "MAC" })
        let entry = try #require(seen.first { $0.name.hasPrefix("EPG/") })
        #expect(DeviceFolders.read(entry.url) == guide)
        #expect(mac.otherDevicesFiles().map(\.name) == ["Logos.json"])

        // Not compressed data: nothing.
        let junk = mac.ownFolder.appendingPathComponent("junk.lzfse")
        try Data([1, 2, 3]).write(to: junk)
        #expect(DeviceFolders.read(junk) == nil)

        mac.remove("Logos.json")
        #expect(!phone.otherDevicesFiles().contains { $0.name == "Logos.json" })
    }

    @Test func oldDevicesAreRemoved() throws {
        let root = try Self.tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let old = DeviceFolders(root: root, deviceID: "OLD")
        let current = DeviceFolders(root: root, deviceID: "NEW")
        try old.write(Data("x".utf8), as: "Logos.json")
        try current.write(Data("y".utf8), as: "Logos.json")
        let file = old.ownFolder.appendingPathComponent("Logos.json.lzfse")
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-90 * 86400)], ofItemAtPath: file.path)

        current.removeDevices(notUpdatedSince: Date().addingTimeInterval(-60 * 86400))
        #expect(!FileManager.default.fileExists(atPath: old.ownFolder.path))
        #expect(FileManager.default.fileExists(atPath: current.ownFolder.path))
    }
}

@Suite struct DeviceFoldersLimitTests {
    @Test func decompressesWithinTheLimitOnly() throws {
        let data = Data(String(repeating: "番組表のデータ", count: 50_000).utf8)
        let compressed = try (data as NSData).compressed(using: .lzfse) as Data
        #expect(DeviceFolders.decompress(compressed, limit: data.count) == data)
        // A small file that expands past the limit is refused, not read whole.
        #expect(DeviceFolders.decompress(compressed, limit: data.count - 1) == nil)
        #expect(DeviceFolders.decompress(compressed.prefix(compressed.count / 2), limit: data.count) == nil)
        #expect(DeviceFolders.decompress(Data(), limit: 100) == nil)
    }

    @Test func symbolicLinksAreNotRead() throws {
        let root = try DeviceFoldersTests.tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let mac = DeviceFolders(root: root, deviceID: "MAC")
        let phone = DeviceFolders(root: root, deviceID: "PHONE")
        try mac.write(Data("{}".utf8), as: "Logos.json")
        let outside = root.appendingPathComponent("outside", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data("secret".utf8).write(to: outside.appendingPathComponent("file.lzfse"))
        let fm = FileManager.default
        // A file link inside a device folder, and a whole device folder that is a link.
        try fm.createSymbolicLink(at: mac.ownFolder.appendingPathComponent("link.json.lzfse"),
                                  withDestinationURL: outside.appendingPathComponent("file.lzfse"))
        try fm.createSymbolicLink(at: root.appendingPathComponent("Devices/OTHER"), withDestinationURL: outside)

        #expect(phone.otherDevicesFiles().map(\.name) == ["Logos.json"])
        #expect(DeviceFolders.read(mac.ownFolder.appendingPathComponent("link.json.lzfse")) == nil)
    }
}
