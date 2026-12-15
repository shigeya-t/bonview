#if canImport(Darwin)
import Darwin
#elseif canImport(Android)
import Android
#endif

/// Seconds on the monotonic clock (CLOCK_MONOTONIC: not changed by wall-clock adjustments; the
/// clock Android's AAudio timestamps use). In place of `ProcessInfo.systemUptime`.
public func monotonicSeconds() -> Double {
    Double(monotonicNanoseconds()) / 1e9
}

/// Nanoseconds on the monotonic clock.
public func monotonicNanoseconds() -> Int64 {
    var ts = timespec()
    clock_gettime(CLOCK_MONOTONIC, &ts)
    return Int64(ts.tv_sec) * 1_000_000_000 + Int64(ts.tv_nsec)
}
