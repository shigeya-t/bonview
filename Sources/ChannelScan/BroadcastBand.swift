#if canImport(Darwin)
import Foundation
#else
import FoundationEssentials
#endif

/// Broadcast band of a scanned channel, from its original network ID.
public enum BroadcastBand: String, Sendable, Hashable, CaseIterable {
    case terrestrial
    case bs
    case cs
}

extension ScannedChannel {
    /// BS: original network 4; CS (110° CS): 6, 7; anything else is a terrestrial network
    /// (0x7880–0x7FE8). Nil when the scan did not receive the network ID.
    public var band: BroadcastBand? {
        guard let onid = originalNetworkID else { return nil }
        switch onid {
        case 4: return .bs
        case 6, 7: return .cs
        default: return .terrestrial
        }
    }
}

/// Which other BonDriver profiles a programme guide grab should also visit.
public enum EPGGrabPlan {
    /// For each candidate, in order, its channels of the bands that neither `current` nor an
    /// earlier candidate covers; candidates that add no band are left out. A server usually has
    /// one BonDriver per band (BonDriver_PT3-T / -S), so a viewer tuned to one of them can still
    /// keep the guide of the others up to date. Channels whose band is unknown are not taken.
    public static func otherBands<ID>(current: [ScannedChannel],
                                      candidates: [(id: ID, channels: [ScannedChannel])]) -> [(id: ID, channels: [ScannedChannel])] {
        var covered = Set(current.compactMap(\.band))
        var result: [(id: ID, channels: [ScannedChannel])] = []
        for c in candidates {
            let added = Set(c.channels.compactMap(\.band)).subtracting(covered)
            guard !added.isEmpty else { continue }
            covered.formUnion(added)
            result.append((c.id, c.channels.filter { $0.band.map(added.contains) ?? false }))
        }
        return result
    }
}
