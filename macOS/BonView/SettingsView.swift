import AppKit
import BonDriver
import ChannelScan
import MediaCore
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    var body: some View {
        TabView {
            ServerSettings().tabItem { Label("BonDriver", systemImage: "antenna.radiowaves.left.and.right") }
            PlaybackSettings().tabItem { Label("再生", systemImage: "play.rectangle") }
            UpdateSettings().tabItem { Label("アップデート", systemImage: "arrow.down.circle") }
        }
        .frame(width: 620, height: 440)
    }
}

private struct PlaybackSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Form {
            Toggle("H.264 / HEVC をハードウェアデコードする (VideoToolbox)", isOn: $model.hardwareDecoding)
            Picker("インターレース解除 (bwdif)", selection: $model.deinterlace) {
                Text("オフ").tag(DeinterlaceMode.off)
                Text("29.97p (CPU 負荷 小)").tag(DeinterlaceMode.frameRate)
                Text("59.94p (なめらか)").tag(DeinterlaceMode.fieldRate)
            }
            Section("スクリーンショット") {
                LabeledContent("保存先") {
                    HStack {
                        Text(model.screenshotFolder.path(percentEncoded: false))
                            .lineLimit(1).truncationMode(.middle)
                            .foregroundStyle(.secondary)
                            .help(model.screenshotFolder.path(percentEncoded: false))
                        Button("変更…") { chooseFolder() }
                    }
                }
                Picker("形式", selection: $model.screenshotFormat) {
                    Text("PNG").tag(FrameSnapshot.Format.png)
                    Text("JPEG").tag(FrameSnapshot.Format.jpeg)
                }
                Toggle("表示中の字幕を含める", isOn: $model.screenshotIncludesCaptions)
            }
            CloudSyncSection()
            Section("番組表") {
                Toggle("接続中に番組表を自動で取得する (6時間ごと)", isOn: $model.epgAutoGrab)
                Text("BonDriver サーバーに別の接続を開き、チャンネルを切り替えながら取得します。視聴には影響しませんが、空きチューナーが1つ必要です。")
                    .font(.caption).foregroundStyle(.secondary)
                EPGUpdateAgentSettings()
                Button("番組表のデータを消去") { model.clearEPG() }
                    .disabled(model.currentProfile == nil)
            }
        }
        .formStyle(.grouped)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = model.screenshotFolder
        panel.prompt = "選択"
        if panel.runModal() == .OK, let url = panel.url { model.screenshotFolder = url }
    }
}

private struct ServerSettings: View {
    @Environment(AppModel.self) private var model
    @State private var selection: UUID?
    @State private var importing = false
    @State private var importError: String?
    @State private var pendingSettings: SettingsFile?

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                List(selection: $selection) {
                    ForEach(model.profiles) { p in Text(p.displayName).tag(p.id) }
                }
                Divider()
                HStack(spacing: 0) {
                    Button { add() } label: { Image(systemName: "plus") }.help("追加")
                    Button { remove() } label: { Image(systemName: "minus") }.help("削除").disabled(selection == nil)
                    Spacer()
                    Button("読み込み…") { importing = true }
                        .help("BonDriver_Proxy.ini / .conf、BonDriver_Tunnel の ini、BonView で書き出した設定を読み込む")
                    ExportSettingsButton(title: "書き出し…")
                        .help("サーバー（アドレスを含む）、チャンネルリスト、表示の設定を 1 つのファイルに保存する（番組表は含みません）。iPhone / iPad 版と Android 版でも読み込めます")
                        .padding(.leading, 8)
                }
                .buttonStyle(.borderless)
                .padding(6)
            }
            .frame(width: 210)
            Divider()
            if let profile = model.profiles.first(where: { $0.id == selection }) {
                ProfileEditor(profile: model.profileBinding(profile))
            } else {
                Text("左のリストから選択するか、＋で追加してください")
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear { selection = selection ?? model.currentProfile?.id }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data, .plainText, .item]) { result in
            importConfig(result)
        }
        .alert("読み込めませんでした", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
            Button("OK") {}
        } message: { Text(importError ?? "") }
        .settingsImportConfirmation($pendingSettings)
    }

    private func add() {
        var p = ServerProfile.sample
        p.id = UUID()
        model.profiles.append(p)
        selection = p.id
    }

    private func remove() {
        model.profiles.removeAll { $0.id == selection }
        selection = model.profiles.first?.id
    }

    private func importConfig(_ result: Result<URL, Error>) {
        do {
            switch try ServerProfile.imported(from: try result.get()) {
            case .server(let p):
                model.profiles.append(p)
                selection = p.id
            case .settings(let file):
                pendingSettings = file
            }
        } catch {
            importError = String(describing: error)
        }
    }
}

/// On/off for the launch agent that updates the programme guide while BonView is not open.
private struct EPGUpdateAgentSettings: View {
    @State private var state = EPGUpdateAgent.state
    @State private var lastRun = SilentEPGUpdate.LastRun.load()
    @State private var progress = SilentEPGUpdate.Progress.load()
    @State private var error: String?

    var body: some View {
        Toggle("BonView を開いていないときも番組表を更新する", isOn: Binding(
            get: { state == .on || state == .needsApproval },
            set: { on in
                do {
                    try EPGUpdateAgent.setEnabled(on)
                    error = nil
                } catch {
                    self.error = "\(on ? "登録" : "解除")できませんでした: \(error.localizedDescription)"
                }
                refresh()
            }))
            .disabled(state == .unavailable)
            // The state changes outside the app (System Settings, an update run meanwhile).
            .onAppear { refresh() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
            // An update started before the app was opened may still be running: follow it.
            .task {
                while !Task.isCancelled {
                    let p = SilentEPGUpdate.Progress.load()
                    if p != progress {
                        if p == nil { refresh() }
                        progress = p
                    }
                    try? await Task.sleep(for: .seconds(2))
                }
            }
        Group {
            switch state {
            case .unavailable:
                Text("アプリとしてビルドした BonView.app でのみ使えます。")
            default:
                Text("1 時間ごと（とログイン時）に確認し、前回の取得から 6 時間以上たった BonDriver の番組表を、画面を表示せずに取得します。BonView の起動中は行いません。空きチューナーが1つ必要です。")
            }
        }
        .font(.caption).foregroundStyle(.secondary)
        if state == .needsApproval {
            HStack {
                Label("システム設定の「ログイン項目」で BonView のバックグラウンドでの実行を許可してください。", systemImage: "exclamationmark.triangle")
                    .font(.caption)
                Spacer()
                Button("ログイン項目を開く") { EPGUpdateAgent.openLoginItemsSettings() }
            }
        }
        if let error {
            Text(error).font(.caption).foregroundStyle(.red)
        }
        if let progress {
            VStack(alignment: .leading, spacing: 4) {
                LabeledContent("更新中") {
                    Text("\(progress.profile)\(progress.profileCount > 1 ? " (\(progress.profileIndex + 1)/\(progress.profileCount))" : "")")
                }
                ProgressView(value: Double(progress.channelIndex), total: Double(max(progress.channelCount, 1)))
                Text("\(progress.channelIndex)/\(progress.channelCount) チャンネル\(progress.channel.map { ": \($0)" } ?? "") (\(progress.started.formatted(date: .omitted, time: .shortened)) から)")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        if let lastRun {
            LabeledContent("前回の更新") {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(lastRun.date.formatted(date: .abbreviated, time: .shortened))
                    Text(lastRun.message)
                        .font(.caption)
                        .foregroundStyle(lastRun.succeeded ? Color.secondary : Color.red)
                        .multilineTextAlignment(.trailing)
                }
            }
        }
    }

    private func refresh() {
        state = EPGUpdateAgent.state
        lastRun = SilentEPGUpdate.LastRun.load()
        progress = SilentEPGUpdate.Progress.load()
    }
}
