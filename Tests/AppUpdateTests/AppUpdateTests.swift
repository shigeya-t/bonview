import Foundation
import Testing
@testable import AppUpdate

@Suite struct UpdateManifestTests {
    static let json = """
    {"version":"0.1.15","build":23,"minimumSystemVersion":"14.0",
     "releaseURL":"https://github.com/example/bonview/releases/tag/v0.1.15",
     "notesURL":"https://api.github.com/repos/example/bonview/releases/tags/v0.1.15",
     "downloads":[{"arch":"arm64","url":"https://github.com/example/bonview/releases/download/v0.1.15/BonView-0.1.15-macOS-arm64.zip",
                   "sha256":"00ff","size":1234}]}
    """

    @Test func decodesAndPicksTheDownload() throws {
        let m = try JSONDecoder().decode(UpdateManifest.self, from: Data(Self.json.utf8))
        #expect(m.version == "0.1.15")
        #expect(m.build == 23)
        #expect(m.download(for: "arm64")?.size == 1234)
        #expect(m.download(for: "x86_64") == nil)
        #expect(m.notesURL?.host == "api.github.com")
    }

    @Test func comparesByBuildNumber() throws {
        let m = try JSONDecoder().decode(UpdateManifest.self, from: Data(Self.json.utf8))
        #expect(AppVersion(version: "0.1.14", build: 22).isOlder(than: m))
        // A release refreshed in place: same version, newer build.
        #expect(AppVersion(version: "0.1.15", build: 22).isOlder(than: m))
        #expect(!AppVersion(version: "0.1.15", build: 23).isOlder(than: m))
        #expect(!AppVersion(version: "0.1.16", build: 24).isOlder(than: m))
        #expect(AppVersion(version: "0.1.15", build: 23).label == "0.1.15 (23)")
    }

    @Test func checksTheMinimumSystemVersion() throws {
        var m = try JSONDecoder().decode(UpdateManifest.self, from: Data(Self.json.utf8))
        #expect(m.supportsSystem(OperatingSystemVersion(majorVersion: 14, minorVersion: 0, patchVersion: 0)))
        #expect(m.supportsSystem(OperatingSystemVersion(majorVersion: 15, minorVersion: 2, patchVersion: 0)))
        #expect(!m.supportsSystem(OperatingSystemVersion(majorVersion: 13, minorVersion: 6, patchVersion: 0)))
        m.minimumSystemVersion = "14.4"
        #expect(!m.supportsSystem(OperatingSystemVersion(majorVersion: 14, minorVersion: 3, patchVersion: 9)))
        m.minimumSystemVersion = nil
        #expect(m.supportsSystem(OperatingSystemVersion(majorVersion: 10, minorVersion: 0, patchVersion: 0)))
    }

    @Test func formatsReleaseNotes() throws {
        let blocks = ReleaseNotes.blocks("## Mac\n- **字幕**の修正\n  - `code`\n本文")
        guard blocks.count == 1, case .text(let notes) = blocks[0] else { Issue.record("\(blocks)"); return }
        #expect(String(notes.characters) == "Mac\n• 字幕の修正\n  • code\n本文")
        let heading = notes.runs.first { String(notes[$0.range].characters) == "Mac" }
        #expect(heading?.inlinePresentationIntent == .stronglyEmphasized)
    }

    @Test func parsesReleaseNoteTables() {
        let markdown = """
        ## ダウンロード

        | ファイル | 内容 |
        |---|:--|
        | `BonView.zip` | アプリ本体 \\| 署名済み |
        | SHA256SUMS.txt |
        | a | b | c |

        以上
        """
        let blocks = ReleaseNotes.blocks(markdown)
        #expect(blocks.count == 3)
        guard blocks.count == 3, case .text(let before) = blocks[0], case .table(let header, let rows) = blocks[1],
              case .text(let after) = blocks[2] else { Issue.record("\(blocks)"); return }
        #expect(String(before.characters) == "ダウンロード")
        #expect(header.map { String($0.characters) } == ["ファイル", "内容"])
        #expect(rows.map { $0.map { String($0.characters) } } == [
            ["BonView.zip", "アプリ本体 | 署名済み"], ["SHA256SUMS.txt", ""], ["a", "b"],
        ])
        #expect(rows[0][0].runs.first?.inlinePresentationIntent == .code)
        #expect(String(after.characters) == "以上")
        // Pipes without a delimiter row are plain text.
        guard case .text(let plain) = ReleaseNotes.blocks("a | b\nc | d").first else { Issue.record("not text"); return }
        #expect(String(plain.characters) == "a | b\nc | d")
    }
}

@Suite struct UpdateInstallerTests {
    static func tempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("AppUpdateTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// A minimal (unsigned) bundle with an Info.plist and a marker file.
    static func makeApp(at url: URL, build: Int, bundleID: String = "io.example.BonView", marker: String) throws {
        let contents = url.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
        let info: [String: Any] = ["CFBundleIdentifier": bundleID, "CFBundleVersion": String(build),
                                   "CFBundleShortVersionString": "0.1.\(build)", "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        try Data(marker.utf8).write(to: contents.appendingPathComponent("MacOS/marker"))
    }

    static func marker(_ app: URL) -> String? {
        (try? Data(contentsOf: app.appendingPathComponent("Contents/MacOS/marker"))).map { String(decoding: $0, as: UTF8.self) }
    }

    /// The installed app, and a release zip of a newer one with its download entry.
    static func fixture() throws -> (root: URL, installed: URL, zip: URL, item: UpdateManifest.Download) {
        let root = try tempDir()
        let installed = root.appendingPathComponent("Applications/BonView.app")
        try makeApp(at: installed, build: 22, marker: "old")
        let build = root.appendingPathComponent("build")
        try FileManager.default.createDirectory(at: build, withIntermediateDirectories: true)
        try makeApp(at: build.appendingPathComponent("BonView.app"), build: 23, marker: "new")
        let zip = root.appendingPathComponent("BonView-0.1.23-macOS-arm64.zip")
        try UpdateInstaller.run("/usr/bin/ditto", ["-c", "-k", "--keepParent", build.appendingPathComponent("BonView.app").path, zip.path])
        let item = UpdateManifest.Download(arch: "arm64", url: URL(string: "https://example.com/u.zip")!,
                                           sha256: try UpdateInstaller.sha256(of: zip), size: 1)
        return (root, installed, zip, item)
    }

    @Test func stagesAndInstallsAnUpdate() throws {
        let f = try Self.fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let installer = UpdateInstaller(appURL: f.installed)
        #expect(installer.installBlocker() == nil)
        var checked: URL?
        let staged = try installer.stage(zip: f.zip, expected: f.item, build: 23, bundleID: "io.example.BonView") { checked = $0 }
        #expect(checked == staged)
        #expect(Self.marker(staged) == "new")
        #expect(Self.marker(f.installed) == "old")

        try installer.installStaged(staged, relaunchAfterExitOf: nil)
        #expect(Self.marker(f.installed) == "new")
        #expect(!FileManager.default.fileExists(atPath: staged.deletingLastPathComponent().path))
    }

    @Test func rejectsBadDownloads() throws {
        let f = try Self.fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let installer = UpdateInstaller(appURL: f.installed)
        var bad = f.item
        bad.sha256 = String(repeating: "0", count: 64)
        #expect(throws: UpdateInstaller.InstallError.self) {
            _ = try installer.stage(zip: f.zip, expected: bad, build: 23, bundleID: "io.example.BonView") { _ in }
        }
        // Not the build the manifest announced, or another app.
        #expect(throws: UpdateInstaller.InstallError.self) {
            _ = try installer.stage(zip: f.zip, expected: f.item, build: 24, bundleID: "io.example.BonView") { _ in }
        }
        #expect(throws: UpdateInstaller.InstallError.self) {
            _ = try installer.stage(zip: f.zip, expected: f.item, build: 23, bundleID: "io.example.Other") { _ in }
        }
        // The real signature check refuses an unsigned app.
        #expect(throws: UpdateInstaller.InstallError.self) {
            _ = try installer.stage(zip: f.zip, expected: f.item, build: 23, bundleID: "io.example.BonView") {
                try CodeSignature.verifyUpdate(appAt: $0, bundleID: "io.example.BonView", team: "ABCDE12345")
            }
        }
        #expect(CodeSignature.developerIDTeam(ofAppAt: f.installed) == nil)
        #expect(Self.marker(f.installed) == "old")
    }

    @Test func swapsBundles() throws {
        let root = try Self.tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let a = root.appendingPathComponent("A/BonView.app"), b = root.appendingPathComponent("B/BonView.app")
        try Self.makeApp(at: a, build: 1, marker: "a")
        try Self.makeApp(at: b, build: 2, marker: "b")
        try UpdateInstaller.swap(installed: a, staged: b)
        #expect(Self.marker(a) == "b")
        #expect(Self.marker(b) == "a")
    }

    @Test func reportsWhyItCannotInstall() throws {
        #expect({
            if case .translocated = UpdateInstaller(appURL: URL(fileURLWithPath: "/private/var/folders/x/AppTranslocation/1234/d/BonView.app")).installBlocker() { return true }
            return false
        }())
        let root = try Self.tempDir()
        let app = root.appendingPathComponent("BonView.app")
        try Self.makeApp(at: app, build: 1, marker: "a")
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: root.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
            try? FileManager.default.removeItem(at: root)
        }
        #expect({
            if case .notWritable = UpdateInstaller(appURL: app).installBlocker() { return true }
            return false
        }())
    }

    /// With BONVIEW_SIGNED_APP set to a Developer ID signed, notarized BonView.app (a release build),
    /// checks the signature code against it.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["BONVIEW_SIGNED_APP"] != nil))
    func verifiesAReleaseBuild() throws {
        let app = URL(fileURLWithPath: ProcessInfo.processInfo.environment["BONVIEW_SIGNED_APP"]!)
        let team = try #require(CodeSignature.developerIDTeam(ofAppAt: app))
        let id = try #require(Bundle(url: app)?.bundleIdentifier)
        try CodeSignature.verifyUpdate(appAt: app, bundleID: id, team: team)
        #expect(throws: (any Error).self) { try CodeSignature.verifyUpdate(appAt: app, bundleID: id, team: "ABCDE12345") }
        #expect(throws: (any Error).self) { try CodeSignature.verifyUpdate(appAt: app, bundleID: id + ".other", team: team) }
    }
}

@Suite struct UpdateManifestValidationTests {
    static func manifest(release: String = "https://github.com/example/bonview/releases/tag/v1",
                         download: String = "https://github.com/example/bonview/releases/download/v1/BonView.zip",
                         size: Int64 = 30 << 20, sha256: String = String(repeating: "ab", count: 32)) -> UpdateManifest {
        UpdateManifest(version: "1", build: 2, releaseURL: URL(string: release)!,
                       downloads: [.init(arch: "arm64", url: URL(string: download)!, sha256: sha256, size: size)])
    }

    @Test func acceptsHTTPSAndLoopbackHTTP() {
        #expect(Self.manifest().isValid)
        #expect(Self.manifest(download: "http://127.0.0.1:8000/BonView.zip").isValid)
        #expect(Self.manifest(release: "http://localhost/releases/v1").isValid)
    }

    @Test func refusesOtherSchemesHostsAndSizes() {
        #expect(!Self.manifest(release: "file:///Applications/Calculator.app").isValid)
        #expect(!Self.manifest(release: "x-other-app://open").isValid)
        #expect(!Self.manifest(download: "http://192.168.0.10/BonView.zip").isValid)
        #expect(!Self.manifest(download: "ftp://example.com/BonView.zip").isValid)
        #expect(!Self.manifest(size: 0).isValid)
        #expect(!Self.manifest(size: UpdateManifest.maxDownloadSize + 1).isValid)
        #expect(!Self.manifest(sha256: "00ff").isValid)
        #expect(!Self.manifest(sha256: String(repeating: "zz", count: 32)).isValid)
    }

    @Test func downloadRefusesAnItemOutsideTheLimits() async throws {
        let installer = UpdateInstaller(appURL: URL(fileURLWithPath: "/Applications/BonView.app"))
        let item = UpdateManifest.Download(arch: "arm64", url: URL(string: "file:///etc/hosts")!,
                                           sha256: String(repeating: "ab", count: 32), size: 10)
        await #expect(throws: UpdateInstaller.InstallError.self) { _ = try await installer.download(item) { _ in } }
    }
}
