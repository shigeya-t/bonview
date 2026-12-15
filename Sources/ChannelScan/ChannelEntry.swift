#if canImport(Darwin)
import Foundation
#else
import FoundationEssentials
#endif

/// One entry of the channel list: a viewable service on a scanned physical channel.
public struct ChannelEntry: Hashable, Sendable, Identifiable {
    public var channel: ScannedChannel
    public var service: ScannedService

    public init(channel: ScannedChannel, service: ScannedService) {
        self.channel = channel
        self.service = service
    }

    /// Stable across rescans: "<space>-<channel>-<service id>" (the IDs of `channelOrder.` /
    /// `hiddenChannels.` / `knownChannels.`).
    public var id: String { "\(channel.id)-\(service.serviceID)" }
    /// The 3-digit number TVs show, when known.
    public var number: Int? { channel.threeDigitNumber(for: service) }
    /// `number` as "081" etc.
    public var numberText: String? {
        number.map { n in
            let s = String(n)
            return String(repeating: "0", count: max(0, 3 - s.count)) + s
        }
    }

    /// The viewable services of `scan` as entries, sorted by `order` (entry IDs; others after them
    /// in scan order).
    public static func entries(of scan: [ScannedChannel], order: [String]) -> [ChannelEntry] {
        let all = scan.flatMap { ch in ch.services.filter(\.isViewable).map { ChannelEntry(channel: ch, service: $0) } }
        return ChannelListOrder.sorted(all, order: order, id: \.id)
    }

    /// The physical channels of `entries`, in the order they first appear, each with only the
    /// services of those entries: what a programme guide grab visits.
    public static func channels(of entries: [ChannelEntry]) -> [ScannedChannel] {
        var order: [String] = []
        var byID: [String: ScannedChannel] = [:]
        for e in entries {
            if byID[e.channel.id] == nil {
                order.append(e.channel.id)
                var ch = e.channel
                ch.services = []
                byID[e.channel.id] = ch
            }
            byID[e.channel.id]!.services.append(e.service)
        }
        return order.compactMap { byID[$0] }
    }
}
