@testable import ChannelScan
import Foundation
import Testing

@Suite struct BroadcastBandTests {
    private func ch(_ space: UInt32, _ channel: UInt32, onid: UInt16?) -> ScannedChannel {
        ScannedChannel(space: space, channel: channel, channelName: "\(channel)", spaceName: "", transportStreamID: UInt16(channel),
                       originalNetworkID: onid, services: [ScannedService(serviceID: 1, name: "S", serviceType: 1, isOneSeg: false)])
    }

    @Test func bandFromNetworkID() {
        #expect(ch(0, 0, onid: 0x7FE0).band == .terrestrial)
        #expect(ch(0, 0, onid: 4).band == .bs)
        #expect(ch(0, 0, onid: 6).band == .cs)
        #expect(ch(0, 0, onid: 7).band == .cs)
        #expect(ch(0, 0, onid: nil).band == nil)
    }

    @Test func otherBandsTakesOnlyUncoveredBands() {
        let terrestrial = [ch(0, 13, onid: 0x7FE0), ch(0, 16, onid: 0x7FE1)]
        let satellite = [ch(0, 0, onid: 4), ch(1, 0, onid: 6), ch(1, 1, onid: 7)]
        let candidates: [(id: String, channels: [ScannedChannel])] = [
            ("T2", [ch(0, 20, onid: 0x7FE2)]),          // another terrestrial tuner: nothing new
            ("S", satellite),
            ("BSonly", [ch(0, 1, onid: 4)]),            // covered by "S"
            ("mixed", terrestrial + [ch(2, 0, onid: nil)]),
        ]
        let plan = EPGGrabPlan.otherBands(current: terrestrial, candidates: candidates)
        #expect(plan.map(\.id) == ["S"])
        #expect(plan[0].channels.map(\.id) == satellite.map(\.id))

        // Watching BS only: CS from the combined satellite driver, terrestrial from the next one.
        let fromBS = EPGGrabPlan.otherBands(current: [ch(0, 0, onid: 4)], candidates: candidates)
        #expect(fromBS.map(\.id) == ["T2", "S"])
        #expect(fromBS[1].channels.map(\.id) == ["1-0", "1-1"])
    }

    @Test func combinedDriverNeedsNothingElse() {
        let all = [ch(0, 13, onid: 0x7FE0), ch(1, 0, onid: 4), ch(2, 0, onid: 6)]
        #expect(EPGGrabPlan.otherBands(current: all, candidates: [("S", [ch(0, 0, onid: 4)])]).isEmpty)
    }
}
