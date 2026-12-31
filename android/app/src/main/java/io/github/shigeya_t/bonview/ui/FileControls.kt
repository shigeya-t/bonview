package io.github.shigeya_t.bonview.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.FastForward
import androidx.compose.material.icons.filled.FastRewind
import androidx.compose.material.icons.filled.Forward30
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Replay10
import androidx.compose.material.icons.filled.Stop
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.dp
import io.github.shigeya_t.bonview.PlayerModel
import io.github.shigeya_t.bonview.SessionState
import kotlinx.coroutines.delay

/**
 * The controls of a recorded file, as in the Apple apps (FileControlBar): the seek bar, stop,
 * 早戻し, 10 s back, play / pause, 30 s forward and 早送り. [onUse] keeps the full-screen controls up.
 */
@Composable
fun FileControls(file: SessionState.FileProgress, model: PlayerModel, modifier: Modifier = Modifier, onUse: () -> Unit = {}) {
  val scanning = Color(0xFFFF9500)
  @Composable
  fun button(icon: ImageVector, label: String, enabled: Boolean = true, active: Boolean = false, action: () -> Unit) {
    IconButton(
      onClick = { action(); onUse() }, enabled = enabled,
      colors = IconButtonDefaults.iconButtonColors(contentColor = if (active) scanning else LocalContentColor.current),
    ) { Icon(icon, contentDescription = label) }
  }
  Column(modifier.padding(horizontal = 16.dp)) {
    SeekBar(file, model, onUse)
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceEvenly) {
      button(Icons.Filled.Stop, "停止") { model.stopPlayback(byUser = true) }
      button(Icons.Filled.FastRewind, "早戻し", file.canSeek, active = file.scanSpeed < 0) { model.scanFile(forward = false) }
      button(Icons.Filled.Replay10, "10秒戻る", file.canSeek) { model.skipFileBack() }
      val resumes = file.playResumes
      button(if (resumes) Icons.Filled.PlayArrow else Icons.Filled.Pause, if (resumes) "再生" else "一時停止") { model.toggleFilePause() }
      button(Icons.Filled.Forward30, "30秒進む", file.canSeek) { model.skipFileForward() }
      button(Icons.Filled.FastForward, "早送り", file.canSeek, active = file.scanSpeed > 0) { model.scanFile(forward = true) }
    }
  }
}

/** Position, the bar to drag (the picture follows) and the duration. */
@Composable
private fun SeekBar(file: SessionState.FileProgress, model: PlayerModel, onUse: () -> Unit) {
  /** Where the bar is held, and for a moment after it is let go: until the state has caught up. */
  var held by remember { mutableStateOf<Float?>(null) }
  var releases by remember { mutableIntStateOf(0) }
  LaunchedEffect(releases) {
    delay(400)
    held = null
  }
  val position = held?.toDouble() ?: file.position
  val duration = file.duration
  val description = fileTimeText(position)
  Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
    Text(description, style = MaterialTheme.typography.labelMedium)
    Slider(
      value = position.toFloat(),
      onValueChange = {
        held = it
        model.seekFile(it.toDouble(), scrubbing = true)
        onUse()
      },
      onValueChangeFinished = {
        held?.let { model.seekFile(it.toDouble()) }
        releases++
        onUse()
      },
      valueRange = 0f..maxOf(duration ?: 0.0, 1.0).toFloat(),
      enabled = duration != null,
      // Over the picture in full screen everything is white.
      colors = if (LocalContentColor.current == Color.White) {
        SliderDefaults.colors(thumbColor = Color.White, activeTrackColor = Color.White, inactiveTrackColor = Color.White.copy(alpha = 0.3f))
      } else {
        SliderDefaults.colors()
      },
      modifier = Modifier.weight(1f).semantics {
        contentDescription = "再生位置"
        stateDescription = description
      },
    )
    Text(duration?.let(::fileTimeText) ?: "--:--", style = MaterialTheme.typography.labelMedium)
  }
}

/** "1:02:03" or "2:03". */
fun fileTimeText(seconds: Double): String {
  val s = maxOf(seconds, 0.0).toLong()
  fun two(n: Long) = n.toString().padStart(2, '0')
  return if (s >= 3600) "${s / 3600}:${two(s / 60 % 60)}:${two(s % 60)}" else "${s / 60}:${two(s % 60)}"
}

/** The speed of 早送り / 早戻し over the picture. */
@Composable
fun FileScanBadge(file: SessionState.FileProgress?, modifier: Modifier = Modifier) {
  val speed = file?.scanSpeed ?: 0
  if (speed == 0) return
  Row(
    modifier.padding(12.dp).background(Color.Black.copy(alpha = 0.6f), MaterialTheme.shapes.small).padding(horizontal = 10.dp, vertical = 5.dp),
    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp),
  ) {
    Icon(if (speed > 0) Icons.Filled.FastForward else Icons.Filled.FastRewind, contentDescription = if (speed > 0) "早送り" else "早戻し", tint = Color.White)
    Text("×${if (speed > 0) speed else -speed}", color = Color.White, style = MaterialTheme.typography.titleMedium)
  }
}
