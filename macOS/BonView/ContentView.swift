import AVFoundation
import BonDriver
import MediaCore
import SwiftUI
import TSCore

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ZStack {
                    VideoView(displayLayer: model.player.presenter.displayLayer,
                              onLayout: { [model] in model.videoHostDidLayout($0) })
                    CaptionLayers(model)
                    PlayerStateOverlay(openSettings: { openSettings() })
                    FileScanBadge()
                    noticeOverlay
                }
                .frame(minWidth: 320, minHeight: 180)
                if model.showPanel && !model.chromeHidden {
                    Divider()
                    SidePanel()
                        .frame(width: 280)
                }
            }
            if !model.chromeHidden {
                if model.isFileOpen {
                    Divider()
                    FileControlBar()
                }
                Divider()
                StatusBar()
            }
        }
        .background { if model.isFileOpen { FileShortcuts() } }
        .toolbar(model.chromeHidden ? .hidden : .automatic, for: .windowToolbar)
        .navigationTitle(model.channelTitle)
        .sheet(isPresented: $model.showScanSheet) {
            ChannelScanView().environment(model).interactiveDismissDisabled(model.isScanning)
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Picker("BonDriver", selection: Binding(
                    get: { model.currentProfile?.id },
                    set: { id in if let p = model.profiles.first(where: { $0.id == id }) { model.connect(p) } })) {
                    ForEach(model.profiles) { p in Text(p.displayName).tag(Optional(p.id)) }
                }
                .frame(minWidth: 180)
                .disabled(model.profiles.isEmpty)
            }
            ToolbarItemGroup {
                Button { model.stepChannel(-1) } label: { Label("前のチャンネル", systemImage: "chevron.up") }
                    .disabled(model.spaces.isEmpty)
                Button { model.stepChannel(1) } label: { Label("次のチャンネル", systemImage: "chevron.down") }
                    .disabled(model.spaces.isEmpty)
                Button { model.isMuted.toggle() } label: {
                    Label("消音", systemImage: model.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                }
                Slider(value: $model.volume, in: 0...1).frame(width: 90)
                    .padding(.trailing, 10)
                Menu {
                    ForEach(AppModel.videoScales, id: \.self) { scale in
                        Button {
                            model.setVideoScale(scale)
                        } label: {
                            if scale.percent == model.videoScalePercent {
                                Label(scale.label, systemImage: "checkmark")
                            } else {
                                Text(scale.label)
                            }
                        }
                        .disabled(model.isFullScreen)
                    }
                    Divider()
                    Button {
                        model.toggleFullScreen()
                    } label: {
                        if model.isFullScreen {
                            Label("全画面", systemImage: "checkmark")
                        } else {
                            Text("全画面")
                        }
                    }
                } label: {
                    Text(model.videoScaleText).monospacedDigit()
                }
                .help("画面サイズ")
                .fixedSize()
                Button { openWindow(id: "guide") } label: {
                    Label("番組表", systemImage: model.isGrabbingEPG ? "calendar.badge.clock" : "calendar")
                }
                .help(model.isGrabbingEPG ? "番組表 (取得中)" : "番組表 (⌘E)")
                Button { model.saveScreenshot() } label: { Label("スクリーンショット", systemImage: "camera") }
                    .help("スクリーンショットを保存 (⌘S)")
                Button { model.showPanel.toggle() } label: { Label("パネル", systemImage: "sidebar.right") }
            }
        }
    }

    @ViewBuilder private var noticeOverlay: some View {
        if let text = model.notice {
            VStack {
                Spacer()
                Text(text)
                    .lineLimit(1).truncationMode(.middle)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 6))
                    .foregroundStyle(.white)
                    .padding(12)
            }
            .allowsHitTesting(false)
            .transition(.opacity)
        }
    }
}

/// The keys for a recorded file. Not on the buttons of `FileControlBar`: those are gone while the
/// controls are hidden in full screen, and the first key pressed then has to work too.
private struct FileShortcuts: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            Button("再生 / 一時停止") { model.toggleFilePause() }.keyboardShortcut(.space, modifiers: [])
            Button("10秒戻る") { model.skipFile(by: -FileSkip.back) }.keyboardShortcut(.leftArrow, modifiers: [])
            Button("30秒進む") { model.skipFile(by: FileSkip.forward) }.keyboardShortcut(.rightArrow, modifiers: [])
            Button("早戻し") { model.scanFile(forward: false) }.keyboardShortcut(.leftArrow, modifiers: .shift)
            Button("早送り") { model.scanFile(forward: true) }.keyboardShortcut(.rightArrow, modifiers: .shift)
        }
        .opacity(0)
        .accessibilityHidden(true)
    }
}

// MARK: - Status bar

struct StatusBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 14) {
            Text(model.currentChannel?.name ?? "—").lineLimit(1)
            if let ev = model.presentEvent {
                Text("\(EventFormat.timeRange(ev))  \(ev.title)").lineLimit(1).truncationMode(.tail)
                    .layoutPriority(-1) // give way to the audio switches
            }
            Spacer(minLength: 8)
            if model.hasCaptions {
                Toggle("字幕", isOn: $model.showCaptions)
                    .toggleStyle(BadgeToggleStyle())
                    .fixedSize()
                    .help(model.showCaptions ? "字幕を隠す (⌥⌘C)" : "字幕を表示 (⌥⌘C)")
            }
            AudioSwitches()
            // The figures below change every second: each keeps the width of its widest usual
            // text, so the caption button and the audio switches to their left stay put.
            if case .connected = model.state {
                Label {
                    Text(model.signalText).monospacedDigit().stableWidth("88.88 dB")
                } icon: {
                    Image(systemName: "antenna.radiowaves.left.and.right")
                }
            }
            Text(String(format: "%.2f Mbps", model.status.bitrateMbps)).monospacedDigit()
                .stableWidth("88.88 Mbps")
            if model.status.errorPackets + model.status.continuityErrors > 0 {
                Text("D:\(model.status.continuityErrors) E:\(model.status.errorPackets)")
                    .foregroundStyle(.orange).monospacedDigit()
                    .stableWidth("D:888 E:8888")
            }
            if let t = model.broadcastTime {
                Text(t, format: .dateTime.hour().minute().second()).monospacedDigit()
                    .stableWidth("88:88:88")
            }
        }
        .font(.callout)
        .padding(.horizontal, 10)
        .frame(height: 24)
        .background(.bar)
    }
}

/// A small badge that works as an on/off button: filled with the accent colour when on, outline
/// and dimmed when off (the standard button style's two states are hard to tell apart in an
/// inactive window).
private struct BadgeToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 4)
        Button { configuration.isOn.toggle() } label: {
            configuration.label
                .font(.caption)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .foregroundStyle(configuration.isOn ? Color.white : Color.secondary)
                .background(configuration.isOn ? Color.accentColor : Color.clear, in: shape)
                .overlay(shape.strokeBorder(configuration.isOn ? Color.clear : Color.secondary))
                .contentShape(shape)
        }
        .buttonStyle(.plain)
    }
}

private extension View {
    /// At least as wide as `template` in the same font (wider only when the text outgrows it),
    /// right-aligned, so a changing figure doesn't move what sits to its left.
    func stableWidth(_ template: String) -> some View {
        ZStack(alignment: .trailing) {
            Text(template).monospacedDigit().hidden().accessibilityHidden(true)
            self
        }
    }
}

/// 音声切替 / 二重音声 switches, shown only when there is a choice. They live in the status bar
/// rather than the toolbar: NSToolbar does not re-lay out the following items when a SwiftUI
/// toolbar item appears mid-session, so they ended up overlapping.
struct AudioSwitches: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        if let sel = model.selection, sel.audioStreams.count > 1 {
            let labels = model.audioStreamLabels
            Picker("音声", selection: $model.audioIndex) {
                ForEach(labels.indices, id: \.self) { Text(labels[$0]).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .fixedSize()
            .help("音声切替: \(labels.indices.contains(model.audioIndex) ? labels[model.audioIndex] : "")")
        }
        if model.isDualMono {
            HStack(spacing: 4) {
                Text("二重音声").font(.caption).foregroundStyle(.secondary)
                Picker("二重音声", selection: $model.dualMono) {
                    ForEach([DualMonoMode.main, .sub, .both], id: \.self) { Text(model.dualMonoLabel($0, short: true)).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
            }
            .help("二重音声: \(model.dualMonoLabel(model.dualMono))")
        }
    }
}
