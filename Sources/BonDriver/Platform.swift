#if canImport(Darwin)
import Darwin
#elseif canImport(Android)
import Android
#endif

/// The few BSD-socket calls whose names clash with `TCPSocket` methods, and the socket options
/// that differ between Darwin and Android (Bionic), in one place.
enum Sys {
    #if canImport(Darwin)
    /// Darwin has no MSG_NOSIGNAL; SO_NOSIGPIPE is set on the socket instead.
    static let sendFlags: Int32 = 0
    static let tcpKeepIdle = TCP_KEEPALIVE
    #else
    /// Linux/Android have no SO_NOSIGPIPE; each send asks not to raise SIGPIPE.
    static let sendFlags = Int32(MSG_NOSIGNAL)
    static let tcpKeepIdle = TCP_KEEPIDLE
    #endif

    #if canImport(Android) && _pointerBitWidth(_32)
    // Here the names are conditional macros Swift can't import. Bionic's 32-bit time_t is a long,
    // which makes them the _OLD options.
    static let sendTimeout = SO_SNDTIMEO_OLD
    static let receiveTimeout = SO_RCVTIMEO_OLD
    #else
    static let sendTimeout = SO_SNDTIMEO
    static let receiveTimeout = SO_RCVTIMEO
    #endif

    /// Suppress SIGPIPE for the whole socket where the platform supports it (Darwin).
    static func disableSigpipe(_ fd: Int32) {
        #if canImport(Darwin)
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        #endif
    }

    static func connect(_ fd: Int32, _ addr: UnsafePointer<sockaddr>!, _ len: socklen_t) -> Int32 {
        #if canImport(Darwin)
        Darwin.connect(fd, addr, len)
        #else
        Android.connect(fd, addr, len)
        #endif
    }

    static func send(_ fd: Int32, _ buf: UnsafeRawPointer, _ count: Int) -> Int {
        #if canImport(Darwin)
        Darwin.send(fd, buf, count, sendFlags)
        #else
        Android.send(fd, buf, count, sendFlags)
        #endif
    }

    static func shutdown(_ fd: Int32) {
        #if canImport(Darwin)
        _ = Darwin.shutdown(fd, SHUT_RDWR)
        #else
        _ = Android.shutdown(fd, Int32(SHUT_RDWR))
        #endif
    }

    static func close(_ fd: Int32) {
        #if canImport(Darwin)
        _ = Darwin.close(fd)
        #else
        _ = Android.close(fd)
        #endif
    }
}
