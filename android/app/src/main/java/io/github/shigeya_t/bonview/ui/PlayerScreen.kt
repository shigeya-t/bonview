package io.github.shigeya_t.bonview.ui

import android.app.Activity
import android.content.res.Configuration
import android.graphics.Rect
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.shape.CircleShape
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
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.ClosedCaption
import androidx.compose.material.icons.filled.ClosedCaptionDisabled
import androidx.compose.material.icons.filled.DateRange
import androidx.compose.material.icons.filled.Dns
import androidx.compose.material.icons.filled.Fullscreen
import androidx.compose.material.icons.filled.FullscreenExit
import androidx.compose.material.icons.filled.LinkOff
import androidx.compose.material.icons.filled.PictureInPictureAlt
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.Stop
import androidx.compose.material.icons.filled.UnfoldMore
import androidx.compose.material3.Button
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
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
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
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
import kotlin.math.abs
import kotlinx.coroutines.delay

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun PlayerScreen(
  model: PlayerModel,
  onSettings: () -> Unit,
  onAddServer: () -> Unit,
  onRequestLocalNetwork: () -> Unit,
  onGuide: () -> Unit,
  onScan: () -> Unit,
  onPictureInPicture: (() -> Unit)?,
  onVideoBounds: (Rect) -> Unit,
  banner: @Composable () -> Unit,
) {
  val state by model.state.collectAsState()
  val localNetwork by model.localNetworkAllowed.collectAsState()
  val profiles by model.profiles.collectAsState()
  val muted by model.muted.collectAsState()
  val captions by model.captions.collectAsState()
  val showCaptions by model.showCaptions.collectAsState()
  val captionStyle by model.captionStyle.collectAsState()
  // Here, not in the portrait layout, so it survives a turn to landscape and back.
  var panelTab by rememberSaveable { mutableIntStateOf(0) }
  val playing = state.connection == Connection.CONNECTING || state.connection == Connection.CONNECTED
  val landscape = LocalConfiguration.current.orientation == Configuration.ORIENTATION_LANDSCAPE
  FullScreen(landscape)
  // Full screen from the button or a swipe up keeps landscape with the phone held upright (as on iOS).
  val activity = LocalContext.current as? Activity
  val orientation = remember(activity) { activity?.let { OrientationLock(it) } }
  var lockedFullScreen by rememberSaveable { mutableStateOf(false) }
  LaunchedEffect(orientation, lockedFullScreen) { if (lockedFullScreen) orientation?.lockLandscape() }
  DisposableEffect(orientation) { onDispose { orientation?.release() } }
  val enterFullScreen: () -> Unit = {
    lockedFullScreen = true
    orientation?.lockLandscape()
  }
  // Also leaves the full screen of a phone turned sideways: back to portrait until held upright.
  val exitFullScreen: () -> Unit = {
    lockedFullScreen = false
    orientation?.returnToPortrait()
  }
  val reportBounds = Modifier.onGloballyPositioned { c ->
    val b = c.boundsInWindow()
    onVideoBounds(Rect(b.left.toInt(), b.top.toInt(), b.right.toInt(), b.bottom.toInt()))
  }

  if (landscape) {
    BackHandler(onBack = exitFullScreen)
    // A tap shows the controls for a few seconds; they also show on entering and on a channel change.
    var controlsShownAt by remember { mutableIntStateOf(0) }
    var controlsVisible by remember { mutableStateOf(true) }
    LaunchedEffect(controlsShownAt, state.current, state.selectedService) {
      controlsVisible = true
      delay(3000)
      controlsVisible = false
    }
    Box(Modifier.fillMaxSize().background(Color.Black).then(reportBounds)) {
      VideoSurface(model, Modifier.fillMaxSize())
      CaptionLayer(captions, showCaptions, captionStyle, state.videoWidth, state.videoHeight, Modifier.fillMaxSize())
      PictureGestures(
        onSwipeUp = {}, onSwipeDown = exitFullScreen, onChannelStep = model::stepChannel,
        onTap = { if (controlsVisible) controlsVisible = false else controlsShownAt++ },
        modifier = Modifier.fillMaxSize(),
      )
      VideoOverlay(state, model, localNetwork, onRequestLocalNetwork, Modifier.align(Alignment.Center))
      if (controlsVisible) {
        Row(
          Modifier.fillMaxWidth().align(Alignment.TopCenter).background(Color.Black.copy(alpha = 0.5f))
            .windowInsetsPadding(WindowInsets.safeDrawing).padding(start = 16.dp, end = 4.dp),
          verticalAlignment = Alignment.CenterVertically,
        ) {
          Column(Modifier.weight(1f)) {
            Text(
              state.currentService?.name ?: state.current?.name ?: "BonView",
              color = Color.White, style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis,
            )
            state.present?.let { p ->
              Text(
                listOfNotNull(eventTimeText(p), p.title).joinToString(" "),
                color = Color.White.copy(alpha = 0.8f), style = MaterialTheme.typography.bodySmall,
                maxLines = 1, overflow = TextOverflow.Ellipsis,
              )
            }
          }
          if (playing) {
            IconButton(onClick = { model.stopPlayback(byUser = true) }) {
              Icon(Icons.Filled.Stop, contentDescription = "停止", tint = Color.White)
            }
          }
          IconButton(onClick = exitFullScreen) {
            Icon(Icons.Filled.FullscreenExit, contentDescription = "全画面を終了", tint = Color.White)
          }
        }
      }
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
          IconButton(onClick = { model.setShowCaptions(!showCaptions) }) {
            Icon(
              if (showCaptions) Icons.Filled.ClosedCaption else Icons.Filled.ClosedCaptionDisabled,
              contentDescription = if (showCaptions) "字幕を隠す" else "字幕を表示",
            )
          }
          if (onPictureInPicture != null && playing) {
            IconButton(onClick = onPictureInPicture) {
              Icon(Icons.Filled.PictureInPictureAlt, contentDescription = "ピクチャー・イン・ピクチャー")
            }
          }
          IconButton(onClick = onGuide) { Icon(Icons.Filled.DateRange, contentDescription = "番組表") }
          IconButton(onClick = onSettings) { Icon(Icons.Filled.Settings, contentDescription = "設定") }
        },
      )
    },
  ) { padding ->
    // The full-screen button shows for a few seconds after a tap on the picture.
    var buttonShownAt by remember { mutableIntStateOf(0) }
    var buttonVisible by remember { mutableStateOf(false) }
    LaunchedEffect(buttonShownAt) {
      if (buttonShownAt == 0) return@LaunchedEffect
      buttonVisible = true
      delay(3000)
      buttonVisible = false
    }
    Column(Modifier.padding(padding).fillMaxSize()) {
      Box(Modifier.fillMaxWidth().aspectRatio(16f / 9f).background(Color.Black).then(reportBounds)) {
        VideoSurface(model, Modifier.fillMaxSize())
        CaptionLayer(captions, showCaptions, captionStyle, state.videoWidth, state.videoHeight, Modifier.fillMaxSize())
        PictureGestures(
          onSwipeUp = enterFullScreen, onSwipeDown = {}, onChannelStep = model::stepChannel,
          onTap = { if (buttonVisible) buttonVisible = false else buttonShownAt++ },
          modifier = Modifier.fillMaxSize(),
        )
        VideoOverlay(state, model, localNetwork, onRequestLocalNetwork, Modifier.align(Alignment.Center))
        // Live TV can't pause: stop releases the stream and the tuner; the overlay's 再生 connects again.
        if (buttonVisible && playing) {
          IconButton(
            onClick = { model.stopPlayback(byUser = true) },
            modifier = Modifier.align(Alignment.BottomStart).padding(4.dp).size(40.dp)
              .background(Color.Black.copy(alpha = 0.4f), CircleShape),
          ) {
            Icon(Icons.Filled.Stop, contentDescription = "停止", tint = Color.White)
          }
        }
        if (buttonVisible && profiles.isNotEmpty()) {
          IconButton(
            onClick = enterFullScreen,
            modifier = Modifier.align(Alignment.BottomEnd).padding(4.dp).size(40.dp)
              .background(Color.Black.copy(alpha = 0.4f), CircleShape),
          ) {
            Icon(Icons.Filled.Fullscreen, contentDescription = "全画面", tint = Color.White)
          }
        }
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
      ProgramInfo(state, model)
      ServiceChips(state, model)
      ServerBar(state, model, onSettings)
      PlayerPanel(state, model, panelTab, { panelTab = it }, Modifier.weight(1f)) { ChannelList(state, model, onScan, it) }
      // The ad: at the bottom of the portrait layout only, never over the picture in full screen.
      banner()
    }
  }
}

/**
 * Swipes on the picture, as in the iOS app: up enters full screen, down (in full screen) leaves it,
 * left / right step to the next / previous channel. Taps go to [onTap].
 */
@Composable
private fun PictureGestures(
  onSwipeUp: () -> Unit,
  onSwipeDown: () -> Unit,
  onChannelStep: (Int) -> Unit,
  onTap: () -> Unit,
  modifier: Modifier,
) {
  val threshold = with(LocalDensity.current) { 48.dp.toPx() }
  val up by rememberUpdatedState(onSwipeUp)
  val down by rememberUpdatedState(onSwipeDown)
  val step by rememberUpdatedState(onChannelStep)
  val tap by rememberUpdatedState(onTap)
  var dx by remember { mutableFloatStateOf(0f) }
  var dy by remember { mutableFloatStateOf(0f) }
  Box(
    modifier
      .pointerInput(Unit) {
        detectDragGestures(
          onDragStart = { dx = 0f; dy = 0f },
          onDragEnd = {
            // Mostly along one axis (1.5 : 1, as on iOS); a diagonal drag does nothing.
            when {
              abs(dx) > abs(dy) * 1.5f && abs(dx) >= threshold -> step(if (dx < 0) 1 else -1)
              abs(dy) > abs(dx) * 1.5f && abs(dy) >= threshold -> if (dy < 0) up() else down()
            }
          },
        ) { change, amount ->
          change.consume()
          dx += amount.x
          dy += amount.y
        }
      }
      .pointerInput(Unit) { detectTapGestures { tap() } },
  )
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
  val stopped by model.stopped.collectAsState()
  val message: String? = when {
    !localNetwork -> "BonDriver サーバーに接続するには、ローカル ネットワークへのアクセス（付近のデバイス）を許可してください。"
    stopped && state.connection == Connection.IDLE -> "再生を停止しました"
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
    } else if (stopped && state.connection == Connection.IDLE) {
      Button(onClick = model::play) { Text("再生") }
    } else if (state.connection == Connection.FAILED) {
      Button(onClick = model::connect) { Text("再接続") }
    }
  }
}

/** The programme on air on the selected service. */
@Composable
private fun ProgramInfo(state: SessionState, model: PlayerModel) {
  val present = state.present ?: return
  Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp)) {
    Text(present.title, style = MaterialTheme.typography.titleMedium, maxLines = 2, overflow = TextOverflow.Ellipsis)
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
      state.selectedService?.let { sid ->
        val onid = model.entries.collectAsState().value.firstOrNull {
          it.channel.space == state.current?.space && it.channel.channel == state.current.index && it.service.id == sid
        }?.channel?.originalNetworkId
        StationLogo(model, onid, sid, height = 14.dp)
      }
      eventTimeText(present)?.let { Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant) }
    }
    state.following?.let { next ->
      Spacer(Modifier.height(4.dp))
      Text(
        "次: " + listOfNotNull(eventTimeText(next), next.title).joinToString(" "),
        style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
        maxLines = 1, overflow = TextOverflow.Ellipsis,
      )
    }
  }
}

private val jstFormat = SimpleDateFormat("H:mm", Locale.JAPAN).apply { timeZone = TimeZone.getTimeZone("Asia/Tokyo") }

/** "H:mm〜H:mm" in JST. */
fun eventTimeText(e: SessionState.Event): String? {
  val start = e.start ?: return null
  val begin = jstFormat.format(Date((start * 1000).toLong()))
  val end = e.duration?.let { jstFormat.format(Date(((start + it) * 1000).toLong())) }
  return if (end != null) "$begin〜$end" else "$begin〜"
}

/** Services on this physical channel (sub-channels), when there is more than one. */
@Composable
private fun ServiceChips(state: SessionState, model: PlayerModel) {
  // TV and radio services only (as in the channel list), plus whatever is selected.
  val services = state.services.filter { it.isViewable || it.id == state.selectedService }
  if (services.size < 2) return
  Row(
    Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(horizontal = 12.dp),
    horizontalArrangement = Arrangement.spacedBy(8.dp),
  ) {
    for (s in services) {
      FilterChip(selected = s.id == state.selectedService, onClick = { model.selectService(s.id) }, label = { Text(s.name) })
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
          EntryRow(e, onAir[e.id], selected, model) { model.tune(e) }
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
private fun EntryRow(e: ChannelEntry, program: GuideEvent?, selected: Boolean, model: PlayerModel, onClick: () -> Unit) {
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
    StationLogo(model, e.channel.originalNetworkId, e.service.id, height = 18.dp, reserveSpace = true)
    Spacer(Modifier.width(10.dp))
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

/** The server being watched, with a menu to switch servers, disconnect / reconnect and open the settings (iOS: ServerBar). */
@Composable
private fun ServerBar(state: SessionState, model: PlayerModel, onSettings: () -> Unit) {
  val profiles by model.profiles.collectAsState()
  val currentId by model.currentProfileId.collectAsState()
  val stopped by model.stopped.collectAsState()
  var open by remember { mutableStateOf(false) }
  val (color, text) = when (state.connection) {
    Connection.CONNECTED -> Color(0xFF34C759) to "接続済み"
    Connection.CONNECTING -> Color(0xFFFF9500) to "接続中…"
    Connection.FAILED -> MaterialTheme.colorScheme.error to "接続エラー"
    Connection.IDLE -> Color.Gray to if (stopped) "停止中" else "未接続"
  }
  Box {
    Row(
      Modifier.fillMaxWidth().clickable { open = true }.padding(horizontal = 16.dp, vertical = 6.dp),
      verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
      Icon(Icons.Filled.Dns, contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(20.dp))
      Text(
        profiles.firstOrNull { it.id == currentId }?.displayName ?: "サーバー未登録",
        style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis,
        modifier = Modifier.weight(1f, fill = false),
      )
      Icon(Icons.Filled.UnfoldMore, contentDescription = "サーバーを切り替え", tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(18.dp))
      Spacer(Modifier.weight(1f))
      Box(Modifier.size(8.dp).background(color, CircleShape))
      Text(text, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1)
    }
    DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
      Text(
        "サーバーを切り替え", style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
      )
      for (p in profiles) {
        DropdownMenuItem(
          text = { Text(p.displayName) },
          leadingIcon = { if (p.id == currentId) Icon(Icons.Filled.Check, contentDescription = "選択中") else Spacer(Modifier.size(24.dp)) },
          onClick = { open = false; model.switchServer(p.id) },
        )
      }
      HorizontalDivider()
      if (state.connection == Connection.CONNECTED || state.connection == Connection.CONNECTING) {
        DropdownMenuItem(
          text = { Text("切断") }, leadingIcon = { Icon(Icons.Filled.LinkOff, contentDescription = null) },
          onClick = { open = false; model.stopPlayback(byUser = true) },
        )
      } else {
        DropdownMenuItem(
          text = { Text("再接続") }, leadingIcon = { Icon(Icons.Filled.Refresh, contentDescription = null) },
          onClick = { open = false; currentId?.let(model::switchServer) },
        )
      }
      DropdownMenuItem(
        text = { Text("サーバーの設定…") }, leadingIcon = { Icon(Icons.Filled.Settings, contentDescription = null) },
        onClick = { open = false; onSettings() },
      )
    }
  }
}
