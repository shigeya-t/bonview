#if os(Android)
import Android
import CFFmpeg
import CoreSupport
import PlaybackCore

// The C ABI behind CBonViewJNI/jni.c (declared in bonview_jni.h).
//
// A session handle is a number from `Sessions`, never a pointer: the app may still call in after
// `destroy` (the GL thread draws until its surface goes, a media button arrives late), and such a
// call must find nothing rather than freed memory. Handles are never reused, and each call holds a
// strong reference while it runs, so a `destroy` on another thread can't free the session under it.

private enum Sessions {
    private static let lock = Lock()
    nonisolated(unsafe) private static var table: [Int64: Session] = [:]
    nonisolated(unsafe) private static var last: Int64 = 0

    static func add(_ s: Session) -> Int64 {
        lock.withLock {
            last += 1
            table[last] = s
            return last
        }
    }

    static func get(_ handle: Int64) -> Session? { lock.withLock { table[handle] } }

    static func remove(_ handle: Int64) -> Session? { lock.withLock { table.removeValue(forKey: handle) } }
}

private func session(_ handle: Int64) -> Session? { Sessions.get(handle) }

private func bytes(_ p: UnsafePointer<CChar>?, _ length: Int) -> [UInt8]? {
    guard let p, length >= 0 else { return nil }
    return Array(UnsafeRawBufferPointer(start: p, count: length))
}

/// Swift bytes → a malloc'd buffer the C side frees.
private func mallocCopy(_ bytes: [UInt8]?, _ length: UnsafeMutablePointer<Int>?) -> UnsafeMutablePointer<CChar>? {
    guard let bytes, let out = malloc(max(bytes.count, 1)) else { return nil }
    bytes.withUnsafeBytes { if let base = $0.baseAddress { out.copyMemory(from: base, byteCount: bytes.count) } }
    length?.pointee = bytes.count
    return out.assumingMemoryBound(to: CChar.self)
}

@_cdecl("bv_session_create")
public func bv_session_create(_ storage: UnsafePointer<CChar>?, _ length: Int) -> Int64 {
    let dir = String(decoding: bytes(storage, length) ?? [], as: UTF8.self)
    return Sessions.add(Session(storage: dir))
}

@_cdecl("bv_session_destroy")
public func bv_session_destroy(_ handle: Int64) {
    // Later calls with this handle do nothing; the session goes once calls still running return.
    Sessions.remove(handle)?.disconnect()
}

@_cdecl("bv_session_connect")
public func bv_session_connect(_ handle: Int64, _ json: UnsafePointer<CChar>?, _ length: Int) {
    guard let json = bytes(json, length) else { return }
    session(handle)?.connect(json)
}

@_cdecl("bv_session_disconnect")
public func bv_session_disconnect(_ handle: Int64) {
    session(handle)?.disconnect()
}

/// Plays a recorded TS from `fd` (owned by the session from now on); `name` (UTF-8) is shown.
@_cdecl("bv_session_play_file")
public func bv_session_play_file(_ handle: Int64, _ fd: Int32, _ name: UnsafePointer<CChar>?, _ length: Int) {
    guard fd >= 0 else { return }
    guard let s = session(handle) else {
        close(fd)
        return
    }
    s.playFile(fd: fd, name: String(decoding: bytes(name, length) ?? [], as: UTF8.self))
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

@_cdecl("bv_session_select_caption_language")
public func bv_session_select_caption_language(_ handle: Int64, _ index: Int32) {
    session(handle)?.selectCaptionLanguage(max(0, Int(index)))
}

@_cdecl("bv_session_set_dual_mono")
public func bv_session_set_dual_mono(_ handle: Int64, _ mode: Int32) {
    session(handle)?.setDualMono(DualMonoMode(rawValue: mode) ?? .both)
}

/// 0 off, 1 29.97p (one frame per frame), 2 59.94p (one frame per field).
@_cdecl("bv_session_set_deinterlace")
public func bv_session_set_deinterlace(_ handle: Int64, _ mode: Int32) {
    let modes: [DeinterlaceMode] = [.off, .frameRate, .fieldRate]
    session(handle)?.setDeinterlace(modes.indices.contains(Int(mode)) ? modes[Int(mode)] : .fieldRate)
}

/// Stop decoding video while nothing shows it (in the background); audio and captions go on.
@_cdecl("bv_session_set_video_enabled")
public func bv_session_set_video_enabled(_ handle: Int64, _ on: Bool) {
    session(handle)?.setVideoEnabled(on)
}

/// Controls the recorded TS that is open: `command` is a `FileCommand`, `value` its seconds or direction.
@_cdecl("bv_session_file_control")
public func bv_session_file_control(_ handle: Int64, _ command: Int32, _ value: Double) {
    guard let command = FileCommand(rawValue: command), value.isFinite else { return }
    session(handle)?.controlFile(command, value: value)
}

@_cdecl("bv_session_captions")
public func bv_session_captions(_ handle: Int64, _ length: UnsafeMutablePointer<Int>?) -> UnsafeMutablePointer<CChar>? {
    mallocCopy(session(handle)?.captionsJSON(), length)
}

/// The PNG of a service's broadcaster logo; `onid` < 0: any network.
@_cdecl("bv_session_logo")
public func bv_session_logo(_ handle: Int64, _ onid: Int32, _ sid: Int32,
                            _ length: UnsafeMutablePointer<Int>?) -> UnsafeMutablePointer<CChar>? {
    guard (0...0xFFFF).contains(sid), onid <= 0xFFFF else { return nil }
    let network: UInt16? = onid >= 0 ? UInt16(onid) : nil
    return mallocCopy(session(handle)?.logos.png(originalNetworkID: network, serviceID: UInt16(sid)), length)
}

@_cdecl("bv_session_set_volume")
public func bv_session_set_volume(_ handle: Int64, _ volume: Float, _ muted: Bool) {
    session(handle)?.setVolume(min(max(volume, 0), 1), muted: muted)
}

@_cdecl("bv_session_state")
public func bv_session_state(_ handle: Int64, _ since: Int64, _ length: UnsafeMutablePointer<Int>?) -> UnsafeMutablePointer<CChar>? {
    mallocCopy(session(handle)?.stateJSON(since: since), length)
}

@_cdecl("bv_session_start_scan")
public func bv_session_start_scan(_ handle: Int64, _ spaces: UnsafePointer<Int32>?, _ count: Int) {
    guard let spaces, count > 0 else { return }
    let list = UnsafeBufferPointer(start: spaces, count: count).filter { $0 >= 0 }.map { UInt32($0) }
    session(handle)?.startScan(spaces: list)
}

@_cdecl("bv_session_cancel_scan")
public func bv_session_cancel_scan(_ handle: Int64) {
    session(handle)?.cancelScan()
}

@_cdecl("bv_session_set_channels")
public func bv_session_set_channels(_ handle: Int64, _ json: UnsafePointer<CChar>?, _ length: Int) {
    guard let json = bytes(json, length) else { return }
    session(handle)?.setChannels(json)
}

@_cdecl("bv_session_start_epg_grab")
public func bv_session_start_epg_grab(_ handle: Int64, _ json: UnsafePointer<CChar>?, _ length: Int) {
    guard let json = bytes(json, length) else { return }
    session(handle)?.startEPGGrab(json)
}

@_cdecl("bv_session_cancel_epg_grab")
public func bv_session_cancel_epg_grab(_ handle: Int64) {
    session(handle)?.cancelEPGGrab()
}

@_cdecl("bv_session_clear_epg")
public func bv_session_clear_epg(_ handle: Int64) {
    session(handle)?.clearEPG()
}

@_cdecl("bv_session_epg_query")
public func bv_session_epg_query(_ handle: Int64, _ json: UnsafePointer<CChar>?, _ length: Int,
                                 _ outLength: UnsafeMutablePointer<Int>?) -> UnsafeMutablePointer<CChar>? {
    guard let json = bytes(json, length) else { return nil }
    return mallocCopy(session(handle)?.guide.query(json), outLength)
}

@_cdecl("bv_session_gl_reset")
public func bv_session_gl_reset(_ handle: Int64) {
    session(handle)?.glReset()
}

@_cdecl("bv_session_gl_draw")
public func bv_session_gl_draw(_ handle: Int64, _ width: Int32, _ height: Int32) {
    session(handle)?.glDraw(width: width, height: height)
}

/// A server settings file (`{text, fileName}` JSON) read as `ServerConfigFile.Result` JSON.
@_cdecl("bv_parse_server_config")
public func bv_parse_server_config(_ json: UnsafePointer<CChar>?, _ length: Int,
                                   _ outLength: UnsafeMutablePointer<Int>?) -> UnsafeMutablePointer<CChar>? {
    guard let json = bytes(json, length) else { return nil }
    return mallocCopy(ServerConfigFile.parse(json), outLength)
}

/// A service name (UTF-8) → `{homepage?, search?}` JSON (StationLinks.swift).
@_cdecl("bv_station_links")
public func bv_station_links(_ name: UnsafePointer<CChar>?, _ length: Int,
                             _ outLength: UnsafeMutablePointer<Int>?) -> UnsafeMutablePointer<CChar>? {
    guard let name = bytes(name, length) else { return nil }
    return mallocCopy(StationLinks.links(name), outLength)
}

@_cdecl("bv_ffmpeg_version")
public func bv_ffmpeg_version() -> UnsafePointer<CChar>? {
    tv_ffmpeg_version()
}
#endif
