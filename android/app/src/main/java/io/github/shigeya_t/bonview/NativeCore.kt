package io.github.shigeya_t.bonview

/**
 * The native library (libBonViewJNI.so, android/native): the Swift core shared with the Apple apps.
 * The methods are registered by name in JNI_OnLoad (CBonViewJNI/jni.c). Text crosses as UTF-8 bytes.
 */
object NativeCore {
  init {
    System.loadLibrary("BonViewJNI")
  }

  /** `storage`: the app's files directory (UTF-8); the programme guide is saved under it. */
  @JvmStatic external fun create(storage: ByteArray): Long
  @JvmStatic external fun destroy(session: Long)
  /** Connects asynchronously; see [ServerProfile.toNativeJson]. */
  @JvmStatic external fun connect(session: Long, json: ByteArray)
  @JvmStatic external fun disconnect(session: Long)
  /**
   * Plays a recorded TS at real-time pace instead of a server (FilePlayback.swift); the state's connection
   * is then "file". `fd` belongs to the native session from now on (it closes it); `name` (UTF-8) is shown.
   */
  @JvmStatic external fun playFile(session: Long, fd: Int, name: ByteArray)
  /** `service` < 0: the last one watched there, or the first. */
  @JvmStatic external fun tune(session: Long, space: Int, channel: Int, service: Int)
  @JvmStatic external fun selectService(session: Long, service: Int)
  @JvmStatic external fun selectAudio(session: Long, index: Int)
  @JvmStatic external fun setVolume(session: Long, volume: Float, muted: Boolean)
  @JvmStatic external fun selectCaptionLanguage(session: Long, index: Int)
  /** 0 main + sub, 1 main, 2 sub. */
  @JvmStatic external fun setDualMono(session: Long, mode: Int)
  /** Deinterlacing of software-decoded video: 0 off, 1 29.97p, 2 59.94p ([DeinterlaceMode]). */
  @JvmStatic external fun setDeinterlace(session: Long, mode: Int)
  /** Off in the background: audio and captions continue; back on, video waits for a key frame. */
  @JvmStatic external fun setVideoEnabled(session: Long, on: Boolean)
  /** Controls the recorded TS that is open: [command] is a [FileCommand]'s ordinal, [value] its seconds or direction. */
  @JvmStatic external fun fileControl(session: Long, command: Int, value: Double)
  /** The caption and superimpose planes shown now (Media.swift `CaptionPayload`). */
  @JvmStatic external fun captions(session: Long): ByteArray?
  /** PNG of a service's broadcaster logo; `onid` < 0: any network. */
  @JvmStatic external fun logo(session: Long, onid: Int, sid: Int): ByteArray?
  /** The state as JSON if newer than `sinceVersion`, else null. */
  @JvmStatic external fun state(session: Long, sinceVersion: Long): ByteArray?
  /** Channel scan of these tuning spaces; progress and result in the state's `scan`. */
  @JvmStatic external fun startScan(session: Long, spaces: IntArray)
  @JvmStatic external fun cancelScan(session: Long)
  /** `{"scan": [ScannedChannel], "visible": ["space-ch-sid", ...]}` (for the guide grab). */
  @JvmStatic external fun setChannels(session: Long, json: ByteArray)
  /**
   * Programme guide grab on a second connection; progress in the state's `grab`.
   * `{"auto", "currentDue", "others": [{"name", "server", "scan", "order", "hidden", "due"}]}`:
   * other profiles are visited for the bands the current one does not receive (Scan.swift).
   */
  @JvmStatic external fun startEpgGrab(session: Long, json: ByteArray)
  @JvmStatic external fun cancelEpgGrab(session: Long)
  @JvmStatic external fun clearEpg(session: Long)
  /** Guide lookup (Guide.swift `GuideStore.Query` → `Reply`). */
  @JvmStatic external fun epgQuery(session: Long, json: ByteArray): ByteArray?
  /** GL thread: the GL context is new. */
  @JvmStatic external fun glReset(session: Long)
  /** GL thread: draws the picture due now. */
  @JvmStatic external fun glDraw(session: Long, width: Int, height: Int)
  /** A server settings file: `{text, fileName}` JSON → `{kind, proxy | tunnel}` or `{error}` (ServerConfigFile.swift). */
  @JvmStatic external fun parseServerConfig(json: ByteArray): ByteArray?
  /** A service name (UTF-8) → `{homepage?, search?}` JSON (StationLinks.swift). */
  @JvmStatic external fun stationLinks(name: ByteArray): ByteArray?
  @JvmStatic external fun ffmpegVersion(): String
}

/** What [NativeCore.fileControl] does (FilePlayback.swift `FileCommand`, in the same order). */
enum class FileCommand {
  PAUSE, PLAY,
  /** To a position (seconds). */
  SEEK,
  /** The same while the seek bar is dragged: only pictures, until a [SEEK]. */
  SCRUB,
  /** By so many seconds. */
  SKIP,
  /** 早送り, or 早戻し with a negative value; again: faster. */
  SCAN,
}
