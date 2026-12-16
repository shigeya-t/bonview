import AppKit
import AppUpdate
import Observation
import SwiftUI

/// Checks for a new release (`BonView-update.json` on GitHub Releases), downloads and checks it,
/// and replaces the app at quit (see `UpdateInstaller`). Only a Developer ID signed app installs
/// updates itself; other builds can check and open the release page.
///
/// UserDefaults (local, not synced): `autoCheckForUpdates` (default on), `updateLastCheck`,
/// `updateSkippedBuild`; `updateManifestURL` overrides the manifest URL from Info.plist
/// (`BonViewUpdateManifestURL`) for testing.
@MainActor @Observable
final class AppUpdater {
    static let shared = AppUpdater()

    enum Phase: Equatable {
        case idle
        case checking
        case upToDate
        case available
        case downloading(Double)
        /// Checked and extracted: the app is replaced when it quits.
        case readyToInstall
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var manifest: UpdateManifest?
    private(set) var notes: [ReleaseNotes.Block]?
    private(set) var lastCheck: Date? = UserDefaults.standard.object(forKey: lastCheckKey) as? Date
    let current = AppVersion(bundle: .main)
    /// The running app's Developer ID team; nil when this build can't install updates.
    let team = CodeSignature.runningDeveloperIDTeam()

    var autoCheck: Bool {
        didSet { UserDefaults.standard.set(autoCheck, forKey: Self.autoCheckKey) }
    }

    private static let autoCheckKey = "autoCheckForUpdates"
    private static let lastCheckKey = "updateLastCheck"
    private static let skippedKey = "updateSkippedBuild"
    private static let checkInterval: TimeInterval = 24 * 3600

    private var window: NSWindow?
    private var timer: Timer?
    private var work: Task<Void, Never>?
    private var staged: URL?
    private var terminateObserver: NSObjectProtocol?

    private init() {
        autoCheck = UserDefaults.standard.object(forKey: Self.autoCheckKey) as? Bool ?? true
    }

    var manifestURL: URL? {
        let override = UserDefaults.standard.string(forKey: "updateManifestURL")
        let string = override ?? Bundle.main.object(forInfoDictionaryKey: "BonViewUpdateManifestURL") as? String
        return string.flatMap(URL.init(string:))
    }

    var installer: UpdateInstaller { UpdateInstaller(appURL: Bundle.main.bundleURL) }

    /// Why this app can't install an update itself, or nil.
    var installBlocker: String? {
        guard team != nil else {
            return "このビルドは Developer ID で署名されていないため、自動ではアップデートできません。ダウンロードページから入れ替えてください。"
        }
        if let manifest {
            if !manifest.supportsSystem() {
                return "このバージョンには macOS \(manifest.minimumSystemVersion ?? "") 以降が必要です。"
            }
            if manifest.download() == nil { return UpdateInstaller.InstallError.noDownload.localizedDescription }
        }
        return installer.installBlocker()?.localizedDescription
    }

    /// Automatic checks: once a day (only for builds that can install updates), shortly after launch
    /// and then whenever the hourly timer finds the last check a day old.
    func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in
            Task { @MainActor in AppUpdater.shared.checkIfDue() }
        }
        Task {
            try? await Task.sleep(for: .seconds(20))
            checkIfDue()
        }
    }

    private func checkIfDue() {
        guard autoCheck, team != nil, manifestURL != nil, phase == .idle || phase == .upToDate || isFailed else { return }
        if let lastCheck, Date().timeIntervalSince(lastCheck) < Self.checkInterval { return }
        check(userInitiated: false)
    }

    private var isFailed: Bool {
        if case .failed = phase { return true }
        return false
    }

    /// "アップデートを確認…": always shows the window (result or error).
    func checkNow() {
        switch phase {
        case .checking, .downloading, .readyToInstall, .available:
            showWindow()
        default:
            check(userInitiated: true)
        }
    }

    private func check(userInitiated: Bool) {
        guard let url = manifestURL else { return }
        phase = .checking
        if userInitiated { showWindow() }
        work = Task {
            do {
                let m = try await UpdateCheck.fetchManifest(from: url)
                guard phase == .checking else { return }   // cancelled meanwhile
                lastCheck = Date()
                UserDefaults.standard.set(lastCheck, forKey: Self.lastCheckKey)
                let skipped = UserDefaults.standard.integer(forKey: Self.skippedKey)
                guard current.isOlder(than: m), userInitiated || m.build != skipped else {
                    manifest = nil
                    phase = userInitiated ? .upToDate : .idle
                    return
                }
                manifest = m
                notes = nil
                phase = .available
                showWindow()
                if let notesURL = m.notesURL, let text = await UpdateCheck.fetchNotes(from: notesURL), manifest == m {
                    notes = ReleaseNotes.blocks(text)
                }
            } catch {
                guard phase == .checking else { return }
                phase = userInitiated ? .failed(error.localizedDescription) : .idle
            }
        }
    }

    func skipThisVersion() {
        if let manifest { UserDefaults.standard.set(manifest.build, forKey: Self.skippedKey) }
        phase = .idle
        manifest = nil
        closeWindow()
    }

    func later() {
        if phase == .checking { work?.cancel() }
        if phase != .readyToInstall { phase = .idle }
        closeWindow()
    }

    func openReleasePage() {
        // Without a manifest: …/releases/latest/download/BonView-update.json → …/releases/latest
        let url = manifest?.releaseURL ?? manifestURL.map { $0.deletingLastPathComponent().deletingLastPathComponent() }
        if let url { NSWorkspace.shared.open(url) }
    }

    func cancelDownload() {
        work?.cancel()
    }

    /// Downloads and checks the update, then quits; the app is replaced at quit and reopened.
    func installAndRelaunch() {
        guard let manifest, let item = manifest.download(), let team, installBlocker == nil,
              let bundleID = Bundle.main.bundleIdentifier else { return }
        let installer = installer
        phase = .downloading(0)
        work = Task {
            do {
                let zip = try await installer.download(item) { p in
                    Task { @MainActor in
                        if case .downloading = AppUpdater.shared.phase { AppUpdater.shared.phase = .downloading(p) }
                    }
                }
                // Removed here, not in a defer: NSApp.terminate below does not return.
                let downloadFolder = zip.deletingLastPathComponent()
                let staged: URL
                do {
                    try Task.checkCancellation()
                    staged = try await Task.detached {
                        try installer.stage(zip: zip, expected: item, build: manifest.build, bundleID: bundleID) {
                            try CodeSignature.verifyUpdate(appAt: $0, bundleID: bundleID, team: team)
                        }
                    }.value
                    try? FileManager.default.removeItem(at: downloadFolder)
                } catch {
                    try? FileManager.default.removeItem(at: downloadFolder)
                    throw error
                }
                if Task.isCancelled {
                    UpdateInstaller.discard(staged: staged)
                    throw CancellationError()
                }
                self.staged = staged
                phase = .readyToInstall
                installAtTermination()
                NSApp.terminate(nil)
            } catch is CancellationError {
                phase = .available
            } catch {
                phase = .failed(error.localizedDescription)
            }
        }
    }

    /// Registered only now, so it runs after the app's own willTerminate handlers (guide saving).
    private func installAtTermination() {
        guard terminateObserver == nil else { return }
        terminateObserver = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification,
                                                                   object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { AppUpdater.shared.installStagedUpdate() }
        }
    }

    private func installStagedUpdate() {
        guard let staged else { return }
        self.staged = nil
        do {
            try installer.installStaged(staged, relaunchAfterExitOf: getpid())
        } catch {
            UpdateInstaller.discard(staged: staged)
            let alert = NSAlert()
            alert.messageText = "アップデートをインストールできませんでした"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }

    // MARK: Window

    func showWindow() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 200),
                             styleMask: [.titled, .closable], backing: .buffered, defer: false)
            w.title = "ソフトウェア・アップデート"
            w.isReleasedWhenClosed = false
            w.contentViewController = NSHostingController(rootView: UpdateView().environment(self))
            w.center()
            window = w
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func closeWindow() {
        window?.close()
    }
}

/// The software update window.
struct UpdateView: View {
    @Environment(AppUpdater.self) private var updater

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().frame(width: 64, height: 64)
            VStack(alignment: .leading, spacing: 10) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(20)
        .frame(width: 640)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var content: some View {
        switch updater.phase {
        case .idle, .checking:
            Text("アップデートを確認しています…").font(.headline)
            ProgressView().progressViewStyle(.linear)
            buttons { Button("キャンセル") { updater.later() }.keyboardShortcut(.cancelAction) }
        case .upToDate:
            Text("BonView は最新です").font(.headline)
            Text("バージョン \(updater.current.label) が最新のバージョンです。").foregroundStyle(.secondary)
            buttons { Button("OK") { updater.later() }.keyboardShortcut(.defaultAction) }
        case .failed(let message):
            Text("アップデートを確認できませんでした").font(.headline)
            Text(message).foregroundStyle(.secondary).textSelection(.enabled)
            buttons {
                Button("ダウンロードページを開く") { updater.openReleasePage() }
                Button("OK") { updater.later() }.keyboardShortcut(.defaultAction)
            }
        case .available, .downloading, .readyToInstall:
            available
        }
    }

    @ViewBuilder private var available: some View {
        let m = updater.manifest
        Text("新しいバージョンの BonView があります").font(.headline)
        Text("BonView \(m.map { "\($0.version) (\($0.build))" } ?? "") が公開されています（現在は \(updater.current.label)）。")
            .foregroundStyle(.secondary)
        Group {
            if let notes = updater.notes {
                ScrollView {
                    ReleaseNotesView(blocks: notes).padding(8)
                }
            } else {
                Text("リリースノートは「リリースのページ」で読めます。")
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(height: 220)
        .background(Color(nsColor: .textBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(nsColor: .separatorColor)))
        if let blocker = updater.installBlocker {
            Label(blocker, systemImage: "exclamationmark.triangle").font(.callout)
        }
        switch updater.phase {
        case .downloading(let p):
            ProgressView(value: p) { Text("ダウンロードしています…").font(.callout) }
            buttons { Button("キャンセル") { updater.cancelDownload() }.keyboardShortcut(.cancelAction) }
        case .readyToInstall:
            ProgressView { Text("インストールして再起動しています…").font(.callout) }.progressViewStyle(.linear)
        default:
            HStack {
                Button("このバージョンをスキップ") { updater.skipThisVersion() }
                Spacer()
                // Both open the release page: one button when the update can't be installed here.
                if updater.installBlocker == nil {
                    Button("リリースのページ") { updater.openReleasePage() }
                    Button("あとで") { updater.later() }.keyboardShortcut(.cancelAction)
                    Button("インストールして再起動") { updater.installAndRelaunch() }.keyboardShortcut(.defaultAction)
                } else {
                    Button("あとで") { updater.later() }.keyboardShortcut(.cancelAction)
                    Button("ダウンロードページを開く") { updater.openReleasePage() }.keyboardShortcut(.defaultAction)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 4)
        }
    }

    private func buttons(@ViewBuilder _ content: () -> some View) -> some View {
        HStack { Spacer(); content() }.padding(.top, 4)
    }
}

/// Settings tab.
struct UpdateSettings: View {
    @Environment(AppUpdater.self) private var updater

    var body: some View {
        Form {
            LabeledContent("現在のバージョン", value: updater.current.label)
            Toggle("アップデートを自動的に確認する (1日1回)", isOn: Binding(
                get: { updater.autoCheck && updater.team != nil }, set: { updater.autoCheck = $0 }))
                .disabled(updater.team == nil)
            Text(updater.team == nil
                 ? "このビルドは Developer ID で署名されていないため、自動では確認・インストールしません。「今すぐ確認」で新しいバージョンがあるか調べられます。"
                 : "新しいバージョンがあれば知らせます。インストールすると BonView を終了して入れ替え、開き直します。確認のときに GitHub に接続します。")
                .font(.caption).foregroundStyle(.secondary)
            LabeledContent("前回の確認") {
                HStack {
                    Text(updater.lastCheck?.formatted(date: .abbreviated, time: .shortened) ?? "なし")
                    Button("今すぐ確認") { updater.checkNow() }
                        .disabled(updater.phase == .checking || updater.manifestURL == nil)
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// Release notes: styled text and tables.
private struct ReleaseNotesView: View {
    let blocks: [ReleaseNotes.Block]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(blocks.indices, id: \.self) { i in
                switch blocks[i] {
                case .text(let text):
                    Text(text)
                case .table(let header, let rows):
                    table(header: header, rows: rows)
                }
            }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func table(header: [AttributedString], rows: [[AttributedString]]) -> some View {
        Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 6) {
            GridRow {
                ForEach(header.indices, id: \.self) { Text(header[$0]).bold() }
            }
            Divider()
            ForEach(rows.indices, id: \.self) { r in
                GridRow {
                    ForEach(rows[r].indices, id: \.self) { Text(rows[r][$0]) }
                }
                if r < rows.count - 1 { Divider().opacity(0.5) }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}
