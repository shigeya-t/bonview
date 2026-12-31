import MediaCore
import SwiftUI

// Controls for a recorded file, shared by the macOS and iOS apps.

/// Seconds the skip buttons (and ← / →) move by.
enum FileSkip {
    static let back = 10.0, forward = 30.0
}

/// Stop, 早戻し, back 10 s, play / pause, forward 30 s, 早送り and the seek bar, while a file is open.
struct FileControlBar: View {
    @Environment(AppModel.self) private var model
    /// Called whenever something here is used (keeps the full-screen controls up).
    var onInteraction: () -> Void = {}

    var body: some View {
        if let p = model.fileProgress {
            #if os(iOS)
            VStack(spacing: 0) {
                FileSeekBar(progress: p, onInteraction: onInteraction)
                HStack(spacing: 4) { buttons(p) }
            }
            .padding(.horizontal, 12)
            .padding(.top, 4)
            #else
            HStack(spacing: 6) {
                buttons(p)
                FileSeekBar(progress: p, onInteraction: onInteraction).padding(.leading, 6)
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(.bar)
            #endif
        }
    }

    @ViewBuilder private func buttons(_ p: TSFileProgress) -> some View {
        button("停止", "stop.fill") { model.disconnect() }
        Group {
            button("早戻し", "backward.fill", key: "⇧←", active: p.scanSpeed < 0) { model.scanFile(forward: false) }
            button("10秒戻る", "gobackward.10", key: "←") { model.skipFile(by: -FileSkip.back) }
        }
        .disabled(!p.canSeek)
        let resumes = p.isPaused || p.scanSpeed != 0
        button(resumes ? "再生" : "一時停止", resumes ? "play.fill" : "pause.fill", key: "スペース") { model.toggleFilePause() }
        Group {
            button("30秒進む", "goforward.30", key: "→") { model.skipFile(by: FileSkip.forward) }
            button("早送り", "forward.fill", key: "⇧→", active: p.scanSpeed > 0) { model.scanFile(forward: true) }
        }
        .disabled(!p.canSeek)
    }

    private func button(_ label: String, _ symbol: String, key: String? = nil, active: Bool = false,
                        action: @escaping () -> Void) -> some View {
        Button {
            action()
            onInteraction()
        } label: {
            Label(label, systemImage: symbol)
                .labelStyle(.iconOnly)
                #if os(iOS)
                .font(.title3)
                .frame(width: 44, height: 40)
                #else
                .frame(width: 24, height: 24)
                #endif
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .foregroundStyle(active ? AnyShapeStyle(.orange) : AnyShapeStyle(.tint))
        #if os(macOS)
        .help(key.map { "\(label) (\($0))" } ?? label)
        #endif
    }
}

/// Position, the bar to drag (the picture follows) and the duration.
private struct FileSeekBar: View {
    @Environment(AppModel.self) private var model
    let progress: TSFileProgress
    let onInteraction: () -> Void
    /// Where the bar is held; nil when it isn't.
    @State private var dragged: Double?
    @State private var isDragging = false

    var body: some View {
        let duration = progress.duration ?? 0
        let position = dragged ?? progress.position
        HStack(spacing: 8) {
            Text(Self.text(position)).monospacedDigit()
            Slider(value: Binding(get: { min(position, max(duration, 1)) }, set: { move(to: $0) }), in: 0...max(duration, 1)) {
                Text("再生位置")
            } onEditingChanged: { editing in
                isDragging = editing
                if !editing, let t = dragged {
                    dragged = nil
                    model.seekFile(to: t)
                }
                onInteraction()
            }
            .labelsHidden()
            .disabled(!progress.canSeek)
            .accessibilityValue(Self.text(position))
            Text(progress.duration.map(Self.text) ?? "--:--").monospacedDigit().foregroundStyle(.secondary)
        }
        .font(.caption)
    }

    private func move(to t: Double) {
        if isDragging {
            dragged = t
            model.seekFile(to: t, scrubbing: true)
        } else {
            model.seekFile(to: t) // set without a drag (accessibility)
        }
        onInteraction()
    }

    /// "1:02:03" or "2:03".
    static func text(_ seconds: Double) -> String {
        let s = Int(max(seconds, 0))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// The speed of 早送り / 早戻し in the corner of the picture.
struct FileScanBadge: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let speed = model.fileProgress?.scanSpeed, speed != 0 {
            Label("×\(abs(speed))", systemImage: speed > 0 ? "forward.fill" : "backward.fill")
                .font(.headline.monospacedDigit())
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
                .foregroundStyle(.white)
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .allowsHitTesting(false)
                .accessibilityLabel(speed > 0 ? "\(speed)倍速で早送り中" : "\(-speed)倍速で早戻し中")
        }
    }
}
