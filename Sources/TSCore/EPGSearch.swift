#if canImport(Darwin)
import Foundation
#else
import FoundationEssentials
#endif

/// Programme search in the 番組表, shared by the Apple and Android apps: every word of the query
/// (separated by spaces, half- or full-width) must appear in the title, the description or the
/// extended items, and with `genre` the programme must have that content_nibble_level_1.
///
/// Matching folds full-width ASCII to ASCII and ignores case (not full NFKC, which needs ICU on
/// Android; broadcast text mixes widths mostly in Latin letters and digits).
public struct EPGSearch: Sendable, Equatable {
    public var terms: [String]
    public var genre: UInt8?

    public init(query: String, genre: UInt8? = nil) {
        terms = Self.normalize(query).split(separator: " ").map(String.init)
        self.genre = genre
    }

    /// Nothing to search for: every programme matches.
    public var isEmpty: Bool { terms.isEmpty && genre == nil }

    public func matches(_ event: EventInfo) -> Bool {
        if let genre, event.genre != genre { return false }
        guard !terms.isEmpty else { return true }
        // The title alone first: most searches are for a title, and it is short.
        let title = Self.normalize(event.title)
        let rest = terms.filter { !title.contains($0) }
        guard !rest.isEmpty else { return true }
        var text = event.text
        for item in event.extended { text += "\n" + item.heading + "\n" + item.text }
        let body = Self.normalize(text)
        return rest.allSatisfy(body.contains)
    }

    /// Full-width ASCII → ASCII, the ideographic space and other whitespace → a space, lower case.
    public static func normalize(_ s: String) -> String {
        var out = String.UnicodeScalarView()
        for u in s.unicodeScalars {
            if (0xFF01...0xFF5E).contains(u.value) {
                out.append(Unicode.Scalar(u.value - 0xFEE0)!)
            } else if u.properties.isWhitespace {
                out.append(" ")
            } else {
                out.append(u)
            }
        }
        return String(out).lowercased()
    }

    /// One search result: `service` is an index into the services searched.
    public struct Hit: Sendable, Equatable, Identifiable {
        public var service: Int
        public var event: EventInfo
        public var id: String { "\(service)-\(event.eventID)" }
    }
}

extension EPGStore {
    /// Programmes of `services` matching `search` that end after `from`, by start time (then in
    /// the order of `services`), at most `limit`.
    public func search(_ search: EPGSearch, services: [EPGServiceKey?], from: Date, limit: Int = 500) -> [EPGSearch.Hit] {
        var hits: [EPGSearch.Hit] = []
        for (i, key) in services.enumerated() {
            guard let key else { continue }
            for ev in events(for: key, from: from, to: .distantFuture) where ev.start != nil && search.matches(ev) {
                hits.append(.init(service: i, event: ev))
            }
        }
        hits.sort { ($0.event.start!, $0.service) < ($1.event.start!, $1.service) }
        return Array(hits.prefix(limit))
    }
}
