package io.github.shigeya_t.bonview.ui

import android.content.res.Configuration
import android.graphics.Rect
import androidx.activity.compose.BackHandler
import androidx.activity.compose.LocalActivity
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.scrollBy
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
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
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.KeyboardArrowUp
import androidx.compose.material.icons.filled.LinkOff
import androidx.compose.material.icons.filled.Movie
import androidx.compose.material.icons.filled.PictureInPictureAlt
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.Stop
import androidx.compose.material.icons.filled.UnfoldMore
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.VerticalDivider
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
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
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalUriHandler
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
import io.github.shigeya_t.bonview.StationLinks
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
  orientation: OrientationLock?,
  lockedFullScreen: Boolean,
  onLockedFullScreen: (Boolean) -> Unit,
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
  // Here, as the layouts below come and go while the picker is open.
  val pickTsFile = rememberTsFilePicker(model)
  val playing = state.isPlaying
  val configuration = LocalConfiguration.current
  val landscape = configuration.orientation == Configuration.ORIENTATION_LANDSCAPE
  // Tablets (and unfolded foldables) keep the panel beside the picture in landscape, as on an
  // iPad; phones turned sideways show the picture alone.
  val tablet = configuration.smallestScreenWidthDp >= 600
  // Full screen from the button or a swipe up keeps landscape with the phone held upright (as on iOS).
  val enterFullScreen: () -> Unit = {
    onLockedFullScreen(true)
    orientation?.lockLandscape()
  }
  // Also leaves the full screen of a phone turned sideways: back to portrait until held upright.
  // A tablet just follows the sensor again (landscape keeps the side panel).
  val exitFullScreen: () -> Unit = {
    onLockedFullScreen(false)
    if (tablet) orientation?.release() else orientation?.returnToPortrait()
  }
  val full = landscape && (lockedFullScreen || !tablet)
  FullScreen(full)
  val reportBounds = Modifier.onGloballyPositioned { c ->
    val b = c.boundsInWindow()
    onVideoBounds(Rect(b.left.toInt(), b.top.toInt(), b.right.toInt(), b.bottom.toInt()))
  }

  if (full) {
    BackHandler(onBack = exitFullScreen)
    // A tap shows the controls for a few seconds; they also show on entering, on a channel change
    // and stay a while longer after each button.
    var controlsShownAt by remember { mutableIntStateOf(0) }
    var controlsVisible by remember { mutableStateOf(true) }
    LaunchedEffect(controlsShownAt, state.current, state.selectedService) {
      controlsVisible = true
      delay(3000)
      controlsVisible = false
    }
    val keepShowing: () -> Unit = { controlsShownAt++ }
    Box(Modifier.fillMaxSize().background(Color.Black).then(reportBounds)) {
      VideoSurface(model, Modifier.fillMaxSize())
      CaptionLayer(captions, showCaptions, captionStyle, state.videoWidth, state.videoHeight, Modifier.fillMaxSize())
      PictureGestures(
        onSwipeUp = {}, onSwipeDown = exitFullScreen, onChannelStep = model::stepChannel,
        onTap = { if (controlsVisible) controlsVisible = false else controlsShownAt++ },
        modifier = Modifier.fillMaxSize(),
      )
      VideoOverlay(state, model, localNetwork, onRequestLocalNetwork, pickTsFile, Modifier.align(Alignment.Center))
      FileScanBadge(state.file, Modifier.align(Alignment.TopStart))
      if (controlsVisible) {
        FullScreenInfo(state, exitFullScreen, Modifier.align(Alignment.TopCenter))
        Column(
          Modifier.align(Alignment.BottomCenter).windowInsetsPadding(WindowInsets.safeDrawing).padding(bottom = 16.dp),
          horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
          state.file?.let {
            CompositionLocalProvider(LocalContentColor provides Color.White) {
              FileControls(
                it, model,
                Modifier.widthIn(max = 640.dp).background(Color.Black.copy(alpha = 0.55f), MaterialTheme.shapes.large),
                onUse = keepShowing,
              )
            }
          }
          FullScreenControls(
            state, model, playing, muted, showCaptions, onPictureInPicture, onGuide, onSettings, keepShowing, Modifier,
          )
        }
      }
    }
    return
  }

  // The picture with captions, messages and gestures; the stop and full-screen buttons show for a
  // few seconds after a tap.
  var buttonShownAt by remember { mutableIntStateOf(0) }
  var buttonVisible by remember { mutableStateOf(false) }
  LaunchedEffect(buttonShownAt) {
    if (buttonShownAt == 0) return@LaunchedEffect
    buttonVisible = true
    delay(3000)
    buttonVisible = false
  }
  val picture: @Composable (Modifier) -> Unit = { modifier ->
    Box(modifier.background(Color.Black).then(reportBounds)) {
      VideoSurface(model, Modifier.fillMaxSize())
      CaptionLayer(captions, showCaptions, captionStyle, state.videoWidth, state.videoHeight, Modifier.fillMaxSize())
      PictureGestures(
        onSwipeUp = enterFullScreen, onSwipeDown = {}, onChannelStep = model::stepChannel,
        onTap = { if (buttonVisible) buttonVisible = false else buttonShownAt++ },
        modifier = Modifier.fillMaxSize(),
      )
      VideoOverlay(state, model, localNetwork, onRequestLocalNetwork, pickTsFile, Modifier.align(Alignment.Center))
      FileScanBadge(state.file, Modifier.align(Alignment.TopStart))
      // Live TV can't pause: stop releases the stream and the tuner; the overlay's 再生 connects again.
      // A file has its own controls under the picture.
      if (buttonVisible && playing && state.file == null) {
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
  }
  val noServer: @Composable () -> Unit = {
    Column(
      Modifier.fillMaxWidth().padding(24.dp),
      horizontalAlignment = Alignment.CenterHorizontally,
      verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
      Text("サーバーが登録されていません。", textAlign = TextAlign.Center)
      Button(onClick = onAddServer) { Text("サーバーを追加") }
      if (pickTsFile != null) OutlinedButton(onClick = pickTsFile) { Text("TSファイルを再生…") }
    }
  }

  Scaffold(
    topBar = {
      TopAppBar(
        title = {
          Text(
            state.currentService?.name ?: state.current?.name ?: state.fileName ?: "BonView",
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
    if (landscape) {
      // Tablet landscape (iPad layout): picture and programme on the left, the panel at the side.
      Row(Modifier.padding(padding).fillMaxSize()) {
        Column(Modifier.weight(1f).fillMaxHeight()) {
          Box(Modifier.weight(1f).fillMaxWidth().background(Color.Black), contentAlignment = Alignment.Center) {
            picture(Modifier.aspectRatio(16f / 9f))
          }
          state.file?.let { FileControls(it, model) }
          if (profiles.isNotEmpty()) {
            ProgramInfo(state, model)
            ServiceChips(state, model)
          }
        }
        VerticalDivider()
        val panelWidth = minOf(420.dp, configuration.screenWidthDp.dp * 0.4f)
        Column(Modifier.width(panelWidth).fillMaxHeight()) {
          if (profiles.isEmpty()) {
            noServer()
          } else {
            ServerBar(state, model, pickTsFile, onSettings)
            PlayerPanel(state, model, panelTab, { panelTab = it }, Modifier.weight(1f)) { ChannelList(state, model, onScan, it) }
          }
          // The ad: at the bottom of the panel, never over the picture.
          banner()
        }
      }
      return@Scaffold
    }
    Column(Modifier.padding(padding).fillMaxSize()) {
      picture(Modifier.fillMaxWidth().aspectRatio(16f / 9f))
      state.file?.let { FileControls(it, model) }
      if (profiles.isEmpty()) {
        noServer()
        return@Column
      }
      ProgramInfo(state, model)
      ServiceChips(state, model)
      ServerBar(state, model, pickTsFile, onSettings)
      PlayerPanel(state, model, panelTab, { panelTab = it }, Modifier.weight(1f)) { ChannelList(state, model, onScan, it) }
      // The ad: at the bottom of the portrait layout only, never over the picture in full screen.
      banner()
    }
  }
}

/** Channel, programme on air and the next one, at the top in full screen (iOS: FullScreenInfo). */
@Composable
private fun FullScreenInfo(state: SessionState, onExit: () -> Unit, modifier: Modifier) {
  Row(
    modifier.fillMaxWidth()
      .background(Brush.verticalGradient(listOf(Color.Black.copy(alpha = 0.75f), Color.Black.copy(alpha = 0.4f), Color.Transparent)))
      .windowInsetsPadding(WindowInsets.safeDrawing).padding(start = 16.dp, end = 4.dp, bottom = 16.dp),
    verticalAlignment = Alignment.Top,
  ) {
    Column(Modifier.weight(1f).padding(top = 8.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
      Text(
        state.currentService?.name ?: state.current?.name ?: state.fileName ?: "BonView",
        color = Color.White, style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis,
      )
      state.present?.let { p ->
        Text(
          p.title, color = Color.White, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold,
          maxLines = 2, overflow = TextOverflow.Ellipsis,
        )
        eventTimeText(p)?.let { Text(it, color = Color.White.copy(alpha = 0.85f), style = MaterialTheme.typography.bodySmall) }
      }
      state.following?.let { n ->
        Text(
          "次: " + listOfNotNull(eventTimeText(n), n.title).joinToString(" "),
          color = Color.White.copy(alpha = 0.75f), style = MaterialTheme.typography.bodySmall,
          maxLines = 1, overflow = TextOverflow.Ellipsis,
        )
      }
    }
    IconButton(onClick = onExit) {
      Icon(Icons.Filled.FullscreenExit, contentDescription = "全画面を終了", tint = Color.White)
    }
  }
}

/**
 * The buttons of full screen, at the bottom (iOS: ControlBar): channel up / down, stop or play
 * (not for a file, which has [FileControls] above them), mute, captions, picture in picture, guide and settings. [onUse] keeps the controls on screen.
 */
@Composable
private fun FullScreenControls(
  state: SessionState,
  model: PlayerModel,
  playing: Boolean,
  muted: Boolean,
  showCaptions: Boolean,
  onPictureInPicture: (() -> Unit)?,
  onGuide: () -> Unit,
  onSettings: () -> Unit,
  onUse: () -> Unit,
  modifier: Modifier,
) {
  val hasChannels = state.spaces.isNotEmpty()
  @Composable
  fun button(icon: ImageVector, label: String, enabled: Boolean = true, action: () -> Unit) {
    IconButton(onClick = { action(); onUse() }, enabled = enabled) {
      Icon(icon, contentDescription = label, tint = if (enabled) Color.White else Color.White.copy(alpha = 0.4f))
    }
  }
  Row(
    modifier.background(Color.Black.copy(alpha = 0.55f), CircleShape).padding(horizontal = 8.dp),
    verticalAlignment = Alignment.CenterVertically,
  ) {
    if (state.file == null) {
      button(Icons.Filled.KeyboardArrowUp, "前のチャンネル", hasChannels) { model.stepChannel(-1) }
      button(Icons.Filled.KeyboardArrowDown, "次のチャンネル", hasChannels) { model.stepChannel(1) }
      // Live TV can't pause: stop releases the stream and the tuner, play connects again.
      if (playing) {
        button(Icons.Filled.Stop, "停止") { model.stopPlayback(byUser = true) }
      } else {
        button(Icons.Filled.PlayArrow, "再生") { model.play() }
      }
      Spacer(Modifier.width(16.dp))
    }
    button(if (muted) Icons.AutoMirrored.Filled.VolumeOff else Icons.AutoMirrored.Filled.VolumeUp, if (muted) "消音を解除" else "消音") {
      model.toggleMute()
    }
    button(if (showCaptions) Icons.Filled.ClosedCaption else Icons.Filled.ClosedCaptionDisabled, if (showCaptions) "字幕を隠す" else "字幕を表示") {
      model.setShowCaptions(!showCaptions)
    }
    if (onPictureInPicture != null && playing) {
      button(Icons.Filled.PictureInPictureAlt, "ピクチャー・イン・ピクチャー", action = onPictureInPicture)
    }
    button(Icons.Filled.DateRange, "番組表", action = onGuide)
    button(Icons.Filled.Settings, "設定", action = onSettings)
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

/** Full screen shows the picture alone, without system bars. */
@Composable
private fun FullScreen(on: Boolean) {
  val activity = LocalActivity.current ?: return
  DisposableEffect(on) {
    val controller = WindowCompat.getInsetsController(activity.window, activity.window.decorView)
    if (on) {
      controller.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
      controller.hide(WindowInsetsCompat.Type.systemBars())
    } else {
      controller.show(WindowInsetsCompat.Type.systemBars())
    }
    // The guide or settings opened from full screen keep their bars.
    onDispose { if (on) controller.show(WindowInsetsCompat.Type.systemBars()) }
  }
}

/** Connection / tuning messages over the picture. */
@Composable
private fun VideoOverlay(
  state: SessionState,
  model: PlayerModel,
  localNetwork: Boolean,
  onRequestLocalNetwork: () -> Unit,
  pickTsFile: (() -> Unit)?,
  modifier: Modifier,
) {
  val stopped by model.stopped.collectAsState()
  val message: String? = when {
    // A file needs no network.
    !localNetwork && state.connection != Connection.FILE -> "BonDriver サーバーに接続するには、ローカル ネットワークへのアクセス（付近のデバイス）を許可してください。"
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
    val action: Pair<String, () -> Unit>? = when {
      state.connection == Connection.FILE -> null
      !localNetwork -> "許可する" to onRequestLocalNetwork
      stopped && state.connection == Connection.IDLE -> "再生" to model::play
      state.connection == Connection.FAILED -> "再接続" to model::connect
      else -> null
    }
    // Nothing plays: a recorded file is the other thing to watch.
    if (action != null) FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally)) {
      Button(onClick = action.second) { Text(action.first) }
      if (pickTsFile != null) {
        OutlinedButton(onClick = pickTsFile, colors = ButtonDefaults.outlinedButtonColors(contentColor = Color.White)) { Text("TSファイルを再生…") }
      }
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
  // Each time the list appears (it leaves the composition while another tab is shown), bring the channel being
  // watched to the middle — once, and not after the user has scrolled it themself.
  val listState = rememberLazyListState()
  var positioned by remember { mutableStateOf(false) }
  val selectedIndex = selectedChannelIndex(state, visible)
  LaunchedEffect(selectedIndex) {
    if (positioned || selectedIndex == null) return@LaunchedEffect
    positioned = true
    if (listState.firstVisibleItemIndex != 0 || listState.firstVisibleItemScrollOffset != 0) return@LaunchedEffect
    listState.scrollToItem(selectedIndex)
    val layout = listState.layoutInfo
    val item = layout.visibleItemsInfo.firstOrNull { it.index == selectedIndex } ?: return@LaunchedEffect
    // scrollToItem stops short near the end of the list, so centre the row from where it actually is.
    val viewport = layout.viewportEndOffset - layout.viewportStartOffset
    listState.scrollBy((item.offset - layout.viewportStartOffset - (viewport - item.size) / 2).toFloat())
  }
  LazyColumn(modifier.fillMaxWidth(), state = listState) {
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

/** The position of the channel being watched among [ChannelList]'s items (space headers included), or null. */
private fun selectedChannelIndex(state: SessionState, visible: List<ChannelEntry>): Int? {
  val current = state.current ?: return null
  var index = 0
  if (visible.isNotEmpty()) {
    var lastSpace: String? = null
    for (e in visible) {
      if (e.channel.spaceName != lastSpace) {
        lastSpace = e.channel.spaceName
        index++
      }
      if (e.channel.space == current.space && e.channel.channel == current.index && e.service.id == state.selectedService) {
        return index
      }
      index++
    }
    return null
  }
  if (state.connection == Connection.CONNECTED) index++
  for (space in state.spaces) {
    if (space.channels.isEmpty()) continue
    index++
    for (ch in space.channels) {
      if (ch.space == current.space && ch.index == current.index) return index
      index++
    }
  }
  return null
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
  // A long press: hide, the broadcaster's homepage, a web search (the Apple apps' context menu).
  var menu by remember { mutableStateOf(false) }
  Box {
    Row(
      Modifier.fillMaxWidth().combinedClickable(onClick = onClick, onLongClick = { menu = true })
        .padding(horizontal = 16.dp, vertical = 8.dp),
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
    if (menu) EntryMenu(e, model, onDismiss = { menu = false })
  }
}

@Composable
private fun EntryMenu(e: ChannelEntry, model: PlayerModel, onDismiss: () -> Unit) {
  val links = remember(e.service.name) { StationLinks.of(e.service.name) }
  val uriHandler = LocalUriHandler.current
  val open = { url: String ->
    onDismiss()
    runCatching { uriHandler.openUri(url) }
    Unit
  }
  DropdownMenu(expanded = true, onDismissRequest = onDismiss) {
    DropdownMenuItem(text = { Text("非表示にする") }, onClick = { onDismiss(); model.setHidden(e, true) })
    links.homepage?.let { url ->
      DropdownMenuItem(
        text = { Text("放送局のホームページを開く（${links.homepageHost ?: url}）") },
        onClick = { open(url) },
      )
    }
    links.search?.let { url ->
      DropdownMenuItem(text = { Text("「${e.service.name}」をWebで検索") }, onClick = { open(url) })
    }
  }
}

/** The server being watched, with a menu to switch servers, play a recorded file, disconnect / reconnect and open the settings (iOS: ServerBar). */
@Composable
private fun ServerBar(state: SessionState, model: PlayerModel, pickTsFile: (() -> Unit)?, onSettings: () -> Unit) {
  val profiles by model.profiles.collectAsState()
  val currentId by model.currentProfileId.collectAsState()
  val stopped by model.stopped.collectAsState()
  var open by remember { mutableStateOf(false) }
  val (color, text) = when (state.connection) {
    Connection.CONNECTED -> Color(0xFF34C759) to "接続済み"
    Connection.FILE -> if (state.isPaused) Color(0xFFFF9500) to "一時停止中" else Color(0xFF34C759) to "ファイル再生中"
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
        state.fileName.takeIf { state.connection == Connection.FILE }
          ?: profiles.firstOrNull { it.id == currentId }?.displayName ?: "サーバー未登録",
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
      if (pickTsFile != null) {
        DropdownMenuItem(
          text = { Text("TSファイルを再生…") }, leadingIcon = { Icon(Icons.Filled.Movie, contentDescription = null) },
          onClick = { open = false; pickTsFile() },
        )
        HorizontalDivider()
      }
      if (state.isPlaying) {
        DropdownMenuItem(
          text = { Text(if (state.connection == Connection.FILE) "停止" else "切断") }, leadingIcon = { Icon(Icons.Filled.LinkOff, contentDescription = null) },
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
