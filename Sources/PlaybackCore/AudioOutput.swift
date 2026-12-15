import CoreSupport
#if canImport(Darwin)
import Darwin
#elseif canImport(Android)
import Android
#endif

/// Fills `frames` interleaved stereo float frames. Called on the output's own (real-time) thread.
public typealias AudioRender = (_ buffer: UnsafeMutablePointer<Float>, _ frames: Int) -> Void

/// A stereo float audio output that pulls its samples (AAudio on Android). `AudioClockPresenter`
/// runs its clock on the output's timestamps.
public protocol AudioOutput: AnyObject {
    /// Opens and starts the output at `sampleRate` Hz. False when it could not be opened.
    func start(sampleRate: Int, render: @escaping AudioRender) -> Bool
    /// Stops and closes it; no `render` call is running or follows when this returns.
    func stop()
    /// The frame (counted from 0 over all rendered frames) heard at monotonic time `nanoseconds`,
    /// or nil until the output can tell.
    func timestamp() -> (frame: Int64, nanoseconds: Int64)?
    /// The output stopped on its own (device disconnected, route change): start a new one.
    var isDisconnected: Bool { get }
}

/// An output that plays nothing and pulls samples in real time from its own thread: the clock for
/// devices without a usable audio output (some emulators) and for tests.
public final class SilentAudioOutput: AudioOutput, @unchecked Sendable {
    private let lock = Lock()
    private var running = false
    private var rendered: Int64 = 0
    private var renderedAt: Int64 = 0
    private let stopped = Condition()
    private var threadDone = true

    public init() {}

    public func start(sampleRate: Int, render: @escaping AudioRender) -> Bool {
        lock.withLock {
            running = true
            rendered = 0
            renderedAt = monotonicNanoseconds()
        }
        stopped.lock(); threadDone = false; stopped.unlock()
        let chunk = max(sampleRate / 100, 1) // 10 ms
        let thread = WorkerThread(name: "silent audio out", highPriority: true) { [self] in
            let buffer = UnsafeMutablePointer<Float>.allocate(capacity: chunk * 2)
            defer { buffer.deallocate() }
            let start = monotonicNanoseconds()
            var done: Int64 = 0
            while lock.withLock({ running }) {
                let now = monotonicNanoseconds()
                let due = (now - start) * Int64(sampleRate) / 1_000_000_000
                while done < due {
                    let n = Int(min(Int64(chunk), due - done))
                    render(buffer, n)
                    done += Int64(n)
                }
                // Frame `due` is played at `now`; the time after rendering would put the clock
                // back by however long rendering took.
                lock.withLock { rendered = done; renderedAt = now }
                WorkerThread.sleep(seconds: 0.005)
            }
            stopped.lock(); threadDone = true; stopped.broadcast(); stopped.unlock()
        }
        thread.start()
        return true
    }

    public func stop() {
        lock.withLock { running = false }
        stopped.lock()
        while !threadDone { stopped.wait() }
        stopped.unlock()
    }

    public func timestamp() -> (frame: Int64, nanoseconds: Int64)? {
        lock.withLock { running ? (rendered, renderedAt) : nil }
    }

    public var isDisconnected: Bool { false }
}
