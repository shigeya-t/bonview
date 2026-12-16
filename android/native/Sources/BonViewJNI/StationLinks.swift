#if os(Android)
import ChannelScan
import CoreSupport
import FoundationEssentials

/// The broadcaster's homepage (built-in table) and a web search for a service name, as the Apple
/// apps' `StationLinkMenu` offers them.
enum StationLinks {
    struct Result: Encodable {
        var homepage: String?
        var search: String?
    }

    /// UTF-8 service name → `{homepage?, search?}` JSON.
    static func links(_ name: [UInt8]) -> [UInt8]? {
        let name = String(decoding: name, as: UTF8.self).trimmingWhitespace()
        guard !name.isEmpty else { return Array("{}".utf8) }
        let result = Result(homepage: StationHomepage.url(for: name)?.absoluteString,
                            search: StationHomepage.searchURL(for: name)?.absoluteString)
        return (try? JSONEncoder().encode(result)).map { Array($0) }
    }
}
#endif
