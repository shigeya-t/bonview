#if canImport(Darwin)
import Darwin
#elseif canImport(Android)
import Android
#endif

/// A detached thread running one closure (in place of Foundation's `Thread`, which Android's
/// FoundationEssentials lacks). Used for the blocking socket readers.
public final class WorkerThread: @unchecked Sendable {
    private let name: String
    private let highPriority: Bool
    private var body: (@Sendable () -> Void)?
    private let lock = Lock()
    private var running: pthread_t?

    /// `highPriority`: user-interactive QoS on Darwin (the TS receivers); ignored elsewhere.
    public init(name: String, highPriority: Bool = false, _ body: @escaping @Sendable () -> Void) {
        self.name = name
        self.highPriority = highPriority
        self.body = body
    }

    /// Starts the thread (once). The thread keeps this object alive until the closure returns.
    public func start() {
        var attr = pthread_attr_t()
        pthread_attr_init(&attr)
        defer { pthread_attr_destroy(&attr) }
        pthread_attr_setdetachstate(&attr, Int32(PTHREAD_CREATE_DETACHED))
        #if canImport(Darwin)
        if highPriority { pthread_attr_set_qos_class_np(&attr, QOS_CLASS_USER_INTERACTIVE, 0) }
        #endif
        let box = Unmanaged.passRetained(self).toOpaque()
        #if canImport(Darwin)
        var tid: pthread_t?
        let rc = pthread_create(&tid, &attr, { WorkerThread.entry($0) }, box)
        #else
        var tid = pthread_t()
        let rc = pthread_create(&tid, &attr, { WorkerThread.entry($0!) }, box)
        #endif
        precondition(rc == 0, "pthread_create failed (\(rc))")
    }

    /// True when called on this thread.
    public var isCurrent: Bool {
        lock.withLock {
            guard let running else { return false }
            return pthread_equal(running, pthread_self()) != 0
        }
    }

    private static func entry(_ box: UnsafeMutableRawPointer) -> UnsafeMutableRawPointer? {
        let me = Unmanaged<WorkerThread>.fromOpaque(box).takeRetainedValue()
        #if canImport(Darwin)
        pthread_setname_np(me.name)
        #else
        // Linux/Android thread names are at most 15 bytes.
        var bytes = Array(me.name.utf8.prefix(15))
        while !bytes.isEmpty, String(validating: bytes, as: UTF8.self) == nil { bytes.removeLast() }
        pthread_setname_np(pthread_self(), String(decoding: bytes, as: UTF8.self))
        #endif
        let body = me.lock.withLock { () -> (@Sendable () -> Void)? in
            me.running = pthread_self()
            defer { me.body = nil }
            return me.body
        }
        body?()
        me.lock.withLock { me.running = nil }
        return nil
    }

    /// Blocks the calling thread (in place of `Thread.sleep(forTimeInterval:)`).
    public static func sleep(seconds: Double) {
        guard seconds > 0 else { return }
        let whole = seconds.rounded(.down)
        var request = timespec(tv_sec: Int(whole), tv_nsec: Int((seconds - whole) * 1_000_000_000))
        var remaining = timespec()
        while nanosleep(&request, &remaining) != 0 && errno == EINTR { request = remaining }
    }
}
