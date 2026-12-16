import Foundation

/// What the newest release offers: `BonView-update.json`, attached to every GitHub release by
/// scripts/package_release.sh and fetched from `releases/latest/download/…` (the newest non-prerelease).
///
///     {
///       "version": "0.1.15", "build": 23, "minimumSystemVersion": "14.0",
///       "releaseURL": "https://github.com/<owner>/<repo>/releases/tag/v0.1.15",
///       "notesURL": "https://api.github.com/repos/<owner>/<repo>/releases/tags/v0.1.15",
///       "downloads": [{ "arch": "arm64", "url": "…/BonView-0.1.15-macOS-arm64.zip",
///                       "sha256": "…", "size": 12345678 }]
///     }
///
/// Releases are compared by `build` (CFBundleVersion), which only ever goes up, so a release
/// refreshed in place with a new build number is offered too.
public struct UpdateManifest: Codable, Equatable, Sendable {
    public struct Download: Codable, Equatable, Sendable {
        /// `uname -m` of the build: arm64 or x86_64.
        public var arch: String
        public var url: URL
        /// Lower-case hex SHA-256 of the zip.
        public var sha256: String
        public var size: Int64

        public init(arch: String, url: URL, sha256: String, size: Int64) {
            self.arch = arch
            self.url = url
            self.sha256 = sha256
            self.size = size
        }
    }

    public var version: String
    public var build: Int
    public var minimumSystemVersion: String?
    /// The release page, for the notes and a manual download.
    public var releaseURL: URL
    /// GitHub API URL of the release (its `body` holds the notes in Markdown).
    public var notesURL: URL?
    public var downloads: [Download]

    public init(version: String, build: Int, minimumSystemVersion: String? = nil, releaseURL: URL,
                notesURL: URL? = nil, downloads: [Download]) {
        self.version = version
        self.build = build
        self.minimumSystemVersion = minimumSystemVersion
        self.releaseURL = releaseURL
        self.notesURL = notesURL
        self.downloads = downloads
    }

    public func download(for arch: String = UpdateManifest.currentArch) -> Download? {
        downloads.first { $0.arch == arch }
    }

    /// Whether this macOS version meets `minimumSystemVersion` (missing or unparsable: yes).
    public func supportsSystem(_ v: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> Bool {
        guard let min = minimumSystemVersion else { return true }
        let p = min.split(separator: ".").map { Int($0) ?? 0 }
        let need = OperatingSystemVersion(majorVersion: p.first ?? 0, minorVersion: p.count > 1 ? p[1] : 0,
                                          patchVersion: p.count > 2 ? p[2] : 0)
        return (v.majorVersion, v.minorVersion, v.patchVersion) >= (need.majorVersion, need.minorVersion, need.patchVersion)
    }

    /// Largest download accepted: the app zip is about 30 MB.
    public static let maxDownloadSize: Int64 = 512 << 20

    /// Whether the manifest can be acted on: every URL https (http only to this Mac, for testing
    /// with a local server), downloads of a sane size with a SHA-256. The release page is opened in
    /// the browser and the zip is downloaded, so another scheme (`file:`, an app's own) is refused.
    public var isValid: Bool {
        guard Self.isAllowed(releaseURL), notesURL.map(Self.isAllowed) ?? true else { return false }
        return downloads.allSatisfy { d in
            Self.isAllowed(d.url) && d.size > 0 && d.size <= Self.maxDownloadSize
                && d.sha256.count == 64 && d.sha256.allSatisfy(\.isHexDigit)
        }
    }

    static func isAllowed(_ url: URL) -> Bool {
        switch url.scheme?.lowercased() {
        case "https": return url.host?.isEmpty == false
        case "http": return ["localhost", "127.0.0.1", "::1"].contains(url.host?.lowercased() ?? "")
        default: return false
        }
    }

    public static var currentArch: String {
        #if arch(arm64)
        "arm64"
        #else
        "x86_64"
        #endif
    }
}

/// The running app's version (Info.plist).
public struct AppVersion: Equatable, Sendable {
    public var version: String
    public var build: Int

    public init(version: String, build: Int) {
        self.version = version
        self.build = build
    }

    public init(bundle: Bundle) {
        version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        build = Int(bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0
    }

    public func isOlder(than manifest: UpdateManifest) -> Bool { build < manifest.build }

    /// "0.1.15 (23)"
    public var label: String { "\(version) (\(build))" }
}

public enum UpdateCheckError: LocalizedError {
    case http(Int)
    case invalidManifest

    public var errorDescription: String? {
        switch self {
        case .http(let code): "更新情報を取得できませんでした (HTTP \(code))"
        case .invalidManifest: "更新情報の形式が正しくありません"
        }
    }
}

public enum UpdateCheck {
    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 30
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c)
    }()

    public static func fetchManifest(from url: URL) async throws -> UpdateManifest {
        let (data, response) = try await session.data(from: url)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 { throw UpdateCheckError.http(http.statusCode) }
        guard data.count <= 1 << 20, let manifest = try? JSONDecoder().decode(UpdateManifest.self, from: data),
              manifest.isValid else {
            throw UpdateCheckError.invalidManifest
        }
        return manifest
    }

    /// The release notes (Markdown) from the GitHub API, or nil.
    public static func fetchNotes(from url: URL) async -> String? {
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 1 << 20,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return object["body"] as? String
    }
}

public enum ReleaseNotes {
    /// A piece of the notes: styled text, or a table (GitHub-flavoured Markdown pipe table).
    public enum Block: Equatable, Sendable {
        case text(AttributedString)
        /// `header` and every row have the same number of cells.
        case table(header: [AttributedString], rows: [[AttributedString]])
    }

    /// GitHub release Markdown as blocks of styled text and tables. In text, headings become bold
    /// lines, list markers become bullets and inline Markdown (bold, code, links) is kept; table cells
    /// keep inline Markdown too. Other block syntax stays plain text.
    public static func blocks(_ markdown: String) -> [Block] {
        let lines = markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var blocks: [Block] = []
        var text: [String] = []
        func flushText() {
            // Blank lines around a table are spacing in the view, not empty lines of text.
            while text.first?.trimmingCharacters(in: .whitespaces).isEmpty == true { text.removeFirst() }
            while text.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { text.removeLast() }
            if !text.isEmpty { blocks.append(.text(attributedText(text))) }
            text = []
        }
        var i = 0
        while i < lines.count {
            if i + 1 < lines.count, lines[i].contains("|"), let alignments = delimiterRow(lines[i + 1]) {
                let header = cells(lines[i])
                if header.count == alignments {
                    flushText()
                    var rows: [[AttributedString]] = []
                    i += 2
                    while i < lines.count, lines[i].contains("|"),
                          !lines[i].trimmingCharacters(in: .whitespaces).isEmpty {
                        var row = cells(lines[i])
                        row = Array(row.prefix(header.count)) + Array(repeating: "", count: max(0, header.count - row.count))
                        rows.append(row.map(inline))
                        i += 1
                    }
                    blocks.append(.table(header: header.map(inline), rows: rows))
                    continue
                }
            }
            text.append(lines[i])
            i += 1
        }
        flushText()
        return blocks
    }

    private static let inlineOptions = AttributedString.MarkdownParsingOptions(
        interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible)

    private static func inline(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: inlineOptions)) ?? AttributedString(text)
    }

    private static func attributedText(_ lines: [String]) -> AttributedString {
        var result = AttributedString()
        for (i, raw) in lines.enumerated() {
            var line = raw
            var heading = false
            if let r = line.range(of: #"^#{1,6}\s+"#, options: .regularExpression) {
                line.removeSubrange(r)
                heading = true
            } else if let r = line.range(of: #"^(\s*)[-*]\s+"#, options: .regularExpression) {
                let indent = line[r].prefix { $0 == " " }
                line.replaceSubrange(r, with: indent + "• ")
            }
            var part = inline(line)
            if heading { part.inlinePresentationIntent = .stronglyEmphasized }
            result += part
            if i < lines.count - 1 { result += AttributedString("\n") }
        }
        return result
    }

    /// The number of columns if `line` is a table's delimiter row (`|---|:--:|`), else nil.
    private static func delimiterRow(_ line: String) -> Int? {
        guard line.contains("-") else { return nil }
        let parts = cells(line)
        guard !parts.isEmpty, parts.allSatisfy({ $0.range(of: #"^:?-+:?$"#, options: .regularExpression) != nil }),
              parts.count > 1 || line.contains("|") else { return nil }
        return parts.count
    }

    /// A table row's cells, trimmed: outer pipes are optional, `\|` is a literal pipe.
    private static func cells(_ line: String) -> [String] {
        var row = line.trimmingCharacters(in: .whitespaces)
        if row.hasPrefix("|") { row.removeFirst() }
        if row.hasSuffix("|"), !row.hasSuffix("\\|") { row.removeLast() }
        var cells: [String] = []
        var cell = ""
        var escaped = false
        for c in row {
            if escaped {
                cell.append(c == "|" ? "|" : "\\\(c)")
                escaped = false
            } else if c == "\\" {
                escaped = true
            } else if c == "|" {
                cells.append(cell)
                cell = ""
            } else {
                cell.append(c)
            }
        }
        if escaped { cell.append("\\") }
        cells.append(cell)
        return cells.map { $0.trimmingCharacters(in: .whitespaces) }
    }
}
