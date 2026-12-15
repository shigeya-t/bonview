package io.github.shigeya_t.bonview.ui

import android.graphics.Paint
import android.graphics.PorterDuff
import android.graphics.PorterDuffColorFilter
import android.graphics.RectF
import android.graphics.Typeface
import androidx.compose.foundation.Canvas
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import io.github.shigeya_t.bonview.CaptionPlane
import io.github.shigeya_t.bonview.CaptionStyle
import io.github.shigeya_t.bonview.Captions
import kotlin.math.max
import kotlin.math.min

/**
 * Captions and superimposed text over the picture. Like the GL renderer, the picture is
 * aspect-fitted into the view (`videoWidth` × `videoHeight` is the display size; 16:9 until known),
 * and the caption plane is mapped onto that rectangle. Superimpose is drawn whether or not
 * captions are on.
 */
@Composable
fun CaptionLayer(
  captions: Captions,
  showCaptions: Boolean,
  style: CaptionStyle,
  videoWidth: Int,
  videoHeight: Int,
  modifier: Modifier = Modifier,
) {
  val painter = remember { CaptionPainter() }
  val caption = captions.caption.takeIf { showCaptions && !it.isEmpty }
  val superimpose = captions.superimpose.takeIf { !it.isEmpty }
  if (caption == null && superimpose == null) return
  Canvas(modifier) {
    val aspect = if (videoWidth > 0 && videoHeight > 0) videoWidth.toFloat() / videoHeight else 16f / 9f
    val w = min(size.width, size.height * aspect)
    val h = w / aspect
    val rect = RectF((size.width - w) / 2, (size.height - h) / 2, (size.width + w) / 2, (size.height + h) / 2)
    if (rect.width() < 1 || rect.height() < 1) return@Canvas
    caption?.let {
      if (style == CaptionStyle.SIMPLE) painter.drawSimple(this, it.lines, rect) else painter.drawPlane(this, it, rect)
    }
    // Superimpose (news flashes, emergency information) on top, as in the Apple apps.
    superimpose?.let { painter.drawPlane(this, it, rect) }
  }
}

private class CaptionPainter {
  private val fill = Paint()
  private val text = Paint(Paint.ANTI_ALIAS_FLAG).apply { typeface = Typeface.DEFAULT }
  private val bitmap = Paint(Paint.FILTER_BITMAP_FLAG)
  private val box = RectF()

  /** Position, size and colour as broadcast. */
  fun drawPlane(scope: DrawScope, plane: CaptionPlane, rect: RectF) {
    if (plane.width <= 0 || plane.height <= 0) return
    val sx = rect.width() / plane.width
    val sy = rect.height() / plane.height
    scope.drawIntoCanvas { c ->
      val canvas = c.nativeCanvas
      // Backgrounds, underline and enclosure first.
      val stroke = max(1f, sy)
      for (g in plane.glyphs) {
        val l = rect.left + g.x * sx
        val t = rect.top + g.y * sy
        val r = l + g.width * sx
        val b = t + g.height * sy
        if (g.background ushr 24 != 0) {
          fill.color = g.background
          canvas.drawRect(l, t, r, b, fill)
        }
        fill.color = g.foreground
        if (g.underline) canvas.drawRect(l, b - stroke, r, b, fill)
        if (g.enclosure and 1 != 0) canvas.drawRect(l, b - stroke, r, b, fill)
        if (g.enclosure and 2 != 0) canvas.drawRect(r - stroke, t, r, b, fill)
        if (g.enclosure and 4 != 0) canvas.drawRect(l, t, r, t + stroke, fill)
        if (g.enclosure and 8 != 0) canvas.drawRect(l, t, l + stroke, b, fill)
      }
      // Characters, with a dark edge so they stay readable on a transparent background.
      text.setShadowLayer(max(0.8f, 1.2f * sy), 0f, 0f, 0xE6000000.toInt())
      for (g in plane.glyphs) {
        val cx = rect.left + (g.x + g.width / 2) * sx
        val cy = rect.top + (g.y + g.height / 2) * sy
        val bw = g.charWidth * sx
        val bh = g.charHeight * sy
        // SSM 0;0 and the like: nothing to draw.
        if (bw < 0.5f || bh < 0.5f) continue
        val s = g.text
        if (s != null) {
          if (s.isBlank()) continue
          text.color = g.foreground
          text.textSize = bh * 0.92f
          // Squeeze / stretch a full-width character to the cell (MSZ: half, double width).
          // Characters the font already draws half-width are only squeezed when the cell is
          // narrower than half.
          val fullWidthScale = bw / bh
          text.textScaleX = if (isHalfWidth(s)) min(1f, fullWidthScale * 2) else fullWidthScale
          val width = text.measureText(s)
          val fm = text.fontMetrics
          canvas.drawText(s, cx - width / 2, cy - (fm.ascent + fm.descent) / 2, text)
        } else {
          val pattern = g.pattern?.let { plane.patterns.getOrNull(it) } ?: continue
          bitmap.colorFilter = PorterDuffColorFilter(g.foreground, PorterDuff.Mode.SRC_IN)
          bitmap.alpha = g.foreground ushr 24
          box.set(cx - bw / 2, cy - bh / 2, cx + bw / 2, cy + bh / 2)
          canvas.drawBitmap(pattern, null, box, bitmap)
        }
      }
    }
  }

  /** Plain text rows centred at the bottom of the picture. */
  fun drawSimple(scope: DrawScope, lines: List<String>, rect: RectF) {
    if (lines.isEmpty()) return
    val size = max(10f, rect.height() / 15 * 0.85f)
    text.clearShadowLayer()
    text.textScaleX = 1f
    text.textSize = size
    text.color = 0xFFFFFFFF.toInt()
    val fm = text.fontMetrics
    val lineHeight = fm.descent - fm.ascent
    val maxWidth = rect.width() * 0.94f
    val widths = lines.map { min(text.measureText(it), maxWidth) }
    val padH = size * 0.4f
    val padV = size * 0.15f
    val boxWidth = (widths.maxOrNull() ?: 0f) + padH * 2
    val boxHeight = lineHeight * lines.size + padV * 2
    val bottom = rect.bottom - rect.height() * 0.06f
    box.set(rect.centerX() - boxWidth / 2, bottom - boxHeight, rect.centerX() + boxWidth / 2, bottom)
    scope.drawIntoCanvas { c ->
      val canvas = c.nativeCanvas
      fill.color = 0x8C000000.toInt()
      canvas.drawRoundRect(box, size * 0.2f, size * 0.2f, fill)
      text.setShadowLayer(1.5f, 0f, 0f, 0xFF000000.toInt())
      lines.forEachIndexed { i, line ->
        // Too long for the picture: squeeze rather than cut.
        val natural = text.measureText(line)
        text.textScaleX = if (natural > maxWidth) maxWidth / natural else 1f
        val y = box.top + padV + lineHeight * i - fm.ascent
        canvas.drawText(line, rect.centerX() - widths[i] / 2, y, text)
      }
      text.textScaleX = 1f
    }
  }

  private fun isHalfWidth(s: String): Boolean = s.codePoints().allMatch { it < 0x100 || it in 0xFF61..0xFF9F }
}
