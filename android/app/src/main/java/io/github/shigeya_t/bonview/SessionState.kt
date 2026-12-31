package io.github.shigeya_t.bonview

import org.json.JSONArray
import org.json.JSONObject

/** The native session's state (Session.swift `SessionState`). */
data class SessionState(
  val version: Long = 0,
  val connection: Connection = Connection.IDLE,
  /** Differs for every connection while [connection] is [Connection.CONNECTED], else 0. */
  val connectionId: Int = 0,
  val error: String? = null,
  /** The recorded TS open while [connection] is [Connection.FILE]. */
  val fileName: String? = null,
  /** Where it is. */
  val file: FileProgress? = null,
  val tunerName: String = "",
  val spaces: List<Space> = emptyList(),
  val current: Channel? = null,
  val tuning: Boolean = false,
  val locked: Boolean = false,
  val services: List<Service> = emptyList(),
  val selectedService: Int? = null,
  val audioCount: Int = 0,
  /** Names of the audio streams with their codec (from the programme's audio components, else 音声N). */
  val audioLabels: List<String> = emptyList(),
  /** 二重音声 choices by mode (0 主+副, 1 主, 2 副): the languages when the programme gives them. */
  val dualMonoLabels: List<String> = emptyList(),
  val present: Event? = null,
  val following: Event? = null,
  val status: Status = Status(),
  val videoWidth: Int = 0,
  val videoHeight: Int = 0,
  val scan: Scan? = null,
  val grab: Grab? = null,
  /** Grows when the programme guide changed: query it again. */
  val epgVersion: Int = 0,
  /** End of the last programme in the guide (Unix seconds). */
  val epgLastEnd: Double? = null,
  /** Signal level from the server (dB). */
  val signal: Double = 0.0,
  /** Grows when the caption planes changed: fetch them again. */
  val captionVersion: Int = 0,
  /** The selected service has a caption stream. */
  val hasCaptions: Boolean = false,
  /** Caption languages (ISO 639-2). */
  val captionLanguages: List<String> = emptyList(),
  /** Grows when broadcaster logos arrived. */
  val logoVersion: Int = 0,
  /** Some broadcaster logo is known: lists keep space for them. */
  val hasLogos: Boolean = false,
) {
  /** [FILE]: a recorded TS the user picked is open instead of a server (no channels, tuning or guide grab). */
  enum class Connection { IDLE, CONNECTING, CONNECTED, FAILED, FILE }

  /**
   * Something plays (or is about to, or is a paused file: [isPaused]): background playback, PiP and
   * the media session follow it.
   */
  val isPlaying: Boolean
    get() = connection == Connection.CONNECTING || connection == Connection.CONNECTED || connection == Connection.FILE

  /** Only a file can pause, not live TV. */
  val isPaused: Boolean get() = file?.isPaused == true

  /** Seconds; [duration]: null while it can't be sought in; [scanSpeed]: 早送り / 早戻し (negative), else 0. */
  data class FileProgress(val position: Double, val duration: Double?, val isPaused: Boolean, val scanSpeed: Int) {
    val canSeek: Boolean get() = duration != null
    /** The play / pause button plays: also from 早送り / 早戻し. */
    val playResumes: Boolean get() = isPaused || scanSpeed != 0
  }

  data class Space(val index: Int, val name: String, val channels: List<Channel>)
  data class Channel(val space: Int, val index: Int, val name: String)
  data class Service(val id: Int, val name: String, val isOneSeg: Boolean, val isViewable: Boolean)
  /** `start`: Unix seconds; `extended`: heading → text. */
  data class Event(
    val id: Int,
    val title: String,
    val text: String,
    val start: Double?,
    val duration: Double?,
    val genre: Int? = null,
    val extended: List<Pair<String, String>> = emptyList(),
  )
  data class Status(
    val bitrateMbps: Double = 0.0,
    val errorPackets: Int = 0,
    val continuityErrors: Int = 0,
    val scrambled: Boolean = false,
    val bufferedSeconds: Double = 0.0,
    val videoCodec: String = "",
    val audioCodec: String = "",
    val dualMono: Boolean = false,
    val packets: Long = 0,
    val scrambledPackets: Long = 0,
  )

  data class Scan(
    val id: Int,
    val running: Boolean,
    val index: Int,
    val total: Int,
    val current: String,
    val cancelled: Boolean,
    val error: String?,
    val found: List<ScannedChannel>,
  )

  data class Grab(
    val id: Int,
    val running: Boolean,
    val index: Int,
    val total: Int,
    val current: String,
    val cancelled: Boolean,
    val error: String?,
    val succeeded: Boolean,
    /** Profiles whose BonDriver was walked completely. */
    val done: List<String>,
    /** Another profile's BonDriver failed (the current one's grab went on). */
    val warning: String?,
  )

  val currentService: Service? get() = services.firstOrNull { it.id == selectedService }

  companion object {
    fun parse(json: String): SessionState {
      val o = JSONObject(json)
      return SessionState(
        version = o.getLong("version"),
        connection = when (o.optString("connection")) {
          "connecting" -> Connection.CONNECTING
          "connected" -> Connection.CONNECTED
          "failed" -> Connection.FAILED
          "file" -> Connection.FILE
          else -> Connection.IDLE
        },
        connectionId = o.optInt("connectionID"),
        error = o.optStringOrNull("error"),
        fileName = o.optStringOrNull("fileName"),
        file = o.optJSONObject("file")?.let {
          FileProgress(
            it.optDouble("position", 0.0), if (it.isNull("duration")) null else it.getDouble("duration"),
            it.optBoolean("isPaused"), it.optInt("scanSpeed"),
          )
        },
        tunerName = o.optString("tunerName"),
        spaces = o.optJSONArray("spaces").objects().map { s ->
          Space(s.getInt("index"), s.getString("name"), s.optJSONArray("channels").objects().map(::channel))
        },
        current = o.optJSONObject("current")?.let(::channel),
        tuning = o.optBoolean("tuning"),
        locked = o.optBoolean("locked"),
        services = o.optJSONArray("services").objects().map {
          Service(it.getInt("id"), it.getString("name"), it.optBoolean("isOneSeg"), it.optBoolean("isViewable"))
        },
        selectedService = if (o.isNull("selectedService") || !o.has("selectedService")) null else o.getInt("selectedService"),
        audioCount = o.optInt("audioCount"),
        audioLabels = o.optJSONArray("audioLabels").strings(),
        dualMonoLabels = o.optJSONArray("dualMonoLabels").strings(),
        present = o.optJSONObject("present")?.let(::event),
        following = o.optJSONObject("following")?.let(::event),
        status = o.optJSONObject("status")?.let {
          Status(
            it.optDouble("bitrateMbps"), it.optInt("errorPackets"), it.optInt("continuityErrors"),
            it.optBoolean("scrambled"), it.optDouble("bufferedSeconds"), it.optString("videoCodec"),
            it.optString("audioCodec"), it.optBoolean("dualMono"), it.optLong("packets"), it.optLong("scrambledPackets"),
          )
        } ?: Status(),
        videoWidth = o.optInt("videoWidth"),
        videoHeight = o.optInt("videoHeight"),
        scan = o.optJSONObject("scan")?.let {
          Scan(
            it.getInt("id"), it.optBoolean("running"), it.optInt("index"), it.optInt("total"), it.optString("current"),
            it.optBoolean("cancelled"), it.optStringOrNull("error"), it.optJSONArray("found").objects().map(ScannedChannel::parse),
          )
        },
        grab = o.optJSONObject("grab")?.let {
          Grab(
            it.getInt("id"), it.optBoolean("running"), it.optInt("index"), it.optInt("total"), it.optString("current"),
            it.optBoolean("cancelled"),
            it.optStringOrNull("error"), it.optBoolean("succeeded"),
            it.optJSONArray("done")?.let { a -> List(a.length()) { i -> a.getString(i) } } ?: emptyList(),
            it.optStringOrNull("warning"),
          )
        },
        epgVersion = o.optInt("epgVersion"),
        epgLastEnd = if (o.has("epgLastEnd") && !o.isNull("epgLastEnd")) o.getDouble("epgLastEnd") else null,
        signal = o.optDouble("signal", 0.0),
        captionVersion = o.optInt("captionVersion"),
        hasCaptions = o.optBoolean("hasCaptions"),
        captionLanguages = o.optJSONArray("captionLanguages").strings(),
        logoVersion = o.optInt("logoVersion"),
        hasLogos = o.optBoolean("hasLogos"),
      )
    }

    private fun channel(o: JSONObject) = Channel(o.getInt("space"), o.getInt("index"), o.getString("name"))

    private fun event(o: JSONObject) = Event(
      o.optInt("id"), o.optString("title"), o.optString("text"),
      if (o.has("start") && !o.isNull("start")) o.getDouble("start") else null,
      if (o.has("duration") && !o.isNull("duration")) o.getDouble("duration") else null,
      if (o.has("genre") && !o.isNull("genre")) o.getInt("genre") else null,
      o.optJSONArray("extended").objects().map { it.optString("heading") to it.optString("text") },
    )
  }
}

internal fun JSONArray?.objects(): List<JSONObject> =
  if (this == null) emptyList() else (0 until length()).map { getJSONObject(it) }

internal fun JSONArray?.strings(): List<String> =
  if (this == null) emptyList() else (0 until length()).map { getString(it) }

internal fun JSONObject.optStringOrNull(key: String): String? =
  if (has(key) && !isNull(key)) getString(key) else null
