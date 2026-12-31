#if canImport(Darwin)
import Foundation
#else
import FoundationEssentials
#endif

public struct ServiceInfo: Identifiable, Equatable, Sendable {
    public var serviceID: UInt16
    public var name: String
    public var serviceType: UInt8
    public var pmtPID: UInt16
    public var streams: [ElementaryStreamInfo]
    public var scrambled: Bool

    public var id: UInt16 { serviceID }
    /// ISDB-T partial reception (ワンセグ) PMTs live at 0x1FC8–0x1FCF.
    public var isOneSeg: Bool { (0x1FC8...0x1FCF).contains(pmtPID) }
    public var hasVideo: Bool { streams.contains { $0.isVideo } }
    public var displayName: String { name.isEmpty ? "サービス \(serviceID)" : name }
    /// A service to offer for viewing (see `isViewable(serviceType:isOneSeg:)`). False until the
    /// SDT has given the type: services the SDT never lists stay hidden.
    public var isViewable: Bool { Self.isViewable(serviceType: serviceType, isOneSeg: isOneSeg) }

    /// Digital TV (0x01), temporary/promotional video (0xA5, 0xAD) and radio (0x02), excluding one-seg.
    /// Data broadcasting (0xC0), engineering services and unknown types are not offered.
    public static func isViewable(serviceType: UInt8, isOneSeg: Bool) -> Bool {
        !isOneSeg && [0x01, 0x02, 0xA5, 0xAD].contains(serviceType)
    }
}

public struct StreamSelection: Equatable, Sendable {
    public var serviceID: UInt16
    public var video: ElementaryStreamInfo?
    public var audio: ElementaryStreamInfo?
    public var audioStreams: [ElementaryStreamInfo]
    /// ARIB caption ES (component_tag 0x30 preferred).
    public var caption: ElementaryStreamInfo? = nil
    /// ARIB superimpose ES (component_tag 0x38 preferred).
    public var superimpose: ElementaryStreamInfo? = nil

    /// Whether the programme on air has captions. The caption ES alone doesn't tell: broadcasters
    /// keep it in the PMT during programmes without captions. So the programme must be marked [字],
    /// or caption text must be arriving (`receiving`).
    public func hasCaptions(in event: EventInfo?, receiving: Bool) -> Bool {
        caption != nil && (receiving || event?.isCaptioned == true)
    }
}

/// Present or following event of any service in the network, from EIT p/f actual (0x4E) or
/// other (0x4F). `event` is nil when the section carries no event (no programme scheduled).
public struct ServiceEventUpdate: Equatable, Sendable {
    public var originalNetworkID: UInt16
    public var transportStreamID: UInt16
    public var serviceID: UInt16
    public var isFollowing: Bool
    public var event: EventInfo?
}

/// Int64: on a 32-bit device an Int of bytes overflows (and traps) after about 17 minutes of a
/// terrestrial channel.
public struct DemuxStats: Sendable {
    public var packets: Int64 = 0
    public var bytes: Int64 = 0
    public var errorPackets: Int64 = 0
    public var continuityErrors: Int64 = 0
    public var scrambledPackets: Int64 = 0
    /// Scrambled packets on the selected service's video/audio PIDs.
    public var scrambledSelectedPackets: Int64 = 0
    public var syncLoss = 0
}

/// TS demultiplexer: tracks PAT/PMT/SDT/EIT/TOT and outputs the PES of the selected service.
///
/// Not thread-safe; drive it from one queue.
public final class TSDemuxer {
    public enum Track: Sendable { case video, audio, caption, superimpose }

    public var onServicesChanged: (([ServiceInfo]) -> Void)?
    public var onSelectionChanged: ((StreamSelection?) -> Void)?
    public var onPES: ((Track, ElementaryStreamInfo, PESPacket) -> Void)?
    /// Present / following events of the selected service.
    public var onEventChanged: ((EventInfo?, EventInfo?) -> Void)?
    /// Present / following events of every service seen in EIT p/f (actual and other), on change.
    public var onServiceEvent: ((ServiceEventUpdate) -> Void)?
    public var onTime: ((Date) -> Void)?

    /// Service to select. nil → first TV service (excluding one-seg).
    public var preferredServiceID: UInt16? { didSet { if oldValue != preferredServiceID { reselect() } } }
    /// Index into the selected service's audio streams (主音声 / 副音声 …).
    public var audioIndex = 0 { didSet { if oldValue != audioIndex { reselect() } } }

    public private(set) var stats = DemuxStats()
    public private(set) var services: [ServiceInfo] = []
    public private(set) var selection: StreamSelection?
    public private(set) var transportStreamID: UInt16?
    public private(set) var originalNetworkID: UInt16?
    /// From the NIT entry for the current TS (ISDB-T remote-control key, 1–12).
    public private(set) var remoteControlKeyID: UInt8?
    /// Whether the NIT entry for the current TS has been received.
    public private(set) var hasNIT = false
    /// An SDT (actual) has been received since the last reset.
    public var hasSDT: Bool { !sdtServices.isEmpty }
    public private(set) var presentEvent: EventInfo?
    public private(set) var followingEvent: EventInfo?

    private var splitter = TSPacketSplitter()
    private var sections: [UInt16: SectionAssembler] = [:]
    private var pes: [UInt16: PESAssembler] = [:]
    /// Bumped when `reset` (both) or a new selection (`pes` only) rebuilds the assemblers, so one
    /// taken out of the dictionary during a callback isn't put back over the new state.
    private var sectionGeneration = 0, pesGeneration = 0
    private var lastCC: [UInt16: UInt8] = [:]
    private var pat: PAT?
    private var pmtPIDs: [UInt16: UInt16] = [:] // PID → program number
    private var pmts: [UInt16: PMT] = [:]       // program number → PMT
    private var sdtServices: [UInt16: SDT.Service] = [:]
    /// NIT transport stream entries collected from all sections (a multi-section NIT lists
    /// different streams in each).
    private var nitStreams: [UInt16: NIT.TransportStream] = [:]
    private struct PFKey: Hashable { var onid, tsid, sid: UInt16; var following: Bool }
    private var pfEvents: [PFKey: EventInfo?] = [:]
    /// Services whose p/f arrived on the H-EIT PID: the M-EIT / L-EIT copies of them (fewer
    /// descriptors, e.g. no audio components) are then ignored.
    private var hEITServices: Set<EITServiceKey> = []
    /// Untrusted input: p/f of other streams (BS / CS carry the whole network's) is kept by
    /// service, so a stream naming endless services is cut off here.
    static let maxServices = 4096

    private static let nitPID: UInt16 = 0x0010
    private static let sdtPID: UInt16 = 0x0011
    private static let eitPIDs: Set<UInt16> = [0x0012, 0x0026, 0x0027]
    private static let totPID: UInt16 = 0x0014

    public init() {}

    /// Forget everything (call after a channel change).
    public func reset() {
        splitter.reset()
        sectionGeneration &+= 1
        pesGeneration &+= 1
        sections.removeAll()
        pes.removeAll()
        lastCC.removeAll()
        pat = nil
        pmtPIDs.removeAll()
        pmts.removeAll()
        sdtServices.removeAll()
        services = []
        transportStreamID = nil
        originalNetworkID = nil
        remoteControlKeyID = nil
        hasNIT = false
        nitStreams.removeAll()
        pfEvents.removeAll()
        hEITServices.removeAll()
        presentEvent = nil
        followingEvent = nil
        stats = DemuxStats()
        if selection != nil {
            selection = nil
            onSelectionChanged?(nil)
        }
        onServicesChanged?([])
        onEventChanged?(nil, nil)
    }

    /// The input goes on somewhere else in the same recording (a seek): drop what is half received
    /// but keep the tables, so playback goes on without waiting for them. Not from a callback.
    public func skip() {
        splitter.reset()
        sections.removeAll()
        for pid in pes.keys { pes[pid]?.reset() }
        lastCC.removeAll()
    }

    public func feed(_ data: Data) {
        stats.bytes += Int64(data.count)
        splitter.split(data) { handle($0) }
        stats.syncLoss = splitter.syncLossCount
    }

    // MARK: - Packet routing

    private func handle(_ p: TSPacket) {
        stats.packets += 1
        // Until the first PAT the tuner may still be locking / the server may still be sending
        // the previous channel; don't count that as errors.
        let counting = pat != nil
        if p.transportError { if counting { stats.errorPackets += 1 }; return }
        let pid = p.pid
        if pid == 0x1FFF { return }

        if !p.hasPayload && p.discontinuityIndicator {
            // Adaptation-field-only packet announcing a discontinuity: the next counter is new.
            lastCC[pid] = nil
        }
        if p.hasPayload {
            let cc = p.continuityCounter
            if let last = lastCC[pid], !p.discontinuityIndicator {
                if last == cc { return } // duplicate packet
                if (last + 1) & 0x0F != cc {
                    if counting { stats.continuityErrors += 1 }
                    sections[pid]?.reset()
                    pes[pid]?.reset()
                }
            }
            lastCC[pid] = cc
        }
        guard let payload = p.payload else { return }

        if p.scramblingControl != 0 {
            if counting {
                stats.scrambledPackets += 1
                if pes[pid] != nil, pid != selection?.caption?.pid, pid != selection?.superimpose?.pid { stats.scrambledSelectedPackets += 1 }
            }
            return
        }

        if pid == 0x0000 || pid == Self.nitPID || pid == Self.sdtPID || pid == Self.totPID || Self.eitPIDs.contains(pid) || pmtPIDs[pid] != nil {
            // Take the assembler out of the dictionary while appending: a copy left behind would
            // share the buffer and force a full copy of it on every packet.
            var asm = sections.removeValue(forKey: pid) ?? SectionAssembler()
            let generation = sectionGeneration
            asm.push(payload, unitStart: p.payloadUnitStart) { section(pid, $0) }
            if generation == sectionGeneration { sections[pid] = asm }
            return
        }

        if pes[pid] != nil, let sel = selection {
            let track: Track
            let info: ElementaryStreamInfo
            if let v = sel.video, v.pid == pid { track = .video; info = v }
            else if let a = sel.audio, a.pid == pid { track = .audio; info = a }
            else if let c = sel.caption, c.pid == pid { track = .caption; info = c }
            else if let c = sel.superimpose, c.pid == pid { track = .superimpose; info = c }
            else { return }
            // Same as for sections: mutate a uniquely referenced assembler.
            guard var asm = pes.removeValue(forKey: pid) else { return }
            let generation = pesGeneration
            asm.push(payload, unitStart: p.payloadUnitStart) { onPES?(track, info, $0) }
            if generation == pesGeneration { pes[pid] = asm }
        }
    }

    // MARK: - Tables

    private func section(_ pid: UInt16, _ s: [UInt8]) {
        switch s[0] {
        case 0x00 where pid == 0:
            guard let newPAT = PAT(s), newPAT != pat else { return }
            if let old = pat, old.transportStreamID != newPAT.transportStreamID {
                // Another stream (files joined together): what was learnt about the old one goes.
                // The NIT's stream list is kept (it covers the network); applyNIT below picks the
                // new stream's entry if it is there.
                sdtServices.removeAll()
                presentEvent = nil
                followingEvent = nil
                originalNetworkID = nil
                remoteControlKeyID = nil
                hasNIT = false
            }
            pat = newPAT
            transportStreamID = newPAT.transportStreamID
            applyNIT()
            let valid = Set(newPAT.programs.map(\.programNumber))
            pmts = pmts.filter { valid.contains($0.key) }
            pmtPIDs = Dictionary(newPAT.programs.map { ($0.pmtPID, $0.programNumber) }, uniquingKeysWith: { a, _ in a })
            rebuildServices()
        case 0x02:
            guard let program = pmtPIDs[pid], let pmt = PMT(s), pmt.programNumber == program else { return }
            if pmts[program] == pmt { return }
            pmts[program] = pmt
            rebuildServices()
        case 0x40 where pid == Self.nitPID:
            guard let n = NIT(s) else { return }
            for ts in n.transportStreams { nitStreams[ts.transportStreamID] = ts }
            applyNIT()
        case 0x42 where pid == Self.sdtPID:
            guard let sdt = SDT(s), sdt.tableID == 0x42, transportStreamID == nil || sdt.transportStreamID == transportStreamID else { return }
            originalNetworkID = sdt.originalNetworkID
            var changed = false
            for svc in sdt.services {
                let old = sdtServices[svc.serviceID]
                if old?.name != svc.name || old?.serviceType != svc.serviceType { changed = true }
                sdtServices[svc.serviceID] = svc
            }
            if changed { rebuildServices() }
        case 0x4E where Self.eitPIDs.contains(pid), 0x4F where Self.eitPIDs.contains(pid):
            guard let eit = EIT(s), eit.sectionNumber <= 1 else { return }
            let svc = EITServiceKey(onid: eit.originalNetworkID, tsid: eit.transportStreamID, sid: eit.serviceID)
            if hEITServices.count >= Self.maxServices || pfEvents.count >= 2 * Self.maxServices {
                hEITServices.removeAll()
                pfEvents.removeAll()
            }
            if pid == EITServiceKey.hEITPID { hEITServices.insert(svc) } else if hEITServices.contains(svc) { return }
            let ev = eit.events.first
            let key = PFKey(onid: eit.originalNetworkID, tsid: eit.transportStreamID, sid: eit.serviceID, following: eit.sectionNumber == 1)
            if pfEvents[key] != .some(ev) {
                pfEvents[key] = .some(ev)
                onServiceEvent?(ServiceEventUpdate(originalNetworkID: key.onid, transportStreamID: key.tsid, serviceID: key.sid,
                                                   isFollowing: key.following, event: ev))
            }
            guard eit.tableID == 0x4E, eit.serviceID == selection?.serviceID else { return }
            if eit.sectionNumber == 0 {
                if ev != presentEvent { presentEvent = ev; onEventChanged?(presentEvent, followingEvent) }
            } else if eit.sectionNumber == 1 {
                if ev != followingEvent { followingEvent = ev; onEventChanged?(presentEvent, followingEvent) }
            }
        case 0x70 where pid == Self.totPID, 0x73 where pid == Self.totPID:
            if let t = TOT.time(s) { onTime?(t) }
        default:
            break
        }
    }

    /// Pick this TS's entry from the NIT.
    private func applyNIT() {
        guard let tsid = transportStreamID, let entry = nitStreams[tsid] else { return }
        remoteControlKeyID = entry.remoteControlKeyID
        hasNIT = true
    }

    private func rebuildServices() {
        guard let pat else { return }
        let list = pat.programs.map { prog -> ServiceInfo in
            let pmt = pmts[prog.programNumber]
            let sdt = sdtServices[prog.programNumber]
            return ServiceInfo(serviceID: prog.programNumber, name: sdt?.name ?? "", serviceType: sdt?.serviceType ?? 0,
                               pmtPID: prog.pmtPID, streams: pmt?.streams ?? [], scrambled: pmt?.ecmPID != nil)
        }
        if list != services {
            services = list
            onServicesChanged?(list)
        }
        reselect()
    }

    private func reselect() {
        let ready = services.filter { pmts[$0.serviceID] != nil }
        let svc = ready.first { $0.serviceID == preferredServiceID }
            ?? ready.first { $0.hasVideo && !$0.isOneSeg && ($0.serviceType == 0 || $0.serviceType == 0x01 || $0.serviceType == 0xAD) }
            ?? ready.first { $0.hasVideo }
            ?? ready.first
        var new: StreamSelection? = nil
        if let svc {
            let audios = svc.streams.filter(\.isAudio)
            new = StreamSelection(serviceID: svc.serviceID,
                                  video: svc.streams.first(where: \.isVideo),
                                  audio: audios.indices.contains(audioIndex) ? audios[audioIndex] : audios.first,
                                  audioStreams: audios,
                                  caption: svc.streams.first { $0.isCaption && $0.componentTag == 0x30 }
                                      ?? svc.streams.first(where: \.isCaption),
                                  superimpose: svc.streams.first { $0.isSuperimpose && $0.componentTag == 0x38 }
                                      ?? svc.streams.first(where: \.isSuperimpose))
        }
        guard new != selection else { return }
        let serviceChanged = new?.serviceID != selection?.serviceID
        selection = new
        pesGeneration &+= 1
        pes.removeAll()
        if let v = new?.video { pes[v.pid] = PESAssembler() }
        if let a = new?.audio { pes[a.pid] = PESAssembler() }
        if let c = new?.caption { pes[c.pid] = PESAssembler() }
        if let c = new?.superimpose { pes[c.pid] = PESAssembler() }
        if serviceChanged {
            presentEvent = nil
            followingEvent = nil
            onEventChanged?(nil, nil)
        }
        onSelectionChanged?(new)
    }
}
