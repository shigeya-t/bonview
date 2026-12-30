package io.github.shigeya_t.bonview.ui

import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.VolumeMute
import androidx.compose.material.icons.automirrored.filled.VolumeUp
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.PrimaryTabRow
import androidx.compose.material3.RadioButton
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Slider
import androidx.compose.material3.Switch
import androidx.compose.material3.Tab
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import io.github.shigeya_t.bonview.CaptionStyle
import io.github.shigeya_t.bonview.Genre
import io.github.shigeya_t.bonview.PlayerModel
import io.github.shigeya_t.bonview.SessionState
import io.github.shigeya_t.bonview.captionLanguageName
import java.util.Locale

private enum class PanelTab(val label: String) {
  CHANNEL("チャンネル"),
  PROGRAM("番組"),
  AUDIO("音声・字幕"),
  INFO("情報"),
}

/** Below the picture in portrait: channel list, programme, audio and captions, stream info. */
@Composable
fun PlayerPanel(
  state: SessionState,
  model: PlayerModel,
  tab: Int,
  onTab: (Int) -> Unit,
  modifier: Modifier = Modifier,
  channels: @Composable (Modifier) -> Unit,
) {
  Column(modifier) {
    PrimaryTabRow(selectedTabIndex = tab) {
      PanelTab.entries.forEachIndexed { i, t -> Tab(selected = tab == i, onClick = { onTab(i) }, text = { Text(t.label, maxLines = 1) }) }
    }
    val content = Modifier.fillMaxWidth().weight(1f)
    when (PanelTab.entries[tab]) {
      PanelTab.CHANNEL -> channels(content)
      PanelTab.PROGRAM -> ProgramTab(state, content)
      PanelTab.AUDIO -> AudioCaptionTab(state, model, content)
      PanelTab.INFO -> InfoTab(state, model, content)
    }
  }
}

// MARK: - Programme

@Composable
internal fun ProgramTab(state: SessionState, modifier: Modifier) {
  val scroll = rememberScrollState()
  Column(modifier.tvScroll(scroll).verticalScroll(scroll).padding(16.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
    if (state.present == null && state.following == null) {
      Text("番組情報はまだありません", color = MaterialTheme.colorScheme.onSurfaceVariant)
      return@Column
    }
    // The next programme also when the present one is not known (yet), as in the Apple apps.
    state.present?.let { EventSection("放送中", it) }
    state.following?.let { EventSection("次の番組", it) }
  }
}

@Composable
private fun EventSection(heading: String, e: SessionState.Event) {
  SelectionContainer {
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
      Text(heading, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.primary)
      Text(e.title, style = MaterialTheme.typography.titleMedium)
      val time = listOfNotNull(eventTimeText(e), Genre.name(e.genre)).joinToString("  ")
      if (time.isNotEmpty()) Text(time, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
      if (e.text.isNotBlank()) Text(e.text, style = MaterialTheme.typography.bodyMedium)
      for ((h, t) in e.extended) {
        Spacer(Modifier.height(2.dp))
        if (h.isNotBlank()) Text(h, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Text(t, style = MaterialTheme.typography.bodyMedium)
      }
    }
  }
}

// MARK: - Audio and captions

@Composable
private fun AudioCaptionTab(state: SessionState, model: PlayerModel, modifier: Modifier) {
  val showCaptions by model.showCaptions.collectAsState()
  val style by model.captionStyle.collectAsState()
  val language by model.captionLanguage.collectAsState()
  val audioIndex by model.audioIndex.collectAsState()
  val dualMono by model.dualMono.collectAsState()
  val volume by model.volume.collectAsState()
  val muted by model.muted.collectAsState()
  Column(modifier.verticalScroll(rememberScrollState()).padding(vertical = 8.dp)) {
    if (state.audioCount >= 2) {
      PanelHeader("音声")
      for (i in 0 until state.audioCount) {
        RadioRow(state.audioLabels.getOrNull(i) ?: "音声${i + 1}", selected = i == audioIndex, enabled = true) { model.selectAudio(i) }
      }
    }
    if (state.status.dualMono) {
      PanelHeader("二重音声")
      SingleChoiceSegmentedButtonRow(Modifier.padding(horizontal = 16.dp)) {
        // 主 / 副 / 主+副 as in the Apple apps (modes: 0 主+副, 1 主, 2 副).
        val modes = listOf(1, 2, 0)
        val fallback = listOf("主+副", "主音声", "副音声")
        modes.forEachIndexed { i, mode ->
          SegmentedButton(
            selected = dualMono == mode, onClick = { model.setDualMono(mode) },
            shape = SegmentedButtonDefaults.itemShape(i, modes.size),
          ) { Text(state.dualMonoLabels.getOrNull(mode) ?: fallback[mode], maxLines = 1) }
        }
      }
    }
    PanelHeader("字幕")
    Row(
      Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp),
      verticalAlignment = Alignment.CenterVertically,
    ) {
      Text("字幕を表示", Modifier.weight(1f))
      Switch(checked = showCaptions, onCheckedChange = model::setShowCaptions)
    }
    for (s in CaptionStyle.entries) {
      RadioRow(s.label, selected = style == s, enabled = showCaptions) { model.setCaptionStyle(s) }
    }
    if (state.captionLanguages.size > 1) {
      PanelHeader("字幕の言語")
      state.captionLanguages.forEachIndexed { i, code ->
        RadioRow(captionLanguageName(code), selected = language == i, enabled = showCaptions) { model.selectCaptionLanguage(i) }
      }
    }
    if (state.selectedService != null && !state.hasCaptions) {
      Text(
        "この番組には字幕がありません",
        style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
      )
    }
    PanelHeader("音量")
    Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
      Icon(Icons.AutoMirrored.Filled.VolumeMute, contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
      Slider(
        value = volume, onValueChange = model::setVolume, valueRange = 0f..1f,
        modifier = Modifier.weight(1f).padding(horizontal = 8.dp).semantics { contentDescription = "音量" },
      )
      Icon(Icons.AutoMirrored.Filled.VolumeUp, contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
    }
    Row(
      Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp),
      verticalAlignment = Alignment.CenterVertically,
    ) {
      Text("消音", Modifier.weight(1f))
      Switch(checked = muted, onCheckedChange = { if (it != muted) model.toggleMute() })
    }
  }
}

@Composable
private fun RadioRow(label: String, selected: Boolean, enabled: Boolean, onClick: () -> Unit) {
  Row(
    Modifier.fillMaxWidth().selectable(selected = selected, enabled = enabled, role = Role.RadioButton, onClick = onClick)
      .padding(horizontal = 8.dp),
    verticalAlignment = Alignment.CenterVertically,
  ) {
    RadioButton(selected = selected, onClick = null, enabled = enabled, modifier = Modifier.padding(8.dp))
    Text(label, color = if (enabled) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.onSurfaceVariant)
  }
}

// MARK: - Info

@Composable
internal fun InfoTab(state: SessionState, model: PlayerModel, modifier: Modifier) {
  val profile = model.currentProfile
  val st = state.status
  val scroll = rememberScrollState()
  Column(modifier.tvScroll(scroll).verticalScroll(scroll).padding(bottom = 8.dp)) {
    PanelHeader("チューナー")
    InfoRow("方式", profile?.kind?.label ?: "—")
    InfoRow("BonDriver", profile?.bonDriver?.ifBlank { null } ?: state.tunerName.ifBlank { "—" })
    InfoRow("サーバー", profile?.let { "${it.address}:${it.port}" } ?: "—")
    InfoRow("信号レベル", String.format(Locale.US, "%.2f dB", state.signal))
    HorizontalDivider(Modifier.padding(top = 8.dp))
    PanelHeader("ストリーム")
    InfoRow("ビットレート", String.format(Locale.US, "%.2f Mbps", st.bitrateMbps))
    InfoRow("映像", st.videoCodec.ifBlank { "—" })
    if (state.videoWidth > 0 && state.videoHeight > 0) InfoRow("解像度", "${state.videoWidth}×${state.videoHeight}")
    InfoRow("音声", st.audioCodec.ifBlank { "—" })
    InfoRow("バッファ", String.format(Locale.US, "%.2f 秒", st.bufferedSeconds))
    HorizontalDivider(Modifier.padding(top = 8.dp))
    PanelHeader("エラー")
    InfoRow("パケット", "${st.packets}")
    InfoRow("ドロップ (CC)", "${st.continuityErrors}")
    InfoRow("エラー", "${st.errorPackets}")
    InfoRow("スクランブル", "${st.scrambledPackets}")
  }
}

@Composable
private fun InfoRow(key: String, value: String) {
  Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp), horizontalArrangement = Arrangement.spacedBy(16.dp)) {
    Text(key, color = MaterialTheme.colorScheme.onSurfaceVariant)
    Spacer(Modifier.weight(1f))
    SelectionContainer { Text(value, fontWeight = FontWeight.Medium) }
  }
}

@Composable
private fun PanelHeader(text: String) {
  Text(
    text,
    style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.primary,
    modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 12.dp, bottom = 4.dp),
  )
}

// MARK: - Logos

/**
 * A service's broadcaster logo at about 16:9 (logo sizes differ). Nothing, or an empty space of
 * the same size with `reserveSpace`, when it is not known.
 */
@Composable
fun StationLogo(model: PlayerModel, originalNetworkId: Int?, serviceId: Int, height: Dp = 16.dp, reserveSpace: Boolean = false) {
  // Asked again when logos arrive.
  val logoVersion by model.stateOf { it.logoVersion }
  val hasLogos by model.stateOf { it.hasLogos }
  val image = androidx.compose.runtime.remember(logoVersion, originalNetworkId, serviceId) { model.logo(originalNetworkId, serviceId) }
  val width = height * 16 / 9
  if (image != null) {
    Image(
      image, contentDescription = null, filterQuality = FilterQuality.High,
      contentScale = androidx.compose.ui.layout.ContentScale.FillBounds,
      modifier = Modifier.size(width, height).clip(RoundedCornerShape(height / 8)),
    )
  } else if (reserveSpace && hasLogos) {
    Spacer(Modifier.width(width).height(height))
  }
}
