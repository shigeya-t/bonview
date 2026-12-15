package io.github.shigeya_t.bonview

import org.json.JSONArray
import org.json.JSONObject

/** The native session's state (Session.swift `SessionState`). */
data class SessionState(
  val version: Long = 0,
  val connection: Connection = Connection.IDLE,
  val error: String? = null,
  val tunerName: String = "",
  val spaces: List<Space> = emptyList(),
  val current: Channel? = null,
  val tuning: Boolean = false,
  val locked: Boolean = false,
  val services: List<Service> = emptyList(),
  val selectedService: Int? = null,
  val audioCount: Int = 0,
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
) {
  enum class Connection { IDLE, CONNECTING, CONNECTED, FAILED }

  data class Space(val index: Int, val name: String, val channels: List<Channel>)
  data class Channel(val space: Int, val index: Int, val name: String)
  data class Service(val id: Int, val name: String, val hasVideo: Boolean, val isOneSeg: Boolean)
  /** `start`: Unix seconds. */
  data class Event(val title: String, val text: String, val start: Double?, val duration: Double?)
  data class Status(
    val bitrateMbps: Double = 0.0,
    val errorPackets: Int = 0,
    val continuityErrors: Int = 0,
    val scrambled: Boolean = false,
    val bufferedSeconds: Double = 0.0,
    val videoCodec: String = "",
    val audioCodec: String = "",
    val dualMono: Boolean = false,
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
    val completeChannels: Int,
    val lockedChannels: Int,
    val cancelled: Boolean,
    val error: String?,
    val succeeded: Boolean,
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
          else -> Connection.IDLE
        },
        error = o.optStringOrNull("error"),
        tunerName = o.optString("tunerName"),
        spaces = o.optJSONArray("spaces").objects().map { s ->
          Space(s.getInt("index"), s.getString("name"), s.optJSONArray("channels").objects().map(::channel))
        },
        current = o.optJSONObject("current")?.let(::channel),
        tuning = o.optBoolean("tuning"),
        locked = o.optBoolean("locked"),
        services = o.optJSONArray("services").objects().map {
          Service(it.getInt("id"), it.getString("name"), it.optBoolean("hasVideo"), it.optBoolean("isOneSeg"))
        },
        selectedService = if (o.isNull("selectedService") || !o.has("selectedService")) null else o.getInt("selectedService"),
        audioCount = o.optInt("audioCount"),
        present = o.optJSONObject("present")?.let(::event),
        following = o.optJSONObject("following")?.let(::event),
        status = o.optJSONObject("status")?.let {
          Status(
            it.optDouble("bitrateMbps"), it.optInt("errorPackets"), it.optInt("continuityErrors"),
            it.optBoolean("scrambled"), it.optDouble("bufferedSeconds"), it.optString("videoCodec"),
            it.optString("audioCodec"), it.optBoolean("dualMono"),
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
            it.optInt("completeChannels"), it.optInt("lockedChannels"), it.optBoolean("cancelled"),
            it.optStringOrNull("error"), it.optBoolean("succeeded"),
          )
        },
        epgVersion = o.optInt("epgVersion"),
        epgLastEnd = if (o.has("epgLastEnd") && !o.isNull("epgLastEnd")) o.getDouble("epgLastEnd") else null,
      )
    }

    private fun channel(o: JSONObject) = Channel(o.getInt("space"), o.getInt("index"), o.getString("name"))

    private fun event(o: JSONObject) = Event(
      o.optString("title"), o.optString("text"),
      if (o.has("start") && !o.isNull("start")) o.getDouble("start") else null,
      if (o.has("duration") && !o.isNull("duration")) o.getDouble("duration") else null,
    )
  }
}

internal fun JSONArray?.objects(): List<JSONObject> =
  if (this == null) emptyList() else (0 until length()).map { getJSONObject(it) }

internal fun JSONObject.optStringOrNull(key: String): String? =
  if (has(key) && !isNull(key)) getString(key) else null
