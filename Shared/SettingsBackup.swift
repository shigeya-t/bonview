import ChannelScan
import Foundation
import MediaCore
import SwiftUI
import UniformTypeIdentifiers

// Writing and reading the settings file shared with the Android app (`SettingsFile`).

extension ServerProfile {
    /// A server of a settings file; `old` is the one it replaces.
    init(_ p: SettingsFile.Profile, replacing old: ServerProfile?) {
        self.init(name: p.name, kind: p.kind == .proxy ? .proxy : .tunnel,
                  config: p.config(replacing: old?.config), tunnel: p.tunnel(replacing: old?.tunnel))
        id = p.id
    }

    var forSettingsFile: SettingsFile.Profile {
        SettingsFile.Profile(id: id, name: name, kind: kind == .proxy ? .proxy : .tunnel,
                             config: config, tunnel: tunnel, data: Preferences.settingsFileData(for: id))
    }
}

extension Preferences {
    /// One server's channel list and last channels.
    static func settingsFileData(for profile: UUID) -> SettingsFile.ProfileData {
        var d = SettingsFile.ProfileData()
        d.scan = scanResult(for: profile)
        d.channelOrder = channelOrder(for: profile)
        d.hiddenChannels = hiddenEntries(for: profile).sorted()
        d.knownChannels = knownEntries(for: profile).sorted()
        d.lastChannel = lastChannel(for: profile).map { "\($0.0)-\($0.1)" }
        d.lastServices = UserDefaults.standard.dictionary(forKey: "lastServices.\(profile)") as? [String: Int] ?? [:]
        return d
    }

    /// Replaces one server's channel list with one from a settings file.
    static func setSettingsFileData(_ d: SettingsFile.ProfileData, for profile: UUID) {
        setScanResult(d.scan, for: profile)
        setChannelOrder(d.channelOrder, for: profile)
        setHiddenEntries(Set(d.hiddenChannels), for: profile)
        setKnownEntries(Set(d.knownChannels), for: profile)
        set(d.lastChannel, forKey: "lastChannel.\(profile)")
        set(d.lastServices.isEmpty ? nil : d.lastServices, forKey: "lastServices.\(profile)")
    }
}

extension AppModel {
    /// Every server with its channel list, and the display settings.
    func exportSettings() -> SettingsFile {
        var p = SettingsFile.Preferences()
        p.showCaptions = showCaptions
        p.captionStyle = captionStyle.rawValue
        p.epgAutoGrab = epgAutoGrab
        p.deinterlaceMode = deinterlace.rawValue
        p.volume = volume
        p.hardwareDecoding = hardwareDecoding
        #if os(iOS)
        p.backgroundPlayback = Preferences.bool("backgroundPlayback", default: true)
        #else
        p.screenshotFormat = screenshotFormat.rawValue
        p.screenshotIncludesCaptions = screenshotIncludesCaptions
        #endif
        return SettingsFile(profiles: profiles.map(\.forSettingsFile), currentProfile: currentProfile?.id, preferences: p)
    }

    /// Adds the servers of a settings file (replacing those with the same ID, with their channel
    /// lists) and applies its display settings. Servers that are not in the file are kept.
    func importSettings(_ file: SettingsFile) {
        let current = currentProfile?.id
        let imported = Set(file.profiles.map(\.id))
        // Servers deleted here before are wanted again: the next iCloud merge must not drop them.
        Preferences.forgetDeletedProfiles(imported)
        var list = profiles
        for p in file.profiles {
            Preferences.setSettingsFileData(p.data, for: p.id)
            if let i = list.firstIndex(where: { $0.id == p.id }) {
                list[i] = ServerProfile(p, replacing: list[i])
            } else {
                list.append(ServerProfile(p, replacing: nil))
            }
        }
        profiles = list
        saveProfilesNow()
        apply(file.preferences)

        if let current {
            guard imported.contains(current) else { return }
            switch state {
            case .connecting, .connected, .failed: connect()  // with the new address and channel list
            case .idle, .playingFile: loadChannelList(for: current)
            }
        } else if let target = list.first(where: { $0.id == file.currentProfile }) ?? list.first {
            // The first servers: as at launch, start with the one last used.
            if case .playingFile = state {
                currentProfileID = target.id
                loadChannelList(for: target.id)
            } else {
                connect(target)
            }
        }
    }

    private func apply(_ p: SettingsFile.Preferences) {
        if let v = p.showCaptions, v != showCaptions { showCaptions = v }
        if let v = p.captionStyle.flatMap(CaptionStyle.init(rawValue:)), v != captionStyle { captionStyle = v }
        if let v = p.epgAutoGrab, v != epgAutoGrab { epgAutoGrab = v }
        if let v = p.deinterlaceMode.flatMap(DeinterlaceMode.init(rawValue:)), v != deinterlace { deinterlace = v }
        if let v = p.volume, v != volume { volume = v }
        if let v = p.hardwareDecoding, v != hardwareDecoding { hardwareDecoding = v }
        #if os(iOS)
        if let v = p.backgroundPlayback { Preferences.set(v, forKey: "backgroundPlayback") }
        #else
        if let v = p.screenshotFormat.flatMap(FrameSnapshot.Format.init(rawValue:)), v != screenshotFormat { screenshotFormat = v }
        if let v = p.screenshotIncludesCaptions, v != screenshotIncludesCaptions { screenshotIncludesCaptions = v }
        #endif
    }
}

// MARK: - Views

/// The settings file as the save panel / Files writes it.
private struct SettingsDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.json]
    let data: Data

    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

/// Writes the settings to a file the user picks.
struct ExportSettingsButton: View {
    let title: String
    @Environment(AppModel.self) private var model
    @State private var document: SettingsDocument?
    @State private var showExporter = false
    @State private var error: String?

    var body: some View {
        Button(title) {
            do {
                document = SettingsDocument(data: try model.exportSettings().encoded())
                showExporter = true
            } catch {
                self.error = error.localizedDescription
            }
        }
        .disabled(model.profiles.isEmpty)
        .fileExporter(isPresented: $showExporter, document: document, contentType: .json, defaultFilename: Self.fileName) { result in
            if case .failure(let e) = result { error = e.localizedDescription }
        }
        .alert("設定を書き出せません", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") {}
        } message: { Text(error ?? "") }
    }

    private static var fileName: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd"
        return "BonView設定_\(f.string(from: Date())).json"
    }
}

extension View {
    /// Asks before a settings file read by the importer replaces anything.
    func settingsImportConfirmation(_ pending: Binding<SettingsFile?>) -> some View {
        modifier(SettingsImportConfirmation(pending: pending))
    }
}

private struct SettingsImportConfirmation: ViewModifier {
    @Environment(AppModel.self) private var model
    @Binding var pending: SettingsFile?

    func body(content: Content) -> some View {
        content.alert("設定を読み込みますか？", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                      presenting: pending) { file in
            Button("読み込む") { model.importSettings(file) }
            Button("キャンセル", role: .cancel) {}
        } message: { file in
            Text(message(file))
        }
    }

    private func message(_ file: SettingsFile) -> String {
        let replaced = file.profiles.filter { p in model.profiles.contains { $0.id == p.id } }.count
        return "サーバー \(file.profiles.count) 件と、それぞれのチャンネルリスト、表示の設定を読み込みます。"
            + (replaced > 0 ? "\n今あるサーバーのうち同じもの \(replaced) 件は、ファイルの内容で置き換えられます。" : "")
    }
}
