import CryptoKit
import Foundation

/// Downloads, checks and installs an update of the app bundle at `appURL`:
///
/// 1. `download` fetches the release zip (with progress) into a temporary folder.
/// 2. `stage` checks its SHA-256, extracts it with ditto into a folder on the app's volume and
///    checks the extracted app (bundle ID, build number, Developer ID of the same team, notarized).
/// 3. At quit (`installStaged`), the staged and the installed bundle are swapped with one atomic
///    rename; the old app is deleted and a small shell waits for this process to exit and opens the
///    new one. The app swaps its own bundle (rather than a helper after exit) so macOS's App
///    Management protection sees an app of the same team updating itself.
public struct UpdateInstaller: Sendable {
    public enum InstallError: LocalizedError {
        case translocated
        case notWritable(String)
        case noDownload
        case download(String)
        case tooLarge
        case checksumMismatch
        case extract(String)
        case noApp
        case wrongApp(String)
        case swap(String)

        public var errorDescription: String? {
            switch self {
            case .translocated:
                "BonView を「アプリケーション」フォルダに移してから開き直すと、アップデートできるようになります。"
            case .notWritable(let path):
                "\(path) に書き込めないため、自動ではアップデートできません。ダウンロードページから入れ替えてください。"
            case .noDownload: "この Mac 用のファイルがこのリリースにはありません。"
            case .download(let detail): "ダウンロードできませんでした: \(detail)"
            case .tooLarge: "ダウンロードしたファイルが更新情報にある大きさを超えています。"
            case .checksumMismatch: "ダウンロードしたファイルが壊れています（チェックサムが一致しません）。"
            case .extract(let detail): "展開できませんでした: \(detail)"
            case .noApp: "ダウンロードしたファイルにアプリが入っていません。"
            case .wrongApp(let detail): "ダウンロードしたアプリを確認できませんでした: \(detail)"
            case .swap(let detail): "アプリを入れ替えられませんでした: \(detail)"
            }
        }
    }

    /// The installed bundle (normally `Bundle.main.bundleURL`).
    public var appURL: URL

    public init(appURL: URL) {
        self.appURL = appURL.standardizedFileURL
    }

    /// Why the bundle can't be replaced in place, or nil when it can: renaming it needs write
    /// access to its folder and (to move it to another folder) to the bundle itself.
    public func installBlocker() -> InstallError? {
        if appURL.path.contains("/AppTranslocation/") { return .translocated }
        let fm = FileManager.default
        let parent = appURL.deletingLastPathComponent()
        if !fm.isWritableFile(atPath: parent.path) { return .notWritable(parent.path) }
        if !fm.isWritableFile(atPath: appURL.path) { return .notWritable(appURL.path) }
        return nil
    }

    // MARK: Download

    /// Downloads the zip into a new temporary folder and returns its location.
    public func download(_ item: UpdateManifest.Download,
                         progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        // fetchManifest checks this too; the download is also stopped past `item.size`.
        guard UpdateManifest.isAllowed(item.url), item.size > 0, item.size <= UpdateManifest.maxDownloadSize else {
            throw InstallError.download("URL または大きさが正しくありません")
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("BonView-update-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // A fixed name: the URL's last component could be "..", "." or empty.
        let destination = dir.appendingPathComponent("update.zip")
        let downloader = Downloader(destination: destination, expectedSize: item.size, progress: progress)
        do {
            return try await downloader.run(item.url)
        } catch {
            try? FileManager.default.removeItem(at: dir)
            throw error
        }
    }

    // MARK: Stage

    /// Checks and extracts a downloaded zip. Returns the extracted app, in a folder on the same
    /// volume as `appURL` (removed again by `installStaged` or `discard`).
    public func stage(zip: URL, expected item: UpdateManifest.Download, build: Int, bundleID: String,
                      verifySignature: (URL) throws -> Void) throws -> URL {
        guard try Self.sha256(of: zip) == item.sha256.lowercased() else { throw InstallError.checksumMismatch }
        let dir: URL
        do {
            dir = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                              appropriateFor: appURL, create: true)
        } catch {
            throw InstallError.extract(error.localizedDescription)
        }
        do {
            try Self.run("/usr/bin/ditto", ["-x", "-k", zip.path, dir.path])
            let apps = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "app" }
            guard apps.count == 1, let app = apps.first else { throw InstallError.noApp }
            guard let info = Bundle(url: app)?.infoDictionary else { throw InstallError.noApp }
            guard info["CFBundleIdentifier"] as? String == bundleID else {
                throw InstallError.wrongApp("バンドル ID が \(info["CFBundleIdentifier"] as? String ?? "なし") です")
            }
            guard Int(info["CFBundleVersion"] as? String ?? "") == build else {
                throw InstallError.wrongApp("ビルド番号が \(info["CFBundleVersion"] as? String ?? "なし") です（\(build) のはず）")
            }
            do {
                try verifySignature(app)
            } catch {
                throw InstallError.wrongApp(error.localizedDescription)
            }
            return app
        } catch {
            try? FileManager.default.removeItem(at: dir)
            throw error
        }
    }

    /// Removes a staged app (and its folder) that will not be installed.
    public static func discard(staged: URL) {
        try? FileManager.default.removeItem(at: staged.deletingLastPathComponent())
    }

    // MARK: Install

    /// Puts the staged app in place of `appURL`, deletes the old one and, with `relaunchAfterExitOf`,
    /// opens the new app once that process has exited.
    public func installStaged(_ staged: URL, relaunchAfterExitOf pid: pid_t?) throws {
        try Self.swap(installed: appURL, staged: staged)
        // `staged` now holds the old app. The running process keeps its mapped code.
        Self.discard(staged: staged)
        if let pid { try Self.relaunch(appURL, afterExitOf: pid) }
    }

    /// Exchanges the two bundles atomically (APFS); elsewhere moves the installed one aside first and
    /// puts it back if the second rename fails. Afterwards `staged` holds the previously installed app.
    static func swap(installed: URL, staged: URL) throws {
        if renamex_np(staged.path, installed.path, UInt32(RENAME_SWAP)) == 0 { return }
        let swapError = errno
        guard swapError == ENOTSUP || swapError == EINVAL else {
            throw InstallError.swap(String(cString: strerror(swapError)))
        }
        let aside = staged.deletingLastPathComponent().appendingPathComponent("old-" + installed.lastPathComponent)
        guard rename(installed.path, aside.path) == 0 else { throw InstallError.swap(String(cString: strerror(errno))) }
        guard rename(staged.path, installed.path) == 0 else {
            let e = errno
            _ = rename(aside.path, installed.path)
            throw InstallError.swap(String(cString: strerror(e)))
        }
        guard rename(aside.path, staged.path) == 0 else { return }
    }

    /// Opens the app once `pid` has exited (a detached shell; the paths are arguments, not script text).
    static func relaunch(_ app: URL, afterExitOf pid: pid_t) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", #"while /bin/kill -0 "$1" 2>/dev/null; do /bin/sleep 0.2; done; exec /usr/bin/open "$2""#,
                       "sh", String(pid), app.path]
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
    }

    // MARK: Helpers

    static func sha256(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func run(_ tool: String, _ args: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        let err = Pipe()
        p.standardError = err
        p.standardOutput = FileHandle.nullDevice
        try p.run()
        let message = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            throw InstallError.extract(String(decoding: message, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }
}

/// One download with progress; delegate-based because the async URLSession API reports none.
private final class Downloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let destination: URL
    private let expectedSize: Int64
    private let progress: @Sendable (Double) -> Void
    private let lock = NSLock()
    private var continuation: CheckedContinuation<URL, Error>?
    private var task: URLSessionDownloadTask?
    private var tooLarge = false

    init(destination: URL, expectedSize: Int64, progress: @escaping @Sendable (Double) -> Void) {
        self.destination = destination
        self.expectedSize = expectedSize
        self.progress = progress
    }

    func run(_ url: URL) async throws -> URL {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 60
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<URL, Error>) in
                lock.lock()
                continuation = c
                let t = session.downloadTask(with: url)
                task = t
                lock.unlock()
                if Task.isCancelled { t.cancel() }
                t.resume()
            }
        } onCancel: {
            lock.lock()
            let t = task
            lock.unlock()
            t?.cancel()
        }
    }

    private func finish(_ result: Result<URL, Error>) {
        lock.lock()
        let c = continuation
        continuation = nil
        lock.unlock()
        c?.resume(with: result)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        // The SHA-256 is checked afterwards; this keeps a wrong or hostile server from filling the
        // disk first.
        if totalBytesWritten > expectedSize || totalBytesExpectedToWrite > expectedSize {
            lock.lock()
            tooLarge = true
            lock.unlock()
            downloadTask.cancel()
            return
        }
        let total = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : expectedSize
        if total > 0 { progress(min(1, Double(totalBytesWritten) / Double(total))) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let http = downloadTask.response as? HTTPURLResponse, http.statusCode != 200 {
            finish(.failure(UpdateInstaller.InstallError.download("HTTP \(http.statusCode)")))
            return
        }
        do {
            try FileManager.default.moveItem(at: location, to: destination)
            finish(.success(destination))
        } catch {
            finish(.failure(UpdateInstaller.InstallError.download(error.localizedDescription)))
        }
    }

    /// Redirects (GitHub sends downloads to its storage host) must stay on https.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(request.url.map(UpdateManifest.isAllowed) == true ? request : nil)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let tooLarge = tooLarge
        lock.unlock()
        if tooLarge {
            finish(.failure(UpdateInstaller.InstallError.tooLarge))
        } else if let error {
            if (error as? URLError)?.code == .cancelled {
                finish(.failure(CancellationError()))
            } else {
                finish(.failure(UpdateInstaller.InstallError.download(error.localizedDescription)))
            }
        }
    }
}
