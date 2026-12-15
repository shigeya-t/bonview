package io.github.shigeya_t.bonview.ui

import android.app.Activity
import android.content.res.Configuration
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.VolumeOff
import androidx.compose.material.icons.automirrored.filled.VolumeUp
import androidx.compose.material.icons.filled.DateRange
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import io.github.shigeya_t.bonview.ChannelEntry
import io.github.shigeya_t.bonview.GuideEvent
import io.github.shigeya_t.bonview.PlayerModel
import io.github.shigeya_t.bonview.SessionState
import io.github.shigeya_t.bonview.SessionState.Connection
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun PlayerScreen(
  model: PlayerModel,
  onSettings: () -> Unit,
  onAddServer: () -> Unit,
  onRequestLocalNetwork: () -> Unit,
  onGuide: () -> Unit,
  onScan: () -> Unit,
) {
  val state by model.state.collectAsState()
  val localNetwork by model.localNetworkAllowed.collectAsState()
  val profiles by model.profiles.collectAsState()
  val muted by model.muted.collectAsState()
  val landscape = LocalConfiguration.current.orientation == Configuration.ORIENTATION_LANDSCAPE
  FullScreen(landscape)

  if (landscape) {
    Box(Modifier.fillMaxSize().background(Color.Black)) {
      VideoSurface(model.session, Modifier.fillMaxSize())
      VideoOverlay(state, model, localNetwork, onRequestLocalNetwork, Modifier.align(Alignment.Center))
    }
    return
  }

  Scaffold(
    topBar = {
      TopAppBar(
        title = {
          Text(
            state.currentService?.name ?: state.current?.name ?: "BonView",
            maxLines = 1, overflow = TextOverflow.Ellipsis,
          )
        },
        actions = {
          IconButton(onClick = model::toggleMute) {
            Icon(
              if (muted) Icons.AutoMirrored.Filled.VolumeOff else Icons.AutoMirrored.Filled.VolumeUp,
              contentDescription = if (muted) "消音を解除" else "消音",
            )
          }
          IconButton(onClick = onGuide) { Icon(Icons.Filled.DateRange, contentDescription = "番組表") }
          IconButton(onClick = onSettings) { Icon(Icons.Filled.Settings, contentDescription = "設定") }
        },
      )
    },
  ) { padding ->
    Column(Modifier.padding(padding).fillMaxSize()) {
      Box(Modifier.fillMaxWidth().aspectRatio(16f / 9f).background(Color.Black)) {
        VideoSurface(model.session, Modifier.fillMaxSize())
        VideoOverlay(state, model, localNetwork, onRequestLocalNetwork, Modifier.align(Alignment.Center))
      }
      if (profiles.isEmpty()) {
        Column(
          Modifier.fillMaxWidth().padding(24.dp),
          horizontalAlignment = Alignment.CenterHorizontally,
          verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
          Text("サーバーが登録されていません。", textAlign = TextAlign.Center)
          Button(onClick = onAddServer) { Text("サーバーを追加") }
        }
        return@Column
      }
      ProgramInfo(state)
      ServiceChips(state, model)
      HorizontalDivider()
      ChannelList(state, model, onScan, Modifier.weight(1f))
    }
  }
}

/** Landscape shows the picture alone, without system bars. */
@Composable
private fun FullScreen(on: Boolean) {
  val activity = LocalContext.current as? Activity ?: return
  DisposableEffect(on) {
    val controller = WindowCompat.getInsetsController(activity.window, activity.window.decorView)
    if (on) {
      controller.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
      controller.hide(WindowInsetsCompat.Type.systemBars())
    } else {
      controller.show(WindowInsetsCompat.Type.systemBars())
    }
    onDispose {}
  }
}

/** Connection / tuning messages over the picture. */
@Composable
private fun VideoOverlay(
  state: SessionState,
  model: PlayerModel,
  localNetwork: Boolean,
  onRequestLocalNetwork: () -> Unit,
  modifier: Modifier,
) {
  val message: String? = when {
    !localNetwork -> "BonDriver サーバーに接続するには、ローカル ネットワークへのアクセス（付近のデバイス）を許可してください。"
    state.connection == Connection.CONNECTING -> "接続中…"
    state.connection == Connection.FAILED -> state.error ?: "接続できません"
    state.locked -> "チャンネルがロックされています（他のクライアントが使用中）"
    state.tuning -> "選局中…"
    state.status.scrambled -> "スクランブルが解除されていません。サーバー側でB25デコードを有効にしてください。"
    else -> null
  }
  if (message == null) return
  Column(
    modifier.padding(24.dp).background(Color.Black.copy(alpha = 0.6f), MaterialTheme.shapes.medium).padding(16.dp),
    horizontalAlignment = Alignment.CenterHorizontally,
    verticalArrangement = Arrangement.spacedBy(12.dp),
  ) {
    Text(message, color = Color.White, textAlign = TextAlign.Center)
    if (!localNetwork) {
      Button(onClick = onRequestLocalNetwork) { Text("許可する") }
    } else if (state.connection == Connection.FAILED) {
      Button(onClick = model::connect) { Text("再接続") }
    }
  }
}

/** The programme on air on the selected service. */
@Composable
private fun ProgramInfo(state: SessionState) {
  val present = state.present ?: return
  Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp)) {
    Text(present.title, style = MaterialTheme.typography.titleMedium, maxLines = 2, overflow = TextOverflow.Ellipsis)
    timeRange(present)?.let { Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant) }
    state.following?.let { next ->
      Spacer(Modifier.height(4.dp))
      Text(
        "次: " + listOfNotNull(timeRange(next), next.title).joinToString(" "),
        style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
        maxLines = 1, overflow = TextOverflow.Ellipsis,
      )
    }
  }
}

private val jstFormat = SimpleDateFormat("H:mm", Locale.JAPAN).apply { timeZone = TimeZone.getTimeZone("Asia/Tokyo") }

private fun timeRange(e: SessionState.Event): String? {
  val start = e.start ?: return null
  val begin = jstFormat.format(Date((start * 1000).toLong()))
  val end = e.duration?.let { jstFormat.format(Date(((start + it) * 1000).toLong())) }
  return if (end != null) "$begin〜$end" else "$begin〜"
}

/** Services on this physical channel (sub-channels), when there is more than one. */
@Composable
private fun ServiceChips(state: SessionState, model: PlayerModel) {
  val services = state.services.filter { !it.isOneSeg }
  if (services.size < 2 && state.audioCount < 2) return
  Row(
    Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(horizontal = 12.dp),
    horizontalArrangement = Arrangement.spacedBy(8.dp),
  ) {
    if (services.size >= 2) {
      for (s in services) {
        FilterChip(selected = s.id == state.selectedService, onClick = { model.selectService(s.id) }, label = { Text(s.name) })
      }
    }
    if (state.audioCount >= 2) {
      for (i in 0 until state.audioCount) {
        FilterChip(selected = false, onClick = { model.selectAudio(i) }, label = { Text("音声${i + 1}") })
      }
    }
  }
}

/** The scanned channel list, or before a scan the BonDriver's tuning spaces and channels. */
@Composable
private fun ChannelList(state: SessionState, model: PlayerModel, onScan: () -> Unit, modifier: Modifier) {
  val entries by model.entries.collectAsState()
  val hidden by model.hidden.collectAsState()
  val onAir by model.onAir.collectAsState()
  val visible = entries.filter { it.id !in hidden }
  LazyColumn(modifier.fillMaxWidth()) {
    if (visible.isNotEmpty()) {
      var lastSpace: String? = null
      for (e in visible) {
        if (e.channel.spaceName != lastSpace) {
          lastSpace = e.channel.spaceName
          item(key = "space-${e.channel.space}") { SpaceHeader(e.channel.spaceName) }
        }
        item(key = e.id) {
          val selected = e.channel.space == state.current?.space && e.channel.channel == state.current.index &&
            e.service.id == state.selectedService
          EntryRow(e, onAir[e.id], selected) { model.tune(e) }
        }
      }
      return@LazyColumn
    }
    if (state.connection == Connection.CONNECTED) {
      item(key = "scan-hint") {
        Row(
          Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
          verticalAlignment = Alignment.CenterVertically,
          horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
          Text(
            "チャンネルスキャンを行うと、放送局名とチャンネル番号の一覧になります。",
            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.weight(1f),
          )
          OutlinedButton(onClick = onScan) { Text("スキャン") }
        }
      }
    }
    for (space in state.spaces) {
      if (space.channels.isEmpty()) continue
      item(key = "space-${space.index}") { SpaceHeader(space.name) }
      items(space.channels, key = { "ch-${it.space}-${it.index}" }) { ch ->
        val selected = ch.space == state.current?.space && ch.index == state.current.index
        Text(
          ch.name,
          fontWeight = if (selected) FontWeight.Bold else FontWeight.Normal,
          color = if (selected) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurface,
          modifier = Modifier.fillMaxWidth().clickable { model.tune(ch) }.padding(horizontal = 16.dp, vertical = 12.dp),
        )
      }
    }
  }
}

@Composable
private fun SpaceHeader(name: String) {
  Text(
    name,
    style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.primary,
    modifier = Modifier.fillMaxWidth().padding(start = 16.dp, end = 16.dp, top = 12.dp, bottom = 4.dp),
  )
}

/** Number, station and the programme on air. */
@Composable
private fun EntryRow(e: ChannelEntry, program: GuideEvent?, selected: Boolean, onClick: () -> Unit) {
  val color = if (selected) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurface
  Row(
    Modifier.fillMaxWidth().clickable(onClick = onClick).padding(horizontal = 16.dp, vertical = 8.dp),
    verticalAlignment = Alignment.CenterVertically,
  ) {
    Text(
      e.numberText ?: "",
      style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant,
      modifier = Modifier.width(44.dp),
    )
    Column(Modifier.weight(1f)) {
      Text(
        e.service.displayName, color = color, fontWeight = if (selected) FontWeight.Bold else FontWeight.Normal,
        maxLines = 1, overflow = TextOverflow.Ellipsis,
      )
      if (program != null) {
        Text(
          program.title,
          style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
          maxLines = 1, overflow = TextOverflow.Ellipsis,
        )
      }
    }
  }
}
