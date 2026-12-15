package io.github.shigeya_t.bonview

import android.graphics.Bitmap
import android.util.Base64
import org.json.JSONObject

/** One character cell on a caption plane (Media.swift `CaptionPayload.Glyph`), in plane dots. */
data class CaptionGlyph(
  /** Text, or null for a DRCS pattern. */
  val text: String?,
  val pattern: Int?,
  val x: Float,
  val y: Float,
  val width: Float,
  val height: Float,
  val charWidth: Float,
  val charHeight: Float,
  /** ARGB. */
  val foreground: Int,
  val background: Int,
  val underline: Boolean,
  /** 1 bottom, 2 right, 4 top, 8 left. */
  val enclosure: Int,
)

/** A caption or superimpose plane: glyphs on a `width` × `height` dot plane. */
class CaptionPlane(
  val width: Float,
  val height: Float,
  val glyphs: List<CaptionGlyph>,
  /** DRCS patterns as white bitmaps with the pattern in alpha (tinted when drawn). */
  val patterns: List<Bitmap>,
  /** Plain text rows, for the simple display style. */
  val lines: List<String>,
) {
  val isEmpty: Boolean get() = glyphs.all { it.text != null && it.text.isBlank() }

  companion object {
    val EMPTY = CaptionPlane(960f, 540f, emptyList(), emptyList(), emptyList())

    fun parse(o: JSONObject?): CaptionPlane {
      o ?: return EMPTY
      val patterns = o.optJSONArray("patterns").objects().mapNotNull { p ->
        val w = p.getInt("w")
        val h = p.getInt("h")
        val alpha = Base64.decode(p.getString("a"), Base64.DEFAULT)
        if (w <= 0 || h <= 0 || alpha.size != w * h) return@mapNotNull null
        val pixels = IntArray(w * h) { (alpha[it].toInt() and 0xFF) shl 24 or 0xFFFFFF }
        Bitmap.createBitmap(pixels, w, h, Bitmap.Config.ARGB_8888)
      }
      val glyphs = o.optJSONArray("glyphs").objects().map { g ->
        CaptionGlyph(
          text = g.optStringOrNull("t"),
          pattern = if (g.has("d") && !g.isNull("d")) g.getInt("d") else null,
          x = g.getDouble("x").toFloat(),
          y = g.getDouble("y").toFloat(),
          width = g.getDouble("w").toFloat(),
          height = g.getDouble("h").toFloat(),
          charWidth = g.getDouble("cw").toFloat(),
          charHeight = g.getDouble("ch").toFloat(),
          foreground = g.getLong("fg").toInt(),
          background = g.getLong("bg").toInt(),
          underline = g.optBoolean("u"),
          enclosure = g.optInt("e"),
        )
      }
      val lines = o.optJSONArray("lines").let { a -> if (a == null) emptyList() else (0 until a.length()).map { a.getString(it) } }
      return CaptionPlane(o.optDouble("w", 960.0).toFloat(), o.optDouble("h", 540.0).toFloat(), glyphs, patterns, lines)
    }
  }
}

/** The planes shown now. */
data class Captions(val caption: CaptionPlane, val superimpose: CaptionPlane) {
  companion object {
    val EMPTY = Captions(CaptionPlane.EMPTY, CaptionPlane.EMPTY)

    fun parse(json: String): Captions {
      val o = JSONObject(json)
      return Captions(CaptionPlane.parse(o.optJSONObject("caption")), CaptionPlane.parse(o.optJSONObject("superimpose")))
    }
  }
}

enum class CaptionStyle(val key: String, val label: String) {
  BROADCAST("broadcast", "放送どおりに表示"),
  SIMPLE("simple", "下部にまとめて表示");

  companion object {
    fun of(key: String) = entries.firstOrNull { it.key == key } ?: BROADCAST
  }
}

/** ISO 639-2 caption language → display name (as in the Apple apps). */
fun captionLanguageName(code: String): String = when (code) {
  "jpn" -> "日本語"
  "eng" -> "英語"
  "kor" -> "韓国語"
  "zho", "chi" -> "中国語"
  else -> code
}
