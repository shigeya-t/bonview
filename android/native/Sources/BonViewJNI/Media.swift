#if os(Android)
import CoreSupport
import Dispatch
import FoundationEssentials
import TSCore

// Captions and broadcaster logos for the app.

/// The caption and superimpose planes as the app draws them (`Session.captionsJSON`). Colours
/// are ARGB; DRCS patterns are listed once per frame as alpha bytes (base64) and glyphs refer to
/// them by index.
struct CaptionPayload: Encodable {
    struct Glyph: Encodable {
        /// Text, or nil for a DRCS pattern (`d`).
        var t: String?
        var d: Int?
        /// Cell rectangle and character box size, in plane dots.
        var x, y, w, h, cw, ch: Double
        var fg: UInt32
        var bg: UInt32
        var u: Bool
        /// Enclosure bits: 1 bottom, 2 right, 4 top, 8 left.
        var e: Int
    }
    struct Pattern: Encodable {
        var w: Int
        var h: Int
        /// Alpha 0–255 per pixel, row by row, base64.
        var a: String
    }
    struct Frame: Encodable {
        var w: Double
        var h: Double
        var glyphs: [Glyph]
        var patterns: [Pattern]
        /// Plain text rows (ruby dropped), for the simple display style.
        var lines: [String]

        init(_ f: CaptionFrame) {
            w = f.planeWidth
            h = f.planeHeight
            lines = f.lines
            var index: [CaptionDRCS: Int] = [:]
            var patterns: [Pattern] = []
            glyphs = f.glyphs.compactMap { g in
                var out = Glyph(x: g.x, y: g.y, w: g.width, h: g.height, cw: g.charWidth, ch: g.charHeight,
                                fg: Self.argb(g.foreground), bg: Self.argb(g.background), u: g.underline, e: g.enclosure)
                switch g.content {
                case .text(let s):
                    out.t = s
                case .drcs(let p):
                    guard p.width > 0, p.height > 0, p.pixels.count == p.width * p.height else { return nil }
                    if let i = index[p] {
                        out.d = i
                    } else {
                        let levels = Double(max(p.depth + 1, 1))
                        let alpha = p.pixels.map { UInt8(min(1, Double($0) / levels) * 255) }
                        index[p] = patterns.count
                        out.d = patterns.count
                        patterns.append(Pattern(w: p.width, h: p.height, a: Data(alpha).base64EncodedString()))
                    }
                }
                return out
            }
            self.patterns = patterns
        }

        static func argb(_ c: CaptionColor) -> UInt32 {
            UInt32(c.a) << 24 | UInt32(c.r) << 16 | UInt32(c.g) << 8 | UInt32(c.b)
        }
    }

    var caption: Frame
    var superimpose: Frame
}

/// Broadcaster logos of every server (logo IDs are per network), kept in `<files>/Logos.json`
/// (`LogoStore`'s Codable form, as in the Apple apps). Thread-safe.
final class LogoFile: @unchecked Sendable {
    private let lock = Lock()
    private let path: String
    private var store = LogoStore()
    private var dirty = false
    private var lastSave = monotonicSeconds()
    private var loaded = false

    static let saveInterval = 60.0

    init(path: String) {
        self.path = path
    }

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        if let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
           let saved = try? JSONDecoder().decode(LogoStore.self, from: data) {
            store = saved
        }
    }

    /// True when something new arrived.
    func merge(_ updates: LogoStore) -> Bool {
        guard !updates.isEmpty else { return false }
        return lock.withLock {
            loadIfNeeded()
            let before = store
            store.merge(updates)
            guard store != before else { return false }
            dirty = true
            return true
        }
    }

    var hasLogos: Bool {
        lock.withLock {
            loadIfNeeded()
            return store.logoCount > 0
        }
    }

    /// The PNG of a service's logo.
    func png(originalNetworkID: UInt16?, serviceID: UInt16) -> [UInt8]? {
        lock.withLock {
            loadIfNeeded()
            return store.image(originalNetworkID: originalNetworkID, serviceID: serviceID).map { Array($0.png) }
        }
    }

    func saveIfDue() {
        if lock.withLock({ dirty && monotonicSeconds() - lastSave >= Self.saveInterval }) { save() }
    }

    func save() {
        let data = lock.withLock { () -> Data? in
            lastSave = monotonicSeconds()
            guard dirty else { return nil }
            dirty = false
            return try? JSONEncoder().encode(store)
        }
        guard let data else { return }
        try? data.write(to: URL(fileURLWithPath: path), options: .atomic)
    }
}
#endif
