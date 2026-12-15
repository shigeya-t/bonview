#if os(Android)
import Android
import CFFmpeg
import PlaybackCore

// The C ABI behind CBonViewJNI/jni.c (declared in bonview_jni.h). A session handle is a retained
// `Session` pointer.

private func session(_ handle: Int64) -> Session? {
    guard let p = UnsafeRawPointer(bitPattern: Int(handle)) else { return nil }
    return Unmanaged<Session>.fromOpaque(p).takeUnretainedValue()
}

@_cdecl("bv_session_create")
public func bv_session_create() -> Int64 {
    Int64(Int(bitPattern: Unmanaged.passRetained(Session()).toOpaque()))
}

@_cdecl("bv_session_destroy")
public func bv_session_destroy(_ handle: Int64) {
    guard let p = UnsafeRawPointer(bitPattern: Int(handle)) else { return }
    let s = Unmanaged<Session>.fromOpaque(p)
    s.takeUnretainedValue().disconnect()
    s.release()
}

@_cdecl("bv_session_connect")
public func bv_session_connect(_ handle: Int64, _ json: UnsafePointer<CChar>?, _ length: Int) {
    guard let json else { return }
    let bytes = Array(UnsafeRawBufferPointer(start: json, count: length))
    session(handle)?.connect(bytes)
}

@_cdecl("bv_session_disconnect")
public func bv_session_disconnect(_ handle: Int64) {
    session(handle)?.disconnect()
}

@_cdecl("bv_session_tune")
public func bv_session_tune(_ handle: Int64, _ space: Int32, _ channel: Int32, _ service: Int32) {
    guard space >= 0, channel >= 0 else { return }
    session(handle)?.tune(space: UInt32(space), channel: UInt32(channel),
                          service: (0...0xFFFF).contains(service) ? UInt16(service) : nil)
}

@_cdecl("bv_session_select_service")
public func bv_session_select_service(_ handle: Int64, _ service: Int32) {
    guard (0...0xFFFF).contains(service) else { return }
    session(handle)?.selectService(UInt16(service))
}

@_cdecl("bv_session_select_audio")
public func bv_session_select_audio(_ handle: Int64, _ index: Int32) {
    session(handle)?.selectAudio(max(0, Int(index)))
}

@_cdecl("bv_session_set_volume")
public func bv_session_set_volume(_ handle: Int64, _ volume: Float, _ muted: Bool) {
    session(handle)?.setVolume(min(max(volume, 0), 1), muted: muted)
}

@_cdecl("bv_session_state")
public func bv_session_state(_ handle: Int64, _ since: Int64, _ length: UnsafeMutablePointer<Int>?) -> UnsafeMutablePointer<CChar>? {
    guard let bytes = session(handle)?.stateJSON(since: since), let out = malloc(max(bytes.count, 1)) else { return nil }
    bytes.withUnsafeBytes { out.copyMemory(from: $0.baseAddress!, byteCount: bytes.count) }
    length?.pointee = bytes.count
    return out.assumingMemoryBound(to: CChar.self)
}

@_cdecl("bv_session_gl_reset")
public func bv_session_gl_reset(_ handle: Int64) {
    session(handle)?.glReset()
}

@_cdecl("bv_session_gl_draw")
public func bv_session_gl_draw(_ handle: Int64, _ width: Int32, _ height: Int32) {
    session(handle)?.glDraw(width: width, height: height)
}

@_cdecl("bv_ffmpeg_version")
public func bv_ffmpeg_version() -> UnsafePointer<CChar>? {
    tv_ffmpeg_version()
}
#endif
