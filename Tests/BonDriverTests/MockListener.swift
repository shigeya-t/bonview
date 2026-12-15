#if canImport(Darwin)
import Darwin
#elseif canImport(Android)
import Android
#endif
import Foundation

/// The listening socket of a mock server on 127.0.0.1 (a free port).
///
/// `stop()` never blocks. On Darwin, `close()` of a socket waits for the calls in progress on it,
/// and an `accept()` that a thread enters just as the close begins is not woken, so closing it from
/// the test thread can hang both forever (seen under load, when the server thread comes back to
/// `accept()` right after a client left). Instead `stop()` wakes a waiting `accept()` with a
/// connection of its own, and the accepting thread closes the socket as it leaves.
final class MockListener: @unchecked Sendable {
    let port: UInt16
    private let fd: Int32
    private let lock = NSLock()
    private var stopping = false
    private var closed = false
    /// A thread is in (or about to enter) `accept()`; it closes the socket if stopped meanwhile.
    private var accepting = false

    init() {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &on, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        addr.sin_port = 0
        _ = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        listen(fd, 4)
        var bound = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &bound) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &len) } }
        self.fd = fd
        port = UInt16(bigEndian: bound.sin_port)
    }

    /// The next client connection, or nil once stopped.
    func next() -> Int32? {
        lock.lock()
        if stopping { lock.unlock(); return nil }
        accepting = true
        lock.unlock()
        let client = accept(fd, nil, nil)
        lock.lock()
        accepting = false
        let stop = stopping
        if stop { closeLocked() }
        lock.unlock()
        if stop || client < 0 {
            if client >= 0 { close(client) }
            return nil
        }
        return client
    }

    func stop() {
        lock.lock()
        stopping = true
        let wake = accepting
        if !wake { closeLocked() }
        lock.unlock()
        guard wake else { return }
        // Connect so that accept() returns; the accepting thread then closes the socket.
        let s = socket(AF_INET, SOCK_STREAM, 0)
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        addr.sin_port = port.bigEndian
        _ = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(s, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        close(s)
    }

    private func closeLocked() {
        guard !closed else { return }
        closed = true
        close(fd)
    }
}
