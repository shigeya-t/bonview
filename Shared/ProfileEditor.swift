import BonDriver
import SwiftUI

/// Settings of one server profile (macOS settings window, iOS server list).
struct ProfileEditor: View {
    @Binding var profile: ServerProfile

    var body: some View {
        Form {
            Field("表示名") {
                TextField("表示名", text: $profile.name)
            }
            Picker("接続方式", selection: $profile.kind) {
                ForEach(ServerProfile.Kind.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            switch profile.kind {
            case .proxy: proxyFields
            case .tunnel: tunnelFields
            }
        }
        .formStyle(.grouped)
        #if os(iOS)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        #endif
    }

    @ViewBuilder private var proxyFields: some View {
        Section("BonDriverProxy / BonDriverProxyEx サーバー") {
            Field("アドレス") {
                TextField("アドレス", text: $profile.config.address).hostKeyboard()
            }
            Field("ポート") {
                TextField("ポート", value: $profile.config.port, format: .number.grouping(.never)).portKeyboard()
            }
            Field("BonDriver") {
                TextField("BonDriver", text: $profile.config.bonDriver, prompt: Text("BonDriver_PT3-T.dll / ProxyExのグループ名"))
            }
            Stepper("接続タイムアウト: \(profile.config.connectTimeout) 秒", value: $profile.config.connectTimeout, in: 1...120)
            Picker("チャンネルロック", selection: $profile.config.channelLock) {
                Text("なし (0)").tag(UInt8(0))
                Text("1").tag(UInt8(1))
                Text("2").tag(UInt8(2))
                Text("3").tag(UInt8(3))
                Text("占有 (255)").tag(UInt8(255))
                // Any other value imported from an .ini: listed so the picker has a matching tag.
                if ![0, 1, 2, 3, 255].contains(profile.config.channelLock) {
                    Text("\(profile.config.channelLock)").tag(profile.config.channelLock)
                }
            }
            Toggle("サーバーにスクランブル解除を要求 (B25)", isOn: $profile.config.requestB25)
                .help("HaijinW 版 BonDriverProxyEx 用。サーバーの ini も B25=1 のときだけ解除されます。他のサーバーでは無視されます")
        }
        #if os(macOS)
        // iOS needs Apple's multicast entitlement to send the broadcast (README: macOS only).
        // A profile synced from a Mac keeps its setting; there a failed packet doesn't stop the
        // connection (ProxyClient.connect).
        Section("Wake on LAN") {
            Toggle("接続前にマジックパケットを送信", isOn: $profile.config.useMagicPacket)
            Field("MACアドレス") {
                MACAddressField(mac: $profile.config.macAddress)
                    .id(profile.id) // fresh text for each profile
            }
            Field("送信先アドレス") {
                TextField("送信先アドレス", text: Binding(
                    get: { profile.config.magicPacketAddress ?? "" },
                    set: { profile.config.magicPacketAddress = $0.isEmpty ? nil : $0 }), prompt: Text(profile.config.address))
                    .hostKeyboard()
            }
        }
        #endif
    }

    @ViewBuilder private var tunnelFields: some View {
        Section {
            Field("アドレス") {
                TextField("アドレス", text: $profile.tunnel.address).hostKeyboard()
            }
            Field("ポート") {
                TextField("ポート", value: $profile.tunnel.port, format: .number.grouping(.never)).portKeyboard()
            }
            Field("接続先BonDriver (ORIGIN)") {
                TextField("接続先BonDriver (ORIGIN)", text: $profile.tunnel.origin, prompt: Text("PT3-T"))
            }
            Stepper("接続タイムアウト: \(profile.tunnel.connectTimeout) 秒", value: $profile.tunnel.connectTimeout, in: 1...120)
            Stepper("送受信タイムアウト: \(profile.tunnel.sendRecvTimeout) 秒", value: $profile.tunnel.sendRecvTimeout, in: 1...120)
        } header: {
            Text("BonDriverTunnel サーバー")
        } footer: {
            Text("ORIGIN はサーバー側の BonDriver_*.dll の * 部分です（BonDriverTunnel.exe と同じフォルダに置いたもの）。BonDriverLocalProxy と多段接続する場合は Proxy0_PT3-T のように指定します。チャンネルロックはありません。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// iOS forms don't show a text field's label, only its value; put the label beside the field as on
/// macOS.
private struct Field<Content: View>: View {
    let label: String
    @ViewBuilder let content: Content

    init(_ label: String, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    var body: some View {
        #if os(iOS)
        LabeledContent(label) { content.multilineTextAlignment(.trailing) }
        #else
        content
        #endif
    }
}

/// MAC address entry. The text being typed is kept here; the profile only takes a complete
/// address (or nil when the field is emptied), so partial input is not thrown away.
private struct MACAddressField: View {
    @Binding var mac: [UInt8]?
    @State private var text = ""

    var body: some View {
        TextField("MACアドレス", text: $text, prompt: Text("AA-BB-CC-DD-EE-FF"))
            .hostKeyboard()
            .foregroundStyle(isValid ? Color.primary : Color.red)
            .onAppear { text = Self.format(mac) }
            .onChange(of: mac) { _, new in
                // Changed elsewhere (another profile selected, iCloud): show it unless it is what we typed.
                if ProxyConfig.parseMAC(text) != new { text = Self.format(new) }
            }
            .onChange(of: text) { _, t in
                if t.trimmingCharacters(in: .whitespaces).isEmpty {
                    if mac != nil { mac = nil }
                } else if let m = ProxyConfig.parseMAC(t), m != mac {
                    mac = m
                }
            }
    }

    private var isValid: Bool {
        text.trimmingCharacters(in: .whitespaces).isEmpty || ProxyConfig.parseMAC(text) != nil
    }

    private static func format(_ mac: [UInt8]?) -> String {
        mac.map { $0.map { String(format: "%02X", $0) }.joined(separator: "-") } ?? ""
    }
}

private extension View {
    /// ASCII keyboard for host names and addresses (iOS would otherwise offer kana input).
    func hostKeyboard() -> some View {
        #if os(iOS)
        keyboardType(.URL)
        #else
        self
        #endif
    }

    func portKeyboard() -> some View {
        #if os(iOS)
        keyboardType(.numberPad)
        #else
        self
        #endif
    }
}

extension AppModel {
    /// Binding to a server found by ID, not by index: an editor left open while the list changes
    /// (deleted here, or by iCloud from another device) neither crashes nor edits another server.
    func profileBinding(_ profile: ServerProfile) -> Binding<ServerProfile> {
        let id = profile.id
        return Binding(
            get: { [weak self] in self?.profiles.first { $0.id == id } ?? profile },
            set: { [weak self] new in
                guard let self, let i = self.profiles.firstIndex(where: { $0.id == id }) else { return }
                self.profiles[i] = new
            })
    }
}
