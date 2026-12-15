#if canImport(Darwin)
import Foundation
#else
import FoundationEssentials
#endif

/// Programme genres: ARIB STD-B10 content_nibble_level_1 (`EventInfo.genre`), as the 番組表 and the
/// MCP server name them. The Android app has the same list in `Channels.kt`.
public enum ProgramGenre {
    public static let names = ["ニュース/報道", "スポーツ", "情報/ワイドショー", "ドラマ", "音楽", "バラエティ", "映画", "アニメ/特撮",
                               "ドキュメンタリー/教養", "劇場/公演", "趣味/教育", "福祉"]

    /// Name of a content_nibble_level_1 value; nil for none, 0xE (extension) and 0xF (other).
    public static func name(_ genre: UInt8?) -> String? {
        guard let g = genre, Int(g) < names.count else { return nil }
        return names[Int(g)]
    }
}
