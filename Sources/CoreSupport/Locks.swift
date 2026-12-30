#if canImport(Darwin)
import Darwin
import Foundation
#elseif canImport(Android)
import Android
import FoundationEssentials
#endif

// Locks for the core modules, which use FoundationEssentials on Android (no NSLock / NSCondition
// there: those come with the full Foundation and its ICU data, tens of MB in an APK). The same
// pthread-based implementation is used on every platform so the macOS tests exercise it.

/// A non-recursive mutex (like NSLock).
public final class Lock: @unchecked Sendable {
    fileprivate let mutex = UnsafeMutablePointer<pthread_mutex_t>.allocate(capacity: 1)

    public init() { pthread_mutex_init(mutex, nil) }

    deinit {
        pthread_mutex_destroy(mutex)
        mutex.deallocate()
    }

    public func lock() { pthread_mutex_lock(mutex) }
    public func unlock() { pthread_mutex_unlock(mutex) }

    public func withLock<T>(_ body: () throws -> T) rethrows -> T {
        lock()
        defer { unlock() }
        return try body()
    }
}

/// A mutex the owning thread may lock again (like NSRecursiveLock).
public final class RecursiveLock: @unchecked Sendable {
    private let mutex = UnsafeMutablePointer<pthread_mutex_t>.allocate(capacity: 1)

    public init() {
        var attr = pthread_mutexattr_t()
        pthread_mutexattr_init(&attr)
        pthread_mutexattr_settype(&attr, Int32(PTHREAD_MUTEX_RECURSIVE))
        pthread_mutex_init(mutex, &attr)
        pthread_mutexattr_destroy(&attr)
    }

    deinit {
        pthread_mutex_destroy(mutex)
        mutex.deallocate()
    }

    public func lock() { pthread_mutex_lock(mutex) }
    public func unlock() { pthread_mutex_unlock(mutex) }
}

/// A mutex with a condition variable (like NSCondition): `wait` must be called with it locked.
public final class Condition: @unchecked Sendable {
    private let lockImpl = Lock()
    private let cond = UnsafeMutablePointer<pthread_cond_t>.allocate(capacity: 1)

    public init() { pthread_cond_init(cond, nil) }

    deinit {
        pthread_cond_destroy(cond)
        cond.deallocate()
    }

    public func lock() { lockImpl.lock() }
    public func unlock() { lockImpl.unlock() }
    public func signal() { pthread_cond_signal(cond) }
    public func broadcast() { pthread_cond_broadcast(cond) }

    /// Waits for a signal (or a spurious wakeup: callers re-check their predicate).
    public func wait() { pthread_cond_wait(cond, lockImpl.mutex) }

    /// Waits for a signal until `deadline` (wall-clock time, as pthread's default condition clock).
    /// Returns false once the deadline has passed, true when woken earlier.
    public func wait(until deadline: Date) -> Bool {
        let t = max(deadline.timeIntervalSince1970, 0)
        let seconds = t.rounded(.down)
        var ts = timespec(tv_sec: Int(clamping: Int64(seconds)), tv_nsec: Int((t - seconds) * 1_000_000_000))
        return pthread_cond_timedwait(cond, lockImpl.mutex, &ts) != ETIMEDOUT
    }
}
