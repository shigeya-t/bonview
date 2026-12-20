package io.github.shigeya_t.bonview

import org.json.JSONArray
import org.json.JSONObject

/**
 * The settings file 「設定を書き出す…」 writes and 「設定ファイルから読み込む…」 reads back: the servers,
 * each one's channel list (scan, order, hidden and known entries, last channels) and the display
 * settings, under the same names as in SharedPreferences. The programme guide and logos are not in
 * it (they are grabbed again). The file holds the servers' addresses, so it is only written where
 * the user picks.
 */
class SettingsBackup(
  val profiles: List<ServerProfile>,
  val currentProfileId: String?,
  /** Per server ID: what [Settings.profileData] gives. */
  val profileData: Map<String, JSONObject>,
  /** Display settings: [PREFERENCE_KEYS]. */
  val preferences: JSONObject,
) {
  fun toJson(): JSONObject = JSONObject().apply {
    put("format", FORMAT)
    put("version", VERSION)
    put("profiles", JSONArray(profiles.map { p -> p.toJson().put("data", profileData[p.id] ?: JSONObject()) }))
    currentProfileId?.let { put("currentProfile", it) }
    put("preferences", preferences)
  }

  companion object {
    const val FORMAT = "BonViewSettings"
    const val VERSION = 1
    /** More servers than anyone has: the rest of a file claiming more is ignored. */
    private const val MAX_PROFILES = 100

    val PREFERENCE_KEYS = listOf("showCaptions", "captionStyle", "backgroundPlayback", "deinterlaceMode", "volume", "epgAutoGrab")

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
        if (item.optString("id").isBlank() || item.optString("address").isBlank()) continue
        val profile = ServerProfile.fromJson(item)
        if (profiles.any { it.id == profile.id }) continue
        profiles.add(profile.copy(port = profile.port.takeIf { it in 1..65535 } ?: profile.kind.defaultPort))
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
