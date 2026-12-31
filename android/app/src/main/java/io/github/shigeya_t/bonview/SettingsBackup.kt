package io.github.shigeya_t.bonview

import org.json.JSONArray
import org.json.JSONObject

/**
 * The settings file 「設定を書き出す…」 writes and 「設定ファイルから読み込む…」 reads back: the servers,
 * each one's channel list and the display settings. The programme guide and logos are not in it
 * (they are grabbed again). The file holds the servers' addresses, so it is only written where the
 * user picks.
 *
 * The Apple apps write and read the same file (`Sources/ChannelScan/SettingsFile.swift`, tested with
 * a sample of this one in `Tests/ChannelScanTests/SettingsFileTests.swift`), so everything in it is
 * in their form; keep the two in step:
 *
 * ```
 * { "format": "BonViewSettings", "version": 1,
 *   "profiles": [ {  // the Apple apps' ServerProfile Codable, plus "data"
 *       "id": "<UUID>", "name": "…", "kind": "proxy" | "tunnel",
 *       "config": ProxyConfig (address, port, bonDriver, channelLock, connectTimeout, requestB25)  // proxy
 *       "tunnel": TunnelConfig (address, port, origin, connectTimeout, sendRecvTimeout),          // tunnel
 *       "data": { "scan": [ScannedChannel], "channelOrder" / "hiddenChannels" / "knownChannels":
 *                 ["<space>-<ch>-<sid>"], "lastChannel": "<space>-<ch>", "lastServices": {"<space>-<ch>": SID} } } ],
 *   "currentProfile": "<UUID>",
 *   "preferences": { "showCaptions": Bool, "captionStyle": "broadcast" | "simple", "epgAutoGrab": Bool,
 *                    "backgroundPlayback": Bool, "deinterlaceMode": "off" | "frameRate" | "fieldRate", "volume": 0…1 } }
 * ```
 *
 * The Apple apps also write what only they have: both "config" and "tunnel", the Wake on LAN fields and
 * `tsPacketBufSize` in "config", and the preferences `hardwareDecoding`, `screenshotFormat` and
 * `screenshotIncludesCaptions`. Files from here lack them, and the Apple apps then keep their own.
 *
 * The keys inside "data" and "preferences" are the UserDefaults / SharedPreferences names (without
 * the ".<UUID>" suffix). UUIDs are compared ignoring case: Android writes them in lower case, Swift
 * in upper case. Readers ignore keys they don't know, so a field one app lacks (Wake on LAN, …) is
 * left out by it rather than refused; `version` grows only when a reader would misread a new file.
 */
class SettingsBackup(
  val profiles: List<ServerProfile>,
  val currentProfileId: String?,
  /** Per server ID: what [Settings.profileData] gives. */
  val profileData: Map<String, JSONObject>,
  /** Display settings, see the format above. */
  val preferences: JSONObject,
) {
  fun toJson(): JSONObject = JSONObject().apply {
    put("format", FORMAT)
    put("version", VERSION)
    put("profiles", JSONArray(profiles.map { p -> profileJson(p).put("data", profileData[p.id] ?: JSONObject()) }))
    currentProfileId?.let { put("currentProfile", it) }
    put("preferences", preferences)
  }

  companion object {
    const val FORMAT = "BonViewSettings"
    const val VERSION = 1
    /** More servers than anyone has: the rest of a file claiming more is ignored. */
    private const val MAX_PROFILES = 100
    private val UUID_FORM = Regex("""[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}""")

    /** A server as the Apple apps encode their `ServerProfile`. */
    private fun profileJson(p: ServerProfile): JSONObject = JSONObject().apply {
      put("id", p.id)
      put("name", p.name)
      when (p.kind) {
        ServerProfile.Kind.PROXY -> {
          put("kind", "proxy")
          put("config", JSONObject().apply {
            put("address", p.address)
            put("port", p.port)
            put("bonDriver", p.bonDriver)
            put("channelLock", p.channelLock)
            put("connectTimeout", p.connectTimeout)
            put("requestB25", p.requestB25)
          })
        }
        ServerProfile.Kind.TUNNEL -> {
          put("kind", "tunnel")
          put("tunnel", JSONObject().apply {
            put("address", p.address)
            put("port", p.port)
            put("origin", p.bonDriver)
            put("connectTimeout", p.connectTimeout)
            put("sendRecvTimeout", p.sendRecvTimeout)
          })
        }
      }
    }

    /** A server in the Apple apps' form, or null when it lacks what a connection needs. */
    private fun parseProfile(o: JSONObject): ServerProfile? {
      val id = o.optString("id").takeIf { UUID_FORM.matches(it) } ?: return null
      // As the Apple apps: profiles saved before Tunnel support have no "kind".
      val kind = if (o.optString("kind", "proxy") == "tunnel") ServerProfile.Kind.TUNNEL else ServerProfile.Kind.PROXY
      val c = o.optJSONObject(if (kind == ServerProfile.Kind.PROXY) "config" else "tunnel") ?: return null
      val address = c.optString("address").takeIf { it.isNotBlank() } ?: return null
      fun timeout(key: String) = c.optInt(key, 5).coerceIn(ServerProfile.TIMEOUTS)
      return ServerProfile(
        id = id,
        name = o.optString("name"),
        kind = kind,
        address = address,
        port = c.optInt("port", kind.defaultPort).takeIf { it in 1..65535 } ?: kind.defaultPort,
        bonDriver = c.optString(if (kind == ServerProfile.Kind.PROXY) "bonDriver" else "origin"),
        channelLock = c.optInt("channelLock", 0).coerceIn(0, 255),
        requestB25 = c.optBoolean("requestB25", true),
        connectTimeout = timeout("connectTimeout"),
        sendRecvTimeout = timeout("sendRecvTimeout"),
      )
    }

    /**
     * A settings file of BonView, or null when [text] is something else (then it is read as an .ini).
     * Throws when it is one but can't be read by this version.
     */
    fun parse(text: String): SettingsBackup? {
      if (!text.trimStart().startsWith("{")) return null
      val o = runCatching { JSONObject(text) }.getOrNull() ?: return null
      if (o.optString("format") != FORMAT) return null
      require(o.optInt("version", 0) in 1..VERSION) { "新しいバージョンの BonView で書き出された設定です。アプリを更新してください。" }
      val array = o.optJSONArray("profiles") ?: JSONArray()
      val profiles = mutableListOf<ServerProfile>()
      val data = mutableMapOf<String, JSONObject>()
      for (i in 0 until minOf(array.length(), MAX_PROFILES)) {
        val item = array.optJSONObject(i) ?: continue
        val profile = parseProfile(item) ?: continue
        if (profiles.any { it.id.equals(profile.id, ignoreCase = true) }) continue
        profiles.add(profile)
        item.optJSONObject("data")?.let { data[profile.id] = it }
      }
      require(profiles.isNotEmpty()) { "サーバーが含まれていません" }
      return SettingsBackup(
        profiles = profiles,
        currentProfileId = o.optStringOrNull("currentProfile"),
        profileData = data,
        preferences = o.optJSONObject("preferences") ?: JSONObject(),
      )
    }
  }
}
