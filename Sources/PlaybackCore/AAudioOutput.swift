#if canImport(CAAudio)
import CAAudio
import CoreSupport

/// Android's AAudio output: a shared, callback-driven stereo float stream for media.
public final class AAudioOutput: AudioOutput, @unchecked Sendable {
    private var stream: OpaquePointer?
    private var render: AudioRender?
    private var channels = 2
    private let lock = Lock()
    private var disconnected = false

    public init() {}

    deinit { stop() }

    public func start(sampleRate: Int, render: @escaping AudioRender) -> Bool {
        stop()
        self.render = render
        lock.withLock { disconnected = false }
        var builder: OpaquePointer?
        guard AAudio_createStreamBuilder(&builder) == AAUDIO_OK, let builder else { return false }
        defer { AAudioStreamBuilder_delete(builder) }
        AAudioStreamBuilder_setDirection(builder, aaudio_direction_t(AAUDIO_DIRECTION_OUTPUT))
        AAudioStreamBuilder_setSharingMode(builder, aaudio_sharing_mode_t(AAUDIO_SHARING_MODE_SHARED))
        // The legacy (non-MMAP) path resamples to the device rate, so any stream rate works.
        AAudioStreamBuilder_setPerformanceMode(builder, aaudio_performance_mode_t(AAUDIO_PERFORMANCE_MODE_NONE))
        AAudioStreamBuilder_setSampleRate(builder, Int32(sampleRate))
        AAudioStreamBuilder_setChannelCount(builder, 2)
        AAudioStreamBuilder_setFormat(builder, aaudio_format_t(AAUDIO_FORMAT_PCM_FLOAT))
        AAudioStreamBuilder_setUsage(builder, aaudio_usage_t(AAUDIO_USAGE_MEDIA))
        AAudioStreamBuilder_setContentType(builder, aaudio_content_type_t(AAUDIO_CONTENT_TYPE_MOVIE))
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        AAudioStreamBuilder_setDataCallback(builder, { _, ctx, data, frames in
            guard let ctx else { return aaudio_data_callback_result_t(AAUDIO_CALLBACK_RESULT_CONTINUE) }
            let me = Unmanaged<AAudioOutput>.fromOpaque(ctx).takeUnretainedValue()
            me.fill(data.assumingMemoryBound(to: Float.self), Int(frames))
            return aaudio_data_callback_result_t(AAUDIO_CALLBACK_RESULT_CONTINUE)
        }, ctx)
        // Called on another thread when the stream dies (AAUDIO_ERROR_DISCONNECTED: headphones,
        // Bluetooth, a new default device). The stream may not be closed here: the presenter opens
        // a new one on its next audio.
        AAudioStreamBuilder_setErrorCallback(builder, { _, ctx, _ in
            guard let ctx else { return }
            let me = Unmanaged<AAudioOutput>.fromOpaque(ctx).takeUnretainedValue()
            me.lock.withLock { me.disconnected = true }
        }, ctx)
        var s: OpaquePointer?
        guard AAudioStreamBuilder_openStream(builder, &s) == AAUDIO_OK, let s else { return false }
        channels = Int(AAudioStream_getChannelCount(s))
        guard AAudioStream_getSampleRate(s) == Int32(sampleRate), channels >= 1,
              AAudioStream_getFormat(s) == aaudio_format_t(AAUDIO_FORMAT_PCM_FLOAT) else {
            AAudioStream_close(s)
            return false
        }
        guard AAudioStream_requestStart(s) == AAUDIO_OK else {
            AAudioStream_close(s)
            return false
        }
        lock.withLock { stream = s }
        return true
    }

    /// The data callback: the stream is stereo as requested; anything else gets the left/right pair.
    private func fill(_ data: UnsafeMutablePointer<Float>, _ frames: Int) {
        guard let render else { data.update(repeating: 0, count: frames * channels); return }
        if channels == 2 { render(data, frames); return }
        // Not expected (stereo was requested); render in place and spread out from the back.
        let stereo = UnsafeMutablePointer<Float>.allocate(capacity: frames * 2)
        defer { stereo.deallocate() }
        render(stereo, frames)
        for i in 0..<frames {
            for c in 0..<channels {
                data[i * channels + c] = c < 2 ? stereo[i * 2 + c] : 0
            }
            if channels == 1 { data[i] = (stereo[i * 2] + stereo[i * 2 + 1]) / 2 }
        }
    }

    public func stop() {
        let s = lock.withLock { () -> OpaquePointer? in
            defer { stream = nil }
            return stream
        }
        guard let s else { return }
        AAudioStream_requestStop(s)
        AAudioStream_close(s) // waits for a running callback
    }

    public func timestamp() -> (frame: Int64, nanoseconds: Int64)? {
        lock.lock(); defer { lock.unlock() }
        guard let stream else { return nil }
        var frame: Int64 = 0, ns: Int64 = 0
        if AAudioStream_getTimestamp(stream, CLOCK_MONOTONIC, &frame, &ns) == AAUDIO_OK {
            return (frame, ns)
        }
        // No presentation timestamp yet (right after the start, or not supported): the frames
        // the device has read, which is a little ahead of what is heard.
        let read = AAudioStream_getFramesRead(stream)
        return read > 0 ? (read, monotonicNanoseconds()) : nil
    }

    public var isDisconnected: Bool { lock.withLock { disconnected } }
}
#endif
