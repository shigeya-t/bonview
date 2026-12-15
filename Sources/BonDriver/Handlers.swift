import CoreSupport
#if canImport(Darwin)
import Foundation
#else
import FoundationEssentials
#endif

/// A client's `tsHandler` / `errorHandler`: called on its receive thread, settable from any thread.
final class DriverHandlers: @unchecked Sendable {
    private let lock = Lock()
    private var _ts: ((Data) -> Void)?
    private var _error: ((BonDriverError) -> Void)?

    var ts: ((Data) -> Void)? {
        get { lock.withLock { _ts } }
        set { lock.withLock { _ts = newValue } }
    }
    var error: ((BonDriverError) -> Void)? {
        get { lock.withLock { _error } }
        set { lock.withLock { _error = newValue } }
    }
}

/// Where a driver's TS goes, switched without touching `tsHandler` while it streams: the driver
/// reads its handler on the receive thread, so the apps set it once to `feed` and switch here
/// between the player and a channel scan.
public final class TSRouter: @unchecked Sendable {
    private let lock = Lock()
    private var target: ((Data) -> Void)?

    public init() {}

    public func set(_ target: @escaping (Data) -> Void) { lock.withLock { self.target = target } }

    public func feed(_ data: Data) {
        let t = lock.withLock { target }
        t?(data)
    }
}

/// The `KEY=value` lines of a BonDriver `.ini` / `.conf` file, keys upper-cased. `[SECTION]`
/// headers and `;` / `#` comments are ignored, the first occurrence of each key wins and a value
/// in matching double or single quotes loses them, as with Windows' GetPrivateProfileString.
enum INIValues {
    static func parse(_ text: String) -> [String: String] {
        var values: [String: String] = [:]
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingWhitespace()
            if line.isEmpty || line.hasPrefix(";") || line.hasPrefix("#") || line.hasPrefix("[") { continue }
            guard let eq = line.firstIndex(of: "=") else { continue }
            let key = line[..<eq].trimmingWhitespace().uppercased()
            var value = line[line.index(after: eq)...].trimmingWhitespace()
            if value.count >= 2, let q = value.first, q == "\"" || q == "'", value.last == q {
                value = String(value.dropFirst().dropLast())
            }
            if values[key] == nil { values[key] = value }
        }
        return values
    }
}
