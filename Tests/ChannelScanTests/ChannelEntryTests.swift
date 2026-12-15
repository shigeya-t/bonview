@testable import ChannelScan
import Foundation
import Testing

@Suite struct ChannelEntryTests {
    private func svc(_ id: UInt16, _ name: String, type: UInt8 = 0x01) -> ScannedService {
        ScannedService(serviceID: id, name: name, serviceType: type, isOneSeg: false)
    }

    private var scan: [ScannedChannel] {
        [ScannedChannel(space: 0, channel: 1, channelName: "27Ch", spaceName: "UHF", transportStreamID: 0x7FE0,
                        originalNetworkID: 0x7FE0, remoteControlKeyID: 1,
                        services: [svc(1024, "NHK総合"), svc(1025, "NHK総合"), svc(1408, "データ", type: 0xC0)]),
         ScannedChannel(space: 1, channel: 0, channelName: "BS01/TS0", spaceName: "BS", transportStreamID: 0x4010,
                        originalNetworkID: 4, services: [svc(101, "NHK BS"), svc(102, "NHK BS")])]
    }

    @Test func entriesAreViewableServicesInTheUserOrder() {
        let all = ChannelEntry.entries(of: scan, order: [])
        #expect(all.map(\.id) == ["0-1-1024", "0-1-1025", "1-0-101", "1-0-102"])
        #expect(all.map(\.numberText) == ["011", "012", "101", "102"])
        let ordered = ChannelEntry.entries(of: scan, order: ["1-0-102", "0-1-1025", "gone"])
        #expect(ordered.map(\.id) == ["1-0-102", "0-1-1025", "0-1-1024", "1-0-101"])
    }

    @Test func channelsKeepFirstAppearanceAndOnlyTheirEntriesServices() {
        let entries = ChannelEntry.entries(of: scan, order: ["1-0-102", "0-1-1024", "1-0-101"])
            .filter { $0.id != "0-1-1025" }
        let channels = ChannelEntry.channels(of: entries)
        #expect(channels.map(\.id) == ["1-0", "0-1"])
        #expect(channels.map { $0.services.map(\.serviceID) } == [[102, 101], [1024]])
    }

    @Test func numberTextPadsToThreeDigits() {
        let ch = ScannedChannel(space: 2, channel: 0, channelName: "CS", spaceName: "CS", transportStreamID: 0x6020,
                                originalNetworkID: 6, services: [svc(55, "ショップ"), svc(1000, "x")])
        #expect(ChannelEntry.entries(of: [ch], order: []).map(\.numberText) == ["055", "1000"])
    }
}
