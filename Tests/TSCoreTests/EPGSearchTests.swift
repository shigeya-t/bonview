import Foundation
import Testing
@testable import TSCore

@Suite struct EPGSearchTests {
    static let base = Date(timeIntervalSince1970: 1_800_000_000)

    private func event(_ id: UInt16, hour: Double, _ title: String, text: String = "", genre: UInt8? = nil,
                       extended: [ExtendedEventItem] = []) -> EventInfo {
        EventInfo(serviceID: 1, eventID: id, start: Self.base.addingTimeInterval(hour * 3600), duration: 3600,
                  title: title, text: text, extended: extended, genre: genre)
    }

    @Test func normalizesWidthCaseAndSpaces() {
        #expect(EPGSearch.normalize("ＮＨＫ　ニュース７") == "nhk ニュース7")
        #expect(EPGSearch(query: "  ＢＳ　映画 \t特集 ").terms == ["bs", "映画", "特集"])
        #expect(EPGSearch(query: " ").isEmpty)
        #expect(!EPGSearch(query: "", genre: 6).isEmpty)
    }

    @Test func everyWordMustMatchSomewhere() {
        let ev = event(1, hour: 0, "ＮＨＫニュース７", text: "今日の出来事", extended: [ExtendedEventItem(heading: "出演", text: "山田太郎")])
        #expect(EPGSearch(query: "nhk").matches(ev))
        #expect(EPGSearch(query: "ニュース 出来事").matches(ev))
        #expect(EPGSearch(query: "ニュース 山田").matches(ev))
        #expect(EPGSearch(query: "出演").matches(ev))
        #expect(!EPGSearch(query: "ニュース 天気").matches(ev))
        #expect(EPGSearch(query: "").matches(ev))
    }

    @Test func genreFilters() {
        let movie = event(1, hour: 0, "映画劇場", genre: 6)
        let news = event(2, hour: 1, "ニュース", genre: 0)
        let unknown = event(3, hour: 2, "番組")
        let s = EPGSearch(query: "", genre: 6)
        #expect(s.matches(movie) && !s.matches(news) && !s.matches(unknown))
        #expect(!EPGSearch(query: "劇場", genre: 0).matches(movie))
    }

    @Test func storeSearchSortsByStartThenServiceAndSkipsEnded() {
        let a = EPGServiceKey(originalNetworkID: 1, transportStreamID: 1, serviceID: 1)
        let b = EPGServiceKey(originalNetworkID: 1, transportStreamID: 1, serviceID: 2)
        var store = EPGStore()
        store.insert(event(1, hour: 0, "ニュース 朝"), for: a)
        store.insert(event(2, hour: 2, "ニュース 昼"), for: a)
        store.insert(event(3, hour: 2, "ニュース 昼"), for: b)
        store.insert(event(4, hour: 1, "ドラマ"), for: b)
        let hits = store.search(EPGSearch(query: "ニュース"), services: [b, nil, a], from: Self.base.addingTimeInterval(3600))
        // The 0:00–1:00 programme has ended; at 2:00, b (index 0) comes before a (index 2).
        #expect(hits.map(\.event.eventID) == [3, 2])
        #expect(hits.map(\.service) == [0, 2])
        #expect(store.search(EPGSearch(query: "ニュース"), services: [a, b], from: Self.base, limit: 1).count == 1)
    }
}
