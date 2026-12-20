package io.github.shigeya_t.bonview

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID

/** A server: BonDriverProxy(Ex) (BdpPacket, port 1192) or BonDriverTunnel (port 1193). */
data class ServerProfile(
  val id: String = UUID.randomUUID().toString(),
  val name: String = "",
  val kind: Kind = Kind.PROXY,
  val address: String = "",
  val port: Int = kind.defaultPort,
  /** Proxy: the BonDriver to load on the server (BonDriver_xxx.dll). Tunnel: the origin (PT-T, BonDriver_PT-T.dll …). */
  val bonDriver: String = "",
  /** Proxy only: channel lock priority (0 lets others move the tuner). */
  val channelLock: Int = 0,
  /** Proxy only: ask a HaijinW BonDriverProxyEx to descramble. */
  val requestB25: Boolean = true,
  /** Seconds to wait for the connection (1–120). */
  val connectTimeout: Int = 5,
  /** Tunnel only: seconds before a stalled connection is re-established (1–120). */
  val sendRecvTimeout: Int = 5,
) {
  enum class Kind(val label: String, val defaultPort: Int) {
    PROXY("BonDriverProxy(Ex)", 1192),
    TUNNEL("BonDriverTunnel", 1193),
  }

  val displayName: String get() = name.ifBlank { "$address:$port" }

  /** What the native session expects (Session.swift `ServerDescription`). */
  fun toNativeJson(): ByteArray = toNative().toString().toByteArray(Charsets.UTF_8)

  fun toNative(): JSONObject {
    val o = JSONObject()
    when (kind) {
      Kind.PROXY -> {
        o.put("id", id)
        o.put("kind", "proxy")
        o.put("proxy", JSONObject().apply {
          put("address", address.trim())
          put("port", port)
          put("bonDriver", bonDriver.trim())
          put("channelLock", channelLock)
          put("requestB25", requestB25)
          put("connectTimeout", connectTimeout)
        })
      }
      Kind.TUNNEL -> {
        o.put("id", id)
        o.put("kind", "tunnel")
        o.put("tunnel", JSONObject().apply {
          put("address", address.trim())
          put("port", port)
          put("origin", bonDriver.trim())
          put("connectTimeout", connectTimeout)
          put("sendRecvTimeout", sendRecvTimeout)
        })
      }
    }
    return o
  }

  fun toJson(): JSONObject = JSONObject().apply {
    put("id", id)
    put("name", name)
    put("kind", kind.name)
    put("address", address)
    put("port", port)
    put("bonDriver", bonDriver)
    put("channelLock", channelLock)
    put("requestB25", requestB25)
    put("connectTimeout", connectTimeout)
    put("sendRecvTimeout", sendRecvTimeout)
  }

  companion object {
    fun fromJson(o: JSONObject): ServerProfile {
      val kind = runCatching { Kind.valueOf(o.optString("kind")) }.getOrDefault(Kind.PROXY)
      return ServerProfile(
        id = o.optString("id").ifEmpty { UUID.randomUUID().toString() },
        name = o.optString("name"),
        kind = kind,
        address = o.optString("address"),
        port = o.optInt("port", kind.defaultPort),
        bonDriver = o.optString("bonDriver"),
        channelLock = o.optInt("channelLock", 0),
        requestB25 = o.optBoolean("requestB25", true),
        connectTimeout = o.optInt("connectTimeout", 5).coerceIn(TIMEOUTS),
        sendRecvTimeout = o.optInt("sendRecvTimeout", 5).coerceIn(TIMEOUTS),
      )
    }

    /** The range of the timeout settings, in seconds (as in the Apple apps). */
    val TIMEOUTS = 1..120

    /**
     * A server from a BonDriver_Proxy.ini / .conf (BonDriverProxy(Ex)) or a BonDriver_*.ini of
     * BonDriver_Tunnel, named after the file; read by the native code as in the Apple apps.
     */
    fun fromConfigFile(text: String, fileName: String): Result<ServerProfile> {
      val request = JSONObject().put("text", text).put("fileName", fileName).toString().toByteArray(Charsets.UTF_8)
      val o = NativeCore.parseServerConfig(request)?.let { JSONObject(String(it, Charsets.UTF_8)) }
        ?: return Result.failure(IllegalArgumentException("設定ファイルを読めません"))
      o.optStringOrNull("error")?.let { return Result.failure(IllegalArgumentException(it)) }
      val name = fileName.substringBeforeLast('.').ifEmpty { fileName }
      val proxy = o.optJSONObject("proxy")
      val tunnel = o.optJSONObject("tunnel")
      return when {
        proxy != null -> Result.success(
          ServerProfile(
            name = name, kind = Kind.PROXY, address = proxy.optString("address"),
            port = proxy.optInt("port", Kind.PROXY.defaultPort), bonDriver = proxy.optString("bonDriver"),
            channelLock = proxy.optInt("channelLock", 0), requestB25 = proxy.optBoolean("requestB25", true),
            connectTimeout = proxy.optInt("connectTimeout", 5).coerceIn(TIMEOUTS),
          ),
        )
        tunnel != null -> Result.success(
          ServerProfile(
            name = name, kind = Kind.TUNNEL, address = tunnel.optString("address"),
            port = tunnel.optInt("port", Kind.TUNNEL.defaultPort), bonDriver = tunnel.optString("origin"),
            connectTimeout = tunnel.optInt("connectTimeout", 5).coerceIn(TIMEOUTS),
            sendRecvTimeout = tunnel.optInt("sendRecvTimeout", 5).coerceIn(TIMEOUTS),
          ),
        )
        else -> Result.failure(IllegalArgumentException("設定ファイルを読めません"))
      }
    }
  }
}

/** Saved settings (SharedPreferences). */
class Settings(context: Context) {
  private val prefs = context.getSharedPreferences("settings", Context.MODE_PRIVATE)

  var profiles: List<ServerProfile>
    get() = runCatching {
      JSONArray(prefs.getString("profiles", "[]")).objects().map(ServerProfile::fromJson)
    }.getOrDefault(emptyList())
    set(value) {
      prefs.edit().putString("profiles", JSONArray(value.map { it.toJson() }).toString()).apply()
    }

  var currentProfileId: String?
    get() = prefs.getString("currentProfile", null)
    set(value) {
      prefs.edit().putString("currentProfile", value).apply()
    }

  /** Last channel per server: space, channel, service (or null). */
  fun lastChannel(profileId: String): Triple<Int, Int, Int?>? {
    val parts = prefs.getString("lastChannel.$profileId", null)?.split("-") ?: return null
    if (parts.size < 2) return null
    val space = parts[0].toIntOrNull() ?: return null
    val ch = parts[1].toIntOrNull() ?: return null
    return Triple(space, ch, parts.getOrNull(2)?.toIntOrNull())
  }

  fun setLastChannel(profileId: String, space: Int, channel: Int, service: Int?) {
    prefs.edit().putString("lastChannel.$profileId", listOfNotNull(space, channel, service).joinToString("-")).apply()
  }

  /** The service last watched on a physical channel ("<space>-<ch>"), as the Apple apps' `lastServices.<id>`. */
  fun lastService(profileId: String, space: Int, channel: Int): Int? =
    lastServices(profileId).optInt("$space-$channel", -1).takeIf { it >= 0 }

  fun setLastService(profileId: String, space: Int, channel: Int, service: Int) {
    val all = lastServices(profileId)
    if (all.optInt("$space-$channel", -1) == service) return
    prefs.edit().putString("lastServices.$profileId", all.put("$space-$channel", service).toString()).apply()
  }

  private fun lastServices(profileId: String): JSONObject =
    runCatching { JSONObject(prefs.getString("lastServices.$profileId", null) ?: "{}") }.getOrDefault(JSONObject())

  fun removeData(profileId: String) {
    prefs.edit().apply {
      for (key in listOf("lastChannel", "lastServices", "scan", "channelOrder", "hiddenChannels", "knownChannels", "epgLastGrab")) {
        remove("$key.$profileId")
      }
    }.apply()
  }

  /** One server's channel list and last channels, for a settings file ([SettingsBackup]). */
  fun profileData(profileId: String): JSONObject = JSONObject().apply {
    put("scan", JSONArray(scan(profileId).map { it.json }))
    for (key in PROFILE_LISTS) put(key, JSONArray(stringList("$key.$profileId")))
    // "<space>-<ch>" only, as the Apple apps read it: the service is in lastServices.
    lastChannel(profileId)?.let { (space, ch) -> put("lastChannel", "$space-$ch") }
    put("lastServices", lastServices(profileId))
  }

  /** Replaces one server's channel list with one from a settings file, keeping only well-formed values. */
  fun setProfileData(profileId: String, o: JSONObject) {
    val scan = o.optJSONArray("scan")?.let { a ->
      (0 until minOf(a.length(), MAX_ITEMS)).mapNotNull { i -> a.optJSONObject(i)?.let { runCatching { ScannedChannel.parse(it) }.getOrNull() } }
    } ?: emptyList()
    val lastServices = JSONObject()
    o.optJSONObject("lastServices")?.let { s ->
      for (key in s.keys().asSequence().take(MAX_ITEMS)) {
        val sid = s.opt(key) as? Int ?: continue
        if (ENTRY_KEY.matches(key) && sid in 0..0xFFFF) lastServices.put(key, sid)
      }
    }
    prefs.edit().apply {
      putString("scan.$profileId", ScannedChannel.toJson(scan))
      for (key in PROFILE_LISTS) {
        val a = o.optJSONArray(key)
        val ids = if (a == null) emptyList() else (0 until minOf(a.length(), MAX_ITEMS)).mapNotNull { a.opt(it) as? String }
        putString("$key.$profileId", JSONArray(ids.filter { ENTRY_ID.matches(it) }).toString())
      }
      val last = o.optStringOrNull("lastChannel")
      if (last != null && LAST_CHANNEL.matches(last)) putString("lastChannel.$profileId", last) else remove("lastChannel.$profileId")
      putString("lastServices.$profileId", lastServices.toString())
    }.apply()
  }

  // Channel scan and the channel list (keys as in the Apple apps).

  fun scan(profileId: String): List<ScannedChannel> = ScannedChannel.parseList(prefs.getString("scan.$profileId", null))

  fun setScan(profileId: String, channels: List<ScannedChannel>) {
    prefs.edit().putString("scan.$profileId", ScannedChannel.toJson(channels)).apply()
  }

  /** Entry IDs in the user's order. */
  fun channelOrder(profileId: String): List<String> = stringList("channelOrder.$profileId")
  fun setChannelOrder(profileId: String, ids: List<String>) = setStringList("channelOrder.$profileId", ids)

  fun hiddenChannels(profileId: String): Set<String> = stringList("hiddenChannels.$profileId").toSet()
  fun setHiddenChannels(profileId: String, ids: Set<String>) = setStringList("hiddenChannels.$profileId", ids.sorted())

  /** Entries seen before: sub-channels are hidden automatically only the first time. */
  fun knownChannels(profileId: String): Set<String> = stringList("knownChannels.$profileId").toSet()
  fun setKnownChannels(profileId: String, ids: Set<String>) = setStringList("knownChannels.$profileId", ids.sorted())

  private fun stringList(key: String): List<String> = runCatching {
    val a = JSONArray(prefs.getString(key, "[]"))
    (0 until a.length()).map { a.getString(it) }
  }.getOrDefault(emptyList())

  private fun setStringList(key: String, list: List<String>) {
    prefs.edit().putString(key, JSONArray(list).toString()).apply()
  }

  // Programme guide.

  /** Unix milliseconds of the last complete grab, or 0. */
  fun epgLastGrab(profileId: String): Long = prefs.getLong("epgLastGrab.$profileId", 0)

  fun setEpgLastGrab(profileId: String, millis: Long) {
    prefs.edit().putLong("epgLastGrab.$profileId", millis).apply()
  }

  var epgAutoGrab: Boolean
    get() = prefs.getBoolean("epgAutoGrab", false)
    set(value) {
      prefs.edit().putBoolean("epgAutoGrab", value).apply()
    }

  // Captions (the same keys as the Apple apps).

  var showCaptions: Boolean
    get() = prefs.getBoolean("showCaptions", true)
    set(value) {
      prefs.edit().putBoolean("showCaptions", value).apply()
    }

  /** "broadcast" (position, size and colour as broadcast) or "simple" (text rows at the bottom). */
  var captionStyle: String
    get() = prefs.getString("captionStyle", null) ?: "broadcast"
    set(value) {
      prefs.edit().putString("captionStyle", value).apply()
    }

  /** Keep playing the sound when the app is left (and show the picture in a PiP window): as on iOS. */
  var backgroundPlayback: Boolean
    get() = prefs.getBoolean("backgroundPlayback", true)
    set(value) {
      prefs.edit().putBoolean("backgroundPlayback", value).apply()
    }

  /** "off", "frameRate" (29.97p) or "fieldRate" (59.94p): the Apple apps' `deinterlaceMode`. */
  var deinterlaceMode: String
    get() = prefs.getString("deinterlaceMode", null) ?: DeinterlaceMode.FIELD_RATE.key
    set(value) {
      prefs.edit().putString("deinterlaceMode", value).apply()
    }

  var volume: Float
    get() = prefs.getFloat("volume", 1f)
    set(value) {
      prefs.edit().putFloat("volume", value).apply()
    }

  private companion object {
    /** The per-server entry ID lists ("<space>-<ch>-<sid>"). */
    val PROFILE_LISTS = listOf("channelOrder", "hiddenChannels", "knownChannels")
    val ENTRY_ID = Regex("""\d+-\d+-\d+""")
    val ENTRY_KEY = Regex("""\d+-\d+""")
    val LAST_CHANNEL = Regex("""\d+-\d+(-\d+)?""")
    /** Far more channels or entries than any server has: the rest of a file claiming more is ignored. */
    const val MAX_ITEMS = 10_000
  }
}

/** How interlaced video (MPEG-2 1080i, decoded in software) is deinterlaced (PlaybackCore `DeinterlaceMode`). */
enum class DeinterlaceMode(val key: String, val label: String) {
  OFF("off", "オフ"),
  FRAME_RATE("frameRate", "29.97p (負荷 小)"),
  FIELD_RATE("fieldRate", "59.94p (なめらか)");

  companion object {
    fun of(key: String): DeinterlaceMode = entries.firstOrNull { it.key == key } ?: FIELD_RATE
  }
}
