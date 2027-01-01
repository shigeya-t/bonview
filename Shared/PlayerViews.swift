import ChannelScan
import MediaCore
import SwiftUI
import TSCore

// Views used by both the macOS and the iOS app. Keep AppKit / UIKit out of here.

// MARK: - Picture

/// Captions (when shown, in the chosen style) and superimpose (always: emergency and news flashes)
/// over a picture of `videoSize`. Also used for screenshots on macOS.
struct CaptionLayers: View {
    let caption: CaptionFrame
    let superimpose: CaptionFrame
    let showCaptions: Bool
    let style: CaptionStyle
    let videoSize: CGSize

    var body: some View {
        ZStack {
            if showCaptions {
                switch style {
                case .broadcast: CaptionPlaneView(frame: caption, videoSize: videoSize)
                case .simple: CaptionOverlay(lines: caption.lines, videoSize: videoSize)
                }
            }
            CaptionPlaneView(frame: superimpose, videoSize: videoSize)
        }
    }
}

extension CaptionLayers {
    /// The model's current captions over the picture.
    init(_ model: AppModel) {
        self.init(caption: model.captionFrame, superimpose: model.superimposeFrame, showCaptions: model.showCaptions,
                  style: model.captionStyle, videoSize: model.nativeVideoSize)
    }
}

/// Connection state over the picture: what to do when not connected, scan / tuning progress,
/// channel-lock and scrambled banners.
struct PlayerStateOverlay: View {
    @Environment(AppModel.self) private var model
    let openSettings: () -> Void
    /// Picks a recorded TS to play, offered wherever nothing plays (iOS; the Mac has its File menu).
    var openFile: (() -> Void)?

    var body: some View {
        switch model.state {
        case .idle where model.profiles.isEmpty:
            message("BonDriverProxy サーバーが未登録です", button: "設定を開く", action: openSettings)
        case .idle:
            message("切断されています", button: "接続") { model.connect() }
        case .connecting:
            ProgressView("接続中…").controlSize(.large).tint(.white).foregroundStyle(.white)
        case .failed(let msg):
            message(msg, button: "再接続") { model.connect() }
        case .connected where model.isScanning:
            ProgressView("チャンネルスキャン中…").controlSize(.large).tint(.white).foregroundStyle(.white)
        case .connected where model.channelLocked:
            banner("チャンネルがロックされています（他のクライアントが使用中）")
        case .connected where model.isScrambled:
            banner("スクランブルが解除されていません。サーバー側でB25デコードを有効にしてください。")
        case .connected where model.isTuning:
            ProgressView().controlSize(.large).tint(.white)
        default:
            EmptyView()
        }
    }

    private func message(_ text: String, button: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: 12) {
            Text(text).foregroundStyle(.white).multilineTextAlignment(.center).font(Self.font)
            #if os(iOS)
            // Side by side where they fit: the picture is not tall on an iPhone.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { buttons(button, action) }
                VStack(spacing: 8) { buttons(button, action) }
            }
            #else
            Button(button, action: action)
            #endif
        }
        .padding(24)
    }

    #if os(iOS)
    @ViewBuilder
    private func buttons(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(title, action: action).buttonStyle(.borderedProminent)
        if let openFile {
            Button("TSファイルを再生…", action: openFile).buttonStyle(.bordered).tint(.white)
        }
    }
    #endif

    private func banner(_ text: String) -> some View {
        VStack {
            Text(text)
                .font(Self.font)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 6))
                .foregroundStyle(.yellow)
                .padding(.top, 12)
            Spacer()
        }
        .padding(.horizontal)
    }

    #if os(iOS)
    private static let font = Font.callout
    #else
    private static let font = Font.body
    #endif
}

// MARK: - Panels

/// The programmes on air and next, with their descriptions.
struct ProgramInfoPanel: View {
    @Environment(AppModel.self) private var model
    var padding: CGFloat = 16

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if model.presentEvent == nil && model.followingEvent == nil {
                    Text("番組情報を取得していません").foregroundStyle(.secondary)
                }
                if let ev = model.presentEvent { event(ev, heading: "現在の番組") }
                if let ev = model.followingEvent { event(ev, heading: "次の番組") }
            }
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func event(_ ev: EventInfo, heading: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(heading).font(.caption).foregroundStyle(.secondary)
            if let s = ev.start {
                Text("\(EventFormat.day.string(from: s)) \(EventFormat.timeRange(ev))").font(.caption).monospacedDigit()
            }
            Text(ev.title).font(.headline).textSelection(.enabled)
            if !ev.text.isEmpty { Text(ev.text).font(.callout).textSelection(.enabled) }
            // Extended description (出演者, 番組内容…).
            ForEach(Array(ev.extended.enumerated()), id: \.offset) { _, item in
                VStack(alignment: .leading, spacing: 2) {
                    if !item.heading.isEmpty { Text(item.heading).font(.caption.weight(.semibold)).foregroundStyle(.secondary) }
                    Text(item.text).font(.callout).textSelection(.enabled)
                }
            }
        }
    }
}

/// Audio stream and dual-mono choices, when the programme has them (sections of a Form / List).
struct AudioSelectionSections: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        if let sel = model.selection, sel.audioStreams.count > 1 {
            Section("音声") {
                let labels = model.audioStreamLabels
                Picker("音声", selection: $model.audioIndex) {
                    ForEach(sel.audioStreams.indices, id: \.self) { i in
                        Text("\(labels.indices.contains(i) ? labels[i] : "音声\(i + 1)") (\(sel.audioStreams[i].codecName))").tag(i)
                    }
                }
                .pickerStyle(.inline).labelsHidden()
            }
        }
        if model.isDualMono {
            Section("二重音声") {
                Picker("二重音声", selection: $model.dualMono) {
                    ForEach([DualMonoMode.main, .sub, .both], id: \.self) { Text(model.dualMonoLabel($0)).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden()
            }
        }
    }
}

/// A service of the current channel; selecting it switches to it.
struct ServiceRow: View {
    @Environment(AppModel.self) private var model
    let service: ServiceInfo

    var body: some View {
        Button { model.selectService(service.serviceID) } label: {
            HStack {
                StationLogo(originalNetworkID: nil, serviceID: service.serviceID, height: 20, reserveSpace: true)
                VStack(alignment: .leading) {
                    Text(service.displayName)
                    Text(String(format: "SID %d%@", service.serviceID, service.isOneSeg ? " ・ワンセグ" : ""))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if service.serviceID == model.selection?.serviceID {
                    Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Channel scan

/// A physical channel found by the scan, with its viewable services.
struct ScannedChannelRow: View {
    let channel: ScannedChannel

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(channel.channelName).monospacedDigit()
                Text(channel.spaceName).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text(String(format: "TSID 0x%04X", channel.transportStreamID)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            Text(channel.services.filter(\.isViewable).map(\.displayName).joined(separator: "、"))
                .font(.callout)
        }
    }
}

extension AppModel {
    /// Tuning spaces a new scan selects: those never scanned before, or all on the first scan.
    var defaultScanSpaces: Set<UInt32> {
        let scanned = Set(scannedChannels.map(\.space))
        let fresh = spaces.map(\.index).filter { !scanned.contains($0) }
        return Set(fresh.isEmpty ? spaces.map(\.index) : fresh)
    }
}
