#if canImport(Darwin)
import Darwin
import Foundation
#elseif canImport(Android)
import Android
import FoundationEssentials
#endif

/// A recorded TS being read, by descriptor: Android's file picker gives nothing else.
public final class TSFile: @unchecked Sendable {
    public struct ReadError: Error, CustomStringConvertible {
        let code: Int32
        public var description: String { "ファイルを読めません: \(String(cString: strerror(code)))" }
    }

    private let fd: Int32
    private let onClose: (@Sendable () -> Void)?
    /// nil when it can only be read from start to end (a pipe: files some apps provide on Android).
    public let size: Int64?

    /// Closes `fd` when it goes away, then calls `onClose`.
    public init(owning fd: Int32, onClose: (@Sendable () -> Void)? = nil) {
        self.fd = fd
        self.onClose = onClose
        #if canImport(Android)
        let end = lseek64(fd, 0, SEEK_END) // off_t has 32 bits on armeabi-v7a
        #else
        let end = lseek(fd, 0, SEEK_END)
        #endif
        size = end >= 0 ? Int64(end) : nil
    }

    deinit {
        close(fd)
        onClose?()
    }

    /// Up to `count` bytes at `offset` (ignored when `size` is nil: the next ones). Empty at the end.
    public func read(at offset: Int64, count: Int) throws -> Data {
        var data = Data(count: count)
        while true {
            let n = data.withUnsafeMutableBytes { buf -> Int in
                #if canImport(Android)
                size == nil ? Android.read(fd, buf.baseAddress!, count) : pread64(fd, buf.baseAddress!, count, offset)
                #else
                size == nil ? Darwin.read(fd, buf.baseAddress!, count) : pread(fd, buf.baseAddress!, count, offset)
                #endif
            }
            if n < 0 {
                if errno == EINTR { continue }
                throw ReadError(code: errno)
            }
            data.removeLast(count - n)
            return data
        }
    }
}
