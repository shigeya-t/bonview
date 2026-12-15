import BonDriver
import ChannelScan
import SwiftUI

/// Sheet for the channel scan.
struct ChannelScanView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<UInt32> = []
    @State private var confirmClear = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("チャンネルスキャン").font(.title3.bold())
            if let scan = model.scan {
                progress(scan)
            } else {
                setup
            }
        }
        .padding(20)
        .frame(width: 460, height: 420)
        .onAppear {
            if model.scan?.finished == true { model.scan = nil }
            selected = model.defaultScanSpaces
        }
    }

    private var setup: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("選択したチューニング空間のチャンネルを順に選局し、放送されている局を探します。視聴は一時停止します。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            List(model.spaces) { space in
                Toggle(isOn: Binding(get: { selected.contains(space.index) },
                                     set: { if $0 { selected.insert(space.index) } else { selected.remove(space.index) } })) {
                    HStack {
                        Text(space.name)
                        Spacer()
                        Text("\(space.channels.count) ch").foregroundStyle(.secondary).monospacedDigit()
                        let n = model.scannedChannels.filter { $0.space == space.index }.count
                        if n > 0 { Text("前回 \(n) 件").font(.caption).foregroundStyle(.secondary) }
                    }
                }
            }
            .listStyle(.bordered)
            HStack {
                if !model.scannedChannels.isEmpty {
                    Button("スキャン結果を消去", role: .destructive) { confirmClear = true }
                        .confirmationDialog("スキャン結果を消去しますか？", isPresented: $confirmClear) {
                            Button("消去", role: .destructive) { model.clearScanResult() }
                        } message: {
                            Text("チャンネル一覧と並び順が空になります。もう一度スキャンするまで選局できません。")
                        }
                }
                Spacer()
                Button("キャンセル") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("スキャン開始") { model.startScan(spaces: selected) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(selected.isEmpty || model.state != .connected)
            }
        }
    }

    private func progress(_ scan: AppModel.ScanProgress) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ProgressView(value: Double(scan.index), total: Double(max(scan.total, 1))) {
                if scan.finished {
                    Text(scan.cancelled ? "中止しました（結果は保存していません）" : "完了: \(scan.found.count) チャンネルで放送が見つかりました")
                } else {
                    Text("\(scan.current) を確認中… (\(scan.index + 1)/\(scan.total))")
                }
            }
            List(scan.found) { ScannedChannelRow(channel: $0) }
            .listStyle(.bordered)
            HStack {
                Spacer()
                if scan.finished {
                    Button("閉じる") { model.scan = nil; dismiss() }.keyboardShortcut(.defaultAction)
                } else {
                    Button("中止") { model.cancelScan() }.keyboardShortcut(.cancelAction)
                }
            }
        }
    }
}
