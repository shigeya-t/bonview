#if canImport(Android)
import Android
#endif
import Foundation
import Testing
@testable import BonDriver

@Suite struct ProxyProtocolTests {
    @Test func headerEncoding() {
        let d = ProxyPacket.dwords(.setChannel2, 1, 0x0203, trailingByte: 0xFE).encoded()
        #expect(Array(d) == [0xFF, 15, 0, 0, 0, 0, 0, 9, 0, 0, 0, 1, 0, 0, 0x02, 0x03, 0xFE])
    }

    @Test func b25OptionByte() throws {
        var p = ProxyPacket.dwords(.setChannel2, 0, 0, trailingByte: 0)
        p.option = ProxyPacket.optionDesireToUseB25
        #expect(Array(p.encoded().prefix(4)) == [0xFF, 15, 0x01, 0])
        #expect(try ProxyConfig.parse("ADDRESS=a\nPORT=1\nBONDRIVER=b\nB25=0").requestB25 == false)
        #expect(try ProxyConfig.parse("ADDRESS=a\nPORT=1\nBONDRIVER=b").requestB25 == true)
        #expect(try ProxyConfig.parse("ADDRESS=a\nPORT=1\nBONDRIVER=b\nTSPACKET_BUFSIZE=\(Int.max)").tsPacketBufSize
                == ProxyConfig.maxTsPacketBufSize)
        // Profiles saved before this option existed still decode.
        let old = #"{"address":"x","port":1192,"bonDriver":"PT-T","channelLock":0,"connectTimeout":5,"useMagicPacket":false,"tsPacketBufSize":192512}"#
        let cfg = try JSONDecoder().decode(ProxyConfig.self, from: Data(old.utf8))
        #expect(cfg.requestB25 && cfg.bonDriver == "PT-T")
    }

    @Test func tunnelConfigDecodesWithoutTimeouts() throws {
        // What the Android app sent before it had the timeout settings.
        let old = try JSONDecoder().decode(TunnelConfig.self, from: Data(#"{"address":"192.168.0.10","port":1193,"origin":"PT-T"}"#.utf8))
        #expect(old == TunnelConfig(address: "192.168.0.10", port: 1193, origin: "PT-T"))
        let cfg = TunnelConfig(address: "192.168.0.10", port: 1194, origin: "PT3-S", connectTimeout: 9, sendRecvTimeout: 30)
        #expect(try JSONDecoder().decode(TunnelConfig.self, from: JSONEncoder().encode(cfg)) == cfg)
    }

    @Test func iniValues() throws {
        let v = INIValues.parse("""
        [OPTION]
        ; comment
        # comment
        ADDRESS = "192.168.0.10"
        port='1192'
        BonDriver=PT-T
        ADDRESS=ignored
        BROKEN
        """)
        #expect(v == ["ADDRESS": "192.168.0.10", "PORT": "1192", "BONDRIVER": "PT-T"])
        #expect(try ProxyConfig.parse("ADDRESS='192.168.0.10'\nPORT=1\nBONDRIVER=b").address == "192.168.0.10")
        #expect(try TunnelConfig.parse("ADDRESS=\"192.168.0.10\"\nORIGIN='PT-T'").address == "192.168.0.10")
    }

    @Test func tsRouterSwitchesTarget() {
        let router = TSRouter()
        router.feed(Data([1])) // no target yet: dropped
        var a = 0, b = 0
        router.set { a += $0.count }
        router.feed(Data([1, 2]))
        router.set { b += $0.count }
        router.feed(Data([1, 2, 3]))
        #expect(a == 2 && b == 3)
    }

    @Test func wideStrings() {
        #expect(ProxyPacket.wideString(.enumChannelName, "地上D").wideStringValue == "地上D")
        #expect(ProxyPacket.wideString(.enumChannelName, nil).wideStringValue == nil)
        // An empty string ends an enumeration like a missing one.
        #expect(ProxyPacket.wideString(.enumChannelName, "").wideStringValue == nil)
    }

    @Test func configRejectsBadValues() throws {
        #expect(throws: (any Error).self) { try ProxyConfig.parse("ADDRESS=a\nPORT=0\nBONDRIVER=b") }
        // Empty Wake-on-LAN values (a template with blanks) are "not set".
        let cfg = try ProxyConfig.parse("ADDRESS=a\nPORT=1\nBONDRIVER=b\nTARGET_MACADDRESS=\nTARGET_ADDRESS=\nTARGET_PORT=")
        #expect(cfg.macAddress == nil && cfg.magicPacketAddress == nil && cfg.magicPacketPort == nil)
        #expect(ProxyConfig.parseMAC("00-11-22-AA-bb-CC") == [0x00, 0x11, 0x22, 0xAA, 0xBB, 0xCC])
        #expect(ProxyConfig.parseMAC("0011.22aa.bbcc") == [0x00, 0x11, 0x22, 0xAA, 0xBB, 0xCC])
        #expect(ProxyConfig.parseMAC("00-11-22-AA-BB-CG") == nil)
        #expect(ProxyConfig.parseMAC("00x11-22-AA-BB-CC") == nil)
    }

    @Test func tsPayloadRejectsSizeMismatch() {
        var p = ProxyPacket.tsStream(signal: 12.5, data: Data([1, 2, 3]))
        #expect(p.tsPayload?.signal == 12.5)
        #expect(p.tsPayload?.data == Data([1, 2, 3]))
        p.body.append(0)
        #expect(p.tsPayload == nil)
    }

    @Test func parseLinuxConf() throws {
        let cfg = try ProxyConfig.parse("""
        ;OPTION
        ADDRESS=192.168.0.100
        PORT=1192
        BONDRIVER=/home/u/BonDriver_LinuxPT-S0.so
        CHANNEL_LOCK=1
        CONNECT_TIMEOUT=30
        USE_MAGICPACKET=1

        ;MAGICPACKET
        TARGET_MACADDRESS=AA-BB-CC-DD-EE-FF
        """)
        #expect(cfg.address == "192.168.0.100")
        #expect(cfg.port == 1192)
        #expect(cfg.bonDriver == "/home/u/BonDriver_LinuxPT-S0.so")
        #expect(cfg.channelLock == 1)
        #expect(cfg.connectTimeout == 30)
        #expect(cfg.useMagicPacket)
        #expect(cfg.macAddress == [0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF])
    }

    @Test func parseWindowsIni() throws {
        let cfg = try ProxyConfig.parse("[OPTION]\r\nADDRESS = \"tuner.local\"\r\nPORT=1193\r\nBONDRIVER=BonDriver_PT3-T.dll\r\n")
        #expect(cfg.address == "tuner.local")
        #expect(cfg.port == 1193)
        #expect(cfg.bonDriver == "BonDriver_PT3-T.dll")
    }
}

@Suite(.serialized) struct ProxyClientTests {
    @Test func fullSession() throws {
        let server = try MockProxyServer()
        server.start()
        defer { server.stop() }

        let client = try ProxyClient.connect(config: ProxyConfig(address: "127.0.0.1", port: server.port,
                                                                 bonDriver: "BonDriver_Mock.dll", channelLock: 3))
        let received = Received()
        client.tsHandler = { received.add($0) }
        try client.openTuner()

        let spaces = client.enumerateChannels()
        #expect(spaces.map(\.name) == ["UHF", "BS"])
        #expect(spaces[0].channels.map(\.name) == ["NHK総合", "Eテレ"])

        #expect(try client.setChannel(space: 0, channel: 1) == .tuned)
        #expect(client.currentSpace == 0)
        #expect(client.currentChannel == 1)
        #expect(client.totalDeviceNum == 2)

        let deadline = Date().addingTimeInterval(2)
        while received.count < 188 * 4 * 5 && Date() < deadline { Thread.sleep(forTimeInterval: 0.01) }
        #expect(received.count == 188 * 4 * 5)
        #expect(client.signalLevel == 24.5)

        // The channel-lock byte must be sent with SetChannel2.
        let set = server.received.first { $0.proxyCommand == .setChannel2 }
        #expect(set?.body.last == 3)
        // HaijinW BonDriverProxyEx B25 request bit (reserved header byte), on by default.
        #expect(set?.option == ProxyPacket.optionDesireToUseB25)
        #expect(server.received.first { $0.proxyCommand == .openTuner }?.option == 0)

        client.release()
    }

    @Test func rejectsUnknownBonDriver() throws {
        let server = try MockProxyServer()
        server.start()
        defer { server.stop() }
        do {
            _ = try ProxyClient.connect(config: ProxyConfig(address: "127.0.0.1", port: server.port, bonDriver: "nope.dll"))
            Issue.record("connect should fail")
        } catch {
            #expect(error is BonDriverError)
            #expect(String(describing: error).contains("「nope.dll」がありません"))
        }
    }

    @Test func createBonDriverFailureExplainsTheCause() throws {
        let server = try MockProxyServer()
        server.failCreate = true
        server.start()
        defer { server.stop() }
        do {
            _ = try ProxyClient.connect(config: ProxyConfig(address: "127.0.0.1", port: server.port, bonDriver: server.acceptedDriver))
            Issue.record("connect should fail")
        } catch {
            let text = String(describing: error)
            #expect(text.contains("開けませんでした"))
            #expect(text.contains("CreateBonDriver"))
        }
    }

    @Test func requestTimeoutFailsTheConnection() throws {
        // Replies carry no request ID, so after a timeout a late reply could answer the next
        // request: the connection is failed instead of being reused.
        let server = try MockProxyServer()
        server.unanswered = [.purgeTsStream]
        server.start()
        defer { server.stop() }
        let client = try ProxyClient.connect(config: ProxyConfig(address: "127.0.0.1", port: server.port, bonDriver: "BonDriver_Mock.dll"))
        let errors = Errors()
        client.errorHandler = { errors.add($0) }
        client.requestTimeout = 0.3
        try client.openTuner()
        client.purgeTsStream()
        #expect(errors.all.count == 1)
        if case .timeout = errors.all.first {} else { Issue.record("expected a timeout, got \(errors.all)") }
        #expect(throws: BonDriverError.self) { _ = try client.setChannel(space: 0, channel: 0) }
        client.release()
        #expect(errors.all.count == 1)
    }

    @Test func releaseIsQuietAndIdempotent() throws {
        let server = try MockProxyServer()
        server.start()
        defer { server.stop() }
        let client = try ProxyClient.connect(config: ProxyConfig(address: "127.0.0.1", port: server.port, bonDriver: "BonDriver_Mock.dll"))
        let errors = Errors()
        client.errorHandler = { errors.add($0) }
        try client.openTuner()
        client.release() // the server closes the connection on Release: not an error
        client.release()
        Thread.sleep(forTimeInterval: 0.1)
        #expect(errors.all.isEmpty)
    }

    @Test func hugeConnectTimeoutDoesNotTrap() {
        // CONNECT_TIMEOUT comes from a user's .ini; milliseconds must fit an Int32.
        #expect(throws: BonDriverError.self) {
            _ = try TCPSocket.connect(host: "127.0.0.1", port: 9, timeout: 1e12)
        }
    }

    @Test func garbagePacketLengthIsRejected() throws {
        // 0xFFFFFFFF does not fit a 32-bit Int: it must be refused, not converted.
        for length: [UInt8] in [[0xFF, 0xFF, 0xFF, 0xFF], [0x80, 0, 0, 0], [0, 0, 0x10, 0x01]] {
            var fds: [Int32] = [-1, -1]
            #if canImport(Darwin)
            let type = SOCK_STREAM
            #else
            let type = Int32(SOCK_STREAM)
            #endif
            try #require(socketpair(AF_UNIX, type, 0, &fds) == 0)
            let reader = TCPSocket(fd: fds[0]), writer = TCPSocket(fd: fds[1])
            defer { reader.close(); writer.close() }
            try writer.send(Data([ProxyPacket.syncByte, 0, 0, 0] + length))
            #expect(throws: BonDriverError.self) { _ = try reader.readPacket(maxBody: 4096) }
        }
    }

    @Test func channelLocked() throws {
        let server = try MockProxyServer()
        server.lockedChannel = true
        server.start()
        defer { server.stop() }
        let client = try ProxyClient.connect(config: ProxyConfig(address: "127.0.0.1", port: server.port, bonDriver: "BonDriver_Mock.dll"))
        try client.openTuner()
        #expect(try client.setChannel(space: 0, channel: 0) == .locked)
        client.release()
    }
}

final class Received: @unchecked Sendable {
    private let lock = NSLock()
    private var total = 0
    func add(_ d: Data) { lock.lock(); total += d.count; lock.unlock() }
    var count: Int { lock.lock(); defer { lock.unlock() }; return total }
}

final class Errors: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [BonDriverError] = []
    func add(_ e: BonDriverError) { lock.lock(); list.append(e); lock.unlock() }
    var all: [BonDriverError] { lock.lock(); defer { lock.unlock() }; return list }
}
