#if os(Android)
import BonDriver
import FoundationEssentials

/// Server settings read from a BonDriver_Proxy.ini / .conf (BonDriverProxy(Ex)) or a BonDriver_*.ini
/// of BonDriver_Tunnel, as in the Apple apps' `ServerProfile.imported(from:)`.
enum ServerConfigFile {
    struct Request: Decodable {
        var text: String
        var fileName: String
    }

    struct Result: Encodable {
        var kind: String?
        var proxy: ProxyConfig?
        var tunnel: TunnelConfig?
        var error: String?
    }

    /// `{text, fileName}` → `{kind: "proxy", proxy}` / `{kind: "tunnel", tunnel}` / `{error}`.
    static func parse(_ json: [UInt8]) -> [UInt8]? {
        let result: Result
        do {
            let r = try JSONDecoder().decode(Request.self, from: Data(json))
            if TunnelConfig.looksLikeTunnelConfig(r.text) {
                result = Result(kind: "tunnel", tunnel: try TunnelConfig.parse(r.text, fileName: r.fileName))
            } else {
                result = Result(kind: "proxy", proxy: try ProxyConfig.parse(r.text))
            }
        } catch {
            result = Result(error: String(describing: error))
        }
        return (try? JSONEncoder().encode(result)).map { Array($0) }
    }
}
#endif
