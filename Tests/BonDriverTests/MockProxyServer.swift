#if canImport(Darwin)
import Darwin
#elseif canImport(Android)
import Android
#endif
import Foundation
@testable import BonDriver

/// In-process BonDriverProxy server speaking the same protocol as BonDriverProxy.cpp.
final class MockProxyServer: @unchecked Sendable {
    private let listener = MockListener()
    var port: UInt16 { listener.port }
    private var thread: Thread?

    var spaces: [(String, [String])] = [("UHF", ["NHK総合", "Eテレ"]), ("BS", ["BS朝日"])]
    var acceptedDriver = "BonDriver_Mock.dll"
    var lockedChannel = false
    /// Answer CreateBonDriver with false (the server could not open the DLL / tuner).
    var failCreate = false
    /// Commands the server reads but never answers (a stuck server).
    var unanswered: Set<ProxyCommand> = []
    var tsChunk = Data(repeating: 0x47, count: 188 * 4)
    var signal: Float = 24.5

    private let lock = NSLock()
    private var _received: [ProxyPacket] = []
    var received: [ProxyPacket] { lock.lock(); defer { lock.unlock() }; return _received }

    init() throws {}

    func start() {
        let t = Thread { [self] in
            guard let fd = listener.next() else { return }
            serve(TCPSocket(fd: fd))
        }
        thread = t
        t.start()
    }

    func stop() {
        listener.stop()
    }

    private func serve(_ s: TCPSocket) {
        var streaming = false
        var pusher: Thread?
        while let p = try? s.readPacket(maxBody: 1 << 20) {
            lock.lock(); _received.append(p); lock.unlock()
            guard let cmd = p.proxyCommand else { continue }
            if unanswered.contains(cmd) { continue }
            switch cmd {
            case .selectBonDriver:
                let name = String(decoding: p.body.prefix { $0 != 0 }, as: UTF8.self)
                try? s.send(ProxyPacket.bool(.selectBonDriver, name == acceptedDriver).encoded())
            case .createBonDriver:
                try? s.send(ProxyPacket.bool(cmd, !failCreate).encoded())
            case .openTuner, .purgeTsStream, .setLnbPower:
                try? s.send(ProxyPacket.bool(cmd, true).encoded())
            case .enumTuningSpace:
                let i = Int(p.body.readBE32(at: 0)!)
                try? s.send(ProxyPacket.wideString(cmd, i < spaces.count ? spaces[i].0 : nil).encoded())
            case .enumChannelName:
                let sp = Int(p.body.readBE32(at: 0)!), ch = Int(p.body.readBE32(at: 4)!)
                let name = sp < spaces.count && ch < spaces[sp].1.count ? spaces[sp].1[ch] : nil
                try? s.send(ProxyPacket.wideString(cmd, name).encoded())
            case .setChannel2:
                try? s.send(ProxyPacket.dwords(.setChannel2, lockedChannel ? 1 : 0).encoded())
                if !streaming && !lockedChannel {
                    streaming = true
                    let chunk = tsChunk, sig = signal
                    pusher = Thread {
                        for _ in 0..<5 {
                            try? s.send(ProxyPacket.tsStream(signal: sig, data: chunk).encoded())
                            Thread.sleep(forTimeInterval: 0.005)
                        }
                    }
                    pusher?.start()
                }
            case .getTotalDeviceNum:
                try? s.send(ProxyPacket.dwords(cmd, 2).encoded())
            case .getActiveDeviceNum:
                try? s.send(ProxyPacket.dwords(cmd, 1).encoded())
            case .release:
                s.shutdown()
                return
            default:
                break
            }
        }
    }
}
