package io.github.shigeya_t.bonview

import org.json.JSONArray
import org.json.JSONObject

/** A service found by a channel scan (ChannelScan's `ScannedService`, same JSON). */
data class ScannedService(val id: Int, val name: String, val type: Int, val isOneSeg: Boolean) {
  val displayName: String get() = name.ifEmpty { "サービス $id" }

  /** Digital TV, temporary video and radio, excluding one-seg (as in the Apple apps). */
  val isViewable: Boolean get() = !isOneSeg && type in setOf(0x01, 0x02, 0xA5, 0xAD)
}

/** A physical channel on which a broadcast was found (ChannelScan's `ScannedChannel`, same JSON). */
data class ScannedChannel(
  val space: Int,
  val channel: Int,
  val channelName: String,
  val spaceName: String,
  val transportStreamId: Int,
  val originalNetworkId: Int?,
  val remoteControlKeyId: Int?,
  val services: List<ScannedService>,
  /** The JSON this came from, saved and handed back to the native side as is. */
  val json: JSONObject,
) {
  val id: String get() = "$space-$channel"

  /** The 3-digit number TVs show: terrestrial key × 10 + service number + 1; BS / CS the service ID. */
  fun threeDigitNumber(service: ScannedService): Int? {
    val key = remoteControlKeyId
    if (key != null && key > 0) return key * 10 + (service.id and 7) + 1
    if (originalNetworkId in setOf(4, 6, 7)) return service.id
    return null
  }

  /** Viewable services named like a lower-numbered one on the same channel (sub-channels). */
  val duplicateNameServiceIds: Set<Int>
    get() {
      val seen = mutableSetOf<String>()
      val dups = mutableSetOf<Int>()
      for (s in services.filter { it.isViewable }.sortedBy { it.id }) {
        val key = s.name.trim()
        if (key.isEmpty()) continue
        if (!seen.add(key)) dups.add(s.id)
      }
      return dups
    }

  companion object {
    fun parse(o: JSONObject) = ScannedChannel(
      space = o.getInt("space"),
      channel = o.getInt("channel"),
      channelName = o.optString("channelName"),
      spaceName = o.optString("spaceName"),
      transportStreamId = o.getInt("transportStreamID"),
      originalNetworkId = o.optIntOrNull("originalNetworkID"),
      remoteControlKeyId = o.optIntOrNull("remoteControlKeyID"),
      services = o.optJSONArray("services").objects().map {
        ScannedService(it.getInt("serviceID"), it.optString("name"), it.optInt("serviceType"), it.optBoolean("isOneSeg"))
      },
      json = o,
    )

    fun parseList(json: String?): List<ScannedChannel> =
      runCatching { JSONArray(json ?: "[]").objects().map(::parse) }.getOrDefault(emptyList())

    fun toJson(list: List<ScannedChannel>): String = JSONArray(list.map { it.json }).toString()
  }
}

/** One row of the channel list: a viewable service of a scanned channel. */
data class ChannelEntry(val channel: ScannedChannel, val service: ScannedService) {
  /** "<space>-<channel>-<sid>", as the Apple apps store it. */
  val id: String get() = "${channel.id}-${service.id}"
  val numberText: String? get() = channel.threeDigitNumber(service)?.let { "%03d".format(it) }
}

/** A programme from the guide (Guide.swift's reply). Times in Unix seconds. */
data class GuideEvent(
  val id: Int,
  val start: Double,
  val duration: Double,
  val title: String,
  val text: String,
  val genre: Int?,
  val extended: List<Pair<String, String>> = emptyList(),
) {
  val end: Double get() = start + duration

  companion object {
    fun parse(o: JSONObject) = GuideEvent(
      id = o.getInt("id"),
      start = o.getDouble("start"),
      duration = o.getDouble("duration"),
      title = o.optString("title"),
      text = o.optString("text"),
      genre = o.optIntOrNull("genre"),
      extended = o.optJSONArray("extended").objects().map { it.optString("heading") to it.optString("text") },
    )
  }
}

/** ARIB STD-B10 content_nibble_level_1. */
object Genre {
  val names = listOf(
    "ニュース/報道", "スポーツ", "情報/ワイドショー", "ドラマ", "音楽", "バラエティ", "映画", "アニメ/特撮",
    "ドキュメンタリー/教養", "劇場/公演", "趣味/教育", "福祉",
  )
  /** Hues (0–1) as in the Apple apps' guide. */
  val hues = listOf(0.58f, 0.33f, 0.12f, 0.95f, 0.80f, 0.08f, 0.0f, 0.88f, 0.50f, 0.70f, 0.22f, 0.45f)

  fun name(genre: Int?): String? = genre?.let { names.getOrNull(it) }
}

internal fun JSONObject.optIntOrNull(key: String): Int? = if (has(key) && !isNull(key)) getInt(key) else null

/**
 * The broadcaster's homepage (the core's built-in table, by service name) and a web search for
 * its official site, as the Apple apps' channel list menu offers them.
 */
data class StationLinks(val homepage: String?, val search: String?) {
  /** The homepage's host name, shown in the menu. */
  val homepageHost: String? get() = homepage?.let { runCatching { java.net.URI(it).host }.getOrNull() }

  companion object {
    fun of(serviceName: String): StationLinks {
      val o = NativeCore.stationLinks(serviceName.toByteArray(Charsets.UTF_8))
        ?.let { runCatching { org.json.JSONObject(String(it, Charsets.UTF_8)) }.getOrNull() }
        ?: return StationLinks(null, null)
      return StationLinks(o.optStringOrNull("homepage"), o.optStringOrNull("search"))
    }
  }
}
