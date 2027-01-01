package io.github.shigeya_t.bonview.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.List
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.ClosedCaption
import androidx.compose.material.icons.filled.DateRange
import androidx.compose.material.icons.filled.FastForward
import androidx.compose.material.icons.filled.FastRewind
import androidx.compose.material.icons.filled.Forward30
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.Movie
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Replay10
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.Speed
import androidx.compose.material.icons.filled.Stop
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onKeyEvent
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import io.github.shigeya_t.bonview.CaptionStyle
import io.github.shigeya_t.bonview.PlayerModel
import io.github.shigeya_t.bonview.SessionState
import io.github.shigeya_t.bonview.SessionState.Connection
import io.github.shigeya_t.bonview.captionLanguageName
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import kotlinx.coroutines.delay

/** What is shown over the picture. */
private enum class TvPanel { NONE, MENU, CHANNELS, PROGRAM, AUDIO, INFO }

private val panelColor = Color(0xF0181A20)
/** TVs may cut off the edges of the picture: controls keep this far away from them. */
private val safeHorizontal = 48.dp
private val safeVertical = 27.dp

/**
 * The player on a TV, for a remote control: always the picture in full screen. Up / Down (and the
 * channel buttons) step through the channels, Left opens the channel list, Right the programme,
 * OK a menu with everything else; Back closes what is open, then leaves the app. While a recorded
 * file is open, Left / Right skip in it instead.
 */
@Composable
fun TvPlayerScreen(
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
  val stopped by model.stopped.collectAsState()
  val entries by model.entries.collectAsState()
  val captions by model.captions.collectAsState()
  val showCaptions by model.showCaptions.collectAsState()
  val captionStyle by model.captionStyle.collectAsState()

  var panel by remember { mutableStateOf(TvPanel.NONE) }
  /** Grows with every button pressed: the menu and the lists stay while they are used. */
  var keyCount by remember { mutableIntStateOf(0) }
  var bannerCount by remember { mutableIntStateOf(0) }
  var banner by remember { mutableStateOf(false) }
  val root = remember { FocusRequester() }
  BackHandler(enabled = panel != TvPanel.NONE) { panel = TvPanel.NONE }

  val pickTsFile = rememberTsFilePicker(model)
  val message = tvMessage(
    state, localNetwork, profiles.isEmpty(), stopped, onRequestLocalNetwork, onAddServer, onSettings, pickTsFile,
    play = model::play, connect = model::connect,
  )
  val asking = message?.primary != null
  // Nothing open: the picture has the focus, unless a message offers buttons.
  LaunchedEffect(panel, asking) { if (panel == TvPanel.NONE && !asking) root.requestWhenAttached() }
  // The channel and programme, for a few seconds after a channel change.
  LaunchedEffect(state.current, state.selectedService, state.connection == Connection.CONNECTED, bannerCount) {
    banner = true
    delay(5000)
    banner = false
  }
  LaunchedEffect(panel, keyCount) {
    when (panel) {
      TvPanel.MENU -> delay(10_000)
      TvPanel.CHANNELS, TvPanel.AUDIO -> delay(60_000)
      else -> return@LaunchedEffect
    }
    panel = TvPanel.NONE
  }
  // A new server has no channel list yet: offer the scan, once.
  var offeredScan by rememberSaveable { mutableStateOf(false) }
  val needsScan = state.connection == Connection.CONNECTED && entries.isEmpty()
  LaunchedEffect(needsScan) {
    if (needsScan && !offeredScan) {
      offeredScan = true
      panel = TvPanel.CHANNELS
    }
  }

  val step = { delta: Int -> model.stepChannel(delta); bannerCount++ }
  val file = state.file
  val inFile = { action: () -> Unit -> action(); bannerCount++ }
  // OK acts when it is released (and was pressed here): its release would otherwise click the
  // button of the menu that has just got the focus.
  var okPressed by remember { mutableStateOf(false) }
  Box(
    Modifier.fillMaxSize().background(Color.Black)
      .onPreviewKeyEvent { if (it.type == KeyEventType.KeyDown) keyCount++; false }
      .onKeyEvent { e ->
        val picture = panel == TvPanel.NONE && !asking
        if (e.isOk && picture) {
          if (e.type == KeyEventType.KeyDown) {
            okPressed = true
          } else if (okPressed) {
            okPressed = false
            panel = TvPanel.MENU
          }
          return@onKeyEvent true
        }
        val action: (() -> Unit)? = when (e.key) {
          Key.ChannelUp -> ({ step(1) })
          Key.ChannelDown -> ({ step(-1) })
          Key.DirectionUp -> if (picture) ({ step(1) }) else null
          Key.DirectionDown -> if (picture) ({ step(-1) }) else null
          Key.DirectionLeft -> if (!picture) null else if (file != null) ({ inFile(model::skipFileBack) }) else ({ panel = TvPanel.CHANNELS })
          Key.DirectionRight -> if (!picture) null else if (file != null) ({ inFile(model::skipFileForward) }) else ({ panel = TvPanel.PROGRAM })
          Key.Menu -> if (!asking) ({ panel = if (panel == TvPanel.MENU) TvPanel.NONE else TvPanel.MENU }) else null
          Key.Info -> if (!asking) ({ panel = if (panel == TvPanel.PROGRAM) TvPanel.NONE else TvPanel.PROGRAM }) else null
          Key.Guide -> if (profiles.isNotEmpty()) onGuide else null
          Key.Settings -> onSettings
          Key.Captions -> ({ model.setShowCaptions(!showCaptions) })
          // Live TV can't pause: stop releases the stream and the tuner, play connects again.
          Key.MediaPlayPause -> when {
            file != null -> ({ inFile(model::toggleFilePause) })
            state.isPlaying -> ({ model.stopPlayback(byUser = true) })
            else -> model::play
          }
          Key.MediaPlay -> ({ inFile(model::play) })
          Key.MediaPause -> ({ inFile(model::pause) })
          Key.MediaStop -> ({ model.stopPlayback(byUser = true) })
          Key.MediaRewind -> if (file != null) ({ inFile { model.scanFile(forward = false) } }) else null
          Key.MediaFastForward -> if (file != null) ({ inFile { model.scanFile(forward = true) } }) else null
          Key.MediaPrevious, Key.MediaSkipBackward -> if (file != null) ({ inFile(model::skipFileBack) }) else null
          Key.MediaNext, Key.MediaSkipForward -> if (file != null) ({ inFile(model::skipFileForward) }) else null
          else -> null
        }
        if (action == null) return@onKeyEvent false
        // Not again while the button is held: each channel takes a moment to tune.
        if (e.type == KeyEventType.KeyDown && e.nativeKeyEvent.repeatCount == 0) action()
        true
      }
      .focusRequester(root).focusable(),
  ) {
    VideoSurface(model, Modifier.fillMaxSize())
    CaptionLayer(captions, showCaptions, captionStyle, state.videoWidth, state.videoHeight, Modifier.fillMaxSize())
    FileScanBadge(file, Modifier.align(Alignment.TopStart).padding(horizontal = safeHorizontal, vertical = safeVertical))
    message?.let { TvMessageBox(it, focus = panel == TvPanel.NONE, Modifier.align(Alignment.Center)) }

    val close = { panel = TvPanel.NONE }
    when (panel) {
      // Paused or 早送り / 早戻し: the position stays.
      TvPanel.NONE -> if ((banner || file?.playResumes == true) && !asking && (profiles.isNotEmpty() || file != null)) {
        TvInfoBar(state, model, Modifier.align(Alignment.BottomCenter)) {
          Text(
            if (file != null) "◀ 10秒戻る　　▶ 30秒進む　　決定 メニュー" else "▲▼ 選局　　◀ チャンネル一覧　　▶ 番組情報　　決定 メニュー",
            style = MaterialTheme.typography.bodySmall, color = Color.White.copy(alpha = 0.7f),
          )
        }
      }
      TvPanel.MENU -> TvInfoBar(state, model, Modifier.align(Alignment.BottomCenter)) {
        val first = Modifier.initialFocus()
        if (file != null) {
          Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            val resumes = file.playResumes
            TvMenuButton(if (resumes) Icons.Filled.PlayArrow else Icons.Filled.Pause, if (resumes) "再生" else "一時停止", first) { model.toggleFilePause() }
            if (file.canSeek) {
              TvMenuButton(Icons.Filled.FastRewind, "早戻し") { model.scanFile(forward = false) }
              TvMenuButton(Icons.Filled.Replay10, "10秒戻る") { model.skipFileBack() }
              TvMenuButton(Icons.Filled.Forward30, "30秒進む") { model.skipFileForward() }
              TvMenuButton(Icons.Filled.FastForward, "早送り") { model.scanFile(forward = true) }
            }
          }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
          TvMenuButton(Icons.AutoMirrored.Filled.List, "チャンネル", if (file == null) first else Modifier) { panel = TvPanel.CHANNELS }
          TvMenuButton(Icons.Filled.DateRange, "番組表", onClick = onGuide)
          TvMenuButton(Icons.Filled.Info, "番組情報") { panel = TvPanel.PROGRAM }
          TvMenuButton(Icons.Filled.ClosedCaption, "音声・字幕") { panel = TvPanel.AUDIO }
          TvMenuButton(Icons.Filled.Speed, "受信状態") { panel = TvPanel.INFO }
          if (state.isPlaying) {
            TvMenuButton(Icons.Filled.Stop, "停止") { close(); model.stopPlayback(byUser = true) }
          } else {
            TvMenuButton(Icons.Filled.PlayArrow, "再生") { close(); model.play() }
          }
          if (pickTsFile != null) TvMenuButton(Icons.Filled.Movie, "TSファイル") { close(); pickTsFile() }
          TvMenuButton(Icons.Filled.Settings, "設定", onClick = onSettings)
        }
      }
      TvPanel.CHANNELS -> TvSidePanel(Alignment.CenterStart) { TvChannels(state, model, onScan, onPicked = close) }
      TvPanel.PROGRAM -> TvSidePanel(Alignment.CenterEnd) { ProgramTab(state, Modifier.fillMaxSize()) }
      TvPanel.AUDIO -> TvSidePanel(Alignment.CenterEnd) { TvAudioCaptions(state, model) }
      TvPanel.INFO -> TvSidePanel(Alignment.CenterEnd) { InfoTab(state, model, Modifier.fillMaxSize()) }
    }
  }
}

// MARK: - Messages

/** A message over the picture; [primary] and the [others] are its buttons (label → action). */
private class TvMessage(
  val text: String,
  val primary: Pair<String, () -> Unit>? = null,
  val others: List<Pair<String, () -> Unit>> = emptyList(),
)

private fun tvMessage(
  state: SessionState,
  localNetwork: Boolean,
  noServer: Boolean,
  stopped: Boolean,
  onRequestLocalNetwork: () -> Unit,
  onAddServer: () -> Unit,
  onSettings: () -> Unit,
  pickTsFile: (() -> Unit)?,
  play: () -> Unit,
  connect: () -> Unit,
): TvMessage? {
  // Nothing plays: a recorded file is the other thing to watch, where one can be picked.
  val others = listOfNotNull(pickTsFile?.let { "TSファイルを再生…" to it }, "設定" to onSettings)
  // A file needs no server and no network.
  val file = state.connection == Connection.FILE
  return when {
    noServer && !file -> TvMessage(
      "BonDriver サーバーが登録されていません。\nBonDriverProxy(Ex) などを動かしているパソコンを登録してください。",
      "サーバーを追加" to onAddServer, others,
    )
    !localNetwork && !file -> TvMessage(
      "BonDriver サーバーに接続するには、ローカル ネットワークへのアクセス（付近のデバイス）を許可してください。",
      "許可する" to onRequestLocalNetwork, others,
    )
    stopped && state.connection == Connection.IDLE -> TvMessage("再生を停止しました", "再生" to play, others)
    state.connection == Connection.FAILED -> TvMessage(state.error ?: "接続できません", "再接続" to connect, others)
    state.connection == Connection.CONNECTING -> TvMessage("接続中…")
    state.locked -> TvMessage("チャンネルがロックされています（他のクライアントが使用中）")
    state.tuning -> TvMessage("選局中…")
    state.status.scrambled -> TvMessage("スクランブルが解除されていません。サーバー側でB25デコードを有効にしてください。")
    else -> null
  }
}

@Composable
private fun TvMessageBox(message: TvMessage, focus: Boolean, modifier: Modifier) {
  Column(
    modifier.padding(horizontal = 120.dp).background(Color.Black.copy(alpha = 0.7f), MaterialTheme.shapes.large).padding(24.dp),
    horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(20.dp),
  ) {
    Text(message.text, color = Color.White, style = MaterialTheme.typography.titleMedium, textAlign = TextAlign.Center)
    val primary = message.primary ?: return@Column
    // Also when a panel over it closes, and when the message changes.
    val first = Modifier.initialFocus(message.text to focus)
    Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
      TvButton(primary.first, first, primary.second)
      for ((label, action) in message.others) TvButton(label, onClick = action)
    }
  }
}

/** White while focused. One button whose colours change: replacing it would lose the focus. */
@Composable
private fun TvButton(label: String, modifier: Modifier = Modifier, onClick: () -> Unit) {
  var focused by remember { mutableStateOf(false) }
  OutlinedButton(
    onClick, modifier.onFocusChanged { focused = it.isFocused },
    colors = ButtonDefaults.outlinedButtonColors(
      containerColor = if (focused) Color.White else Color.Transparent, contentColor = if (focused) Color.Black else Color.White,
    ),
  ) { Text(label) }
}

// MARK: - Bottom bar

private val clockFormat = SimpleDateFormat("H:mm", Locale.JAPAN).apply { timeZone = TimeZone.getTimeZone("Asia/Tokyo") }

/** Channel, programme and what comes next, with [below] under them. */
@Composable
private fun TvInfoBar(state: SessionState, model: PlayerModel, modifier: Modifier, below: @Composable () -> Unit) {
  val now by produceState(System.currentTimeMillis()) {
    while (true) {
      delay(1000)
      value = System.currentTimeMillis()
    }
  }
  val entries by model.entries.collectAsState()
  val entry = entries.firstOrNull {
    it.channel.space == state.current?.space && it.channel.channel == state.current.index && it.service.id == state.selectedService
  }
  Column(
    modifier.fillMaxWidth()
      .background(Brush.verticalGradient(listOf(Color.Transparent, Color.Black.copy(alpha = 0.75f), Color.Black.copy(alpha = 0.9f))))
      .padding(start = safeHorizontal, end = safeHorizontal, top = 48.dp, bottom = safeVertical),
    verticalArrangement = Arrangement.spacedBy(6.dp),
  ) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
      entry?.let { StationLogo(model, it.channel.originalNetworkId, it.service.id, height = 24.dp) }
      Text(
        listOfNotNull(entry?.numberText, state.currentService?.name ?: state.current?.name ?: state.fileName ?: "BonView").joinToString(" "),
        color = Color.White, style = MaterialTheme.typography.titleLarge, maxLines = 1, overflow = TextOverflow.Ellipsis,
        modifier = Modifier.weight(1f),
      )
      Text(clockFormat.format(Date(now)), color = Color.White, style = MaterialTheme.typography.titleLarge)
    }
    state.present?.let { p ->
      Text(
        p.title, color = Color.White, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold,
        maxLines = 2, overflow = TextOverflow.Ellipsis,
      )
      Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        eventTimeText(p)?.let { Text(it, color = Color.White.copy(alpha = 0.85f), style = MaterialTheme.typography.bodyMedium) }
        val start = p.start
        val duration = p.duration
        if (start != null && duration != null && duration > 0) {
          LinearProgressIndicator(
            progress = { ((now / 1000.0 - start) / duration).toFloat().coerceIn(0f, 1f) },
            modifier = Modifier.width(200.dp),
          )
        }
      }
    }
    state.following?.let { n ->
      Text(
        "次: " + listOfNotNull(eventTimeText(n), n.title).joinToString(" "),
        color = Color.White.copy(alpha = 0.75f), style = MaterialTheme.typography.bodyMedium, maxLines = 1, overflow = TextOverflow.Ellipsis,
      )
    }
    state.file?.let { f ->
      Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        val duration = f.duration
        Text(fileTimeText(f.position), color = Color.White, style = MaterialTheme.typography.bodyMedium)
        LinearProgressIndicator(
          progress = { if (duration != null && duration > 0) (f.position / duration).toFloat().coerceIn(0f, 1f) else 0f },
          modifier = Modifier.weight(1f),
        )
        Text(duration?.let(::fileTimeText) ?: "--:--", color = Color.White, style = MaterialTheme.typography.bodyMedium)
      }
    }
    Spacer(Modifier.size(4.dp))
    below()
  }
}

@Composable
private fun TvMenuButton(icon: ImageVector, label: String, modifier: Modifier = Modifier, onClick: () -> Unit) {
  // Eight of them fit between the safe edges of a 960 dp wide screen.
  TvFocusable(onClick, modifier.width(100.dp)) {
    Column(
      Modifier.fillMaxWidth().padding(vertical = 10.dp),
      horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(4.dp),
    ) {
      Icon(icon, contentDescription = null)
      Text(label, style = MaterialTheme.typography.labelLarge, maxLines = 1)
    }
  }
}

// MARK: - Side panels

@Composable
private fun BoxScope.TvSidePanel(side: Alignment, content: @Composable () -> Unit) {
  val left = side == Alignment.CenterStart
  Box(
    Modifier.align(side).width(440.dp).fillMaxHeight().background(panelColor)
      .padding(top = safeVertical, bottom = safeVertical, start = if (left) safeHorizontal - 12.dp else 16.dp, end = if (left) 16.dp else safeHorizontal - 12.dp),
  ) {
    CompositionLocalProvider(LocalContentColor provides Color.White, content = content)
  }
}

/** Black on white while focused: readable from the sofa. */
@Composable
private fun TvFocusable(onClick: () -> Unit, modifier: Modifier = Modifier, content: @Composable () -> Unit) {
  var focused by remember { mutableStateOf(false) }
  Box(
    modifier.onFocusChanged { focused = it.isFocused }
      .clip(MaterialTheme.shapes.medium)
      .background(if (focused) Color.White else Color.Transparent)
      .clickable(interactionSource = null, indication = null, onClick = onClick),
  ) {
    CompositionLocalProvider(LocalContentColor provides if (focused) Color.Black else Color.White, content = content)
  }
}

private class TvChannel(
  val id: String,
  val number: String?,
  val name: String,
  val program: String?,
  val originalNetworkId: Int?,
  val serviceId: Int?,
  val selected: Boolean,
  val tune: () -> Unit,
)

/** The channel list, one tuning space at a time (Left / Right switch): the scanned one, or the BonDriver's before a scan. */
@Composable
private fun TvChannels(state: SessionState, model: PlayerModel, onScan: () -> Unit, onPicked: () -> Unit) {
  val entries by model.entries.collectAsState()
  val hidden by model.hidden.collectAsState()
  val onAir by model.onAir.collectAsState()
  val cur = state.current
  val scanned = entries.filter { it.id !in hidden }
  val spaces: List<Pair<String, List<TvChannel>>> = if (scanned.isNotEmpty()) {
    scanned.groupBy { it.channel.spaceName }.map { (name, list) ->
      name to list.map { e ->
        TvChannel(
          e.id, e.numberText, e.service.displayName, onAir[e.id]?.title, e.channel.originalNetworkId, e.service.id,
          selected = e.channel.space == cur?.space && e.channel.channel == cur.index && e.service.id == state.selectedService,
        ) { model.tune(e) }
      }
    }
  } else {
    state.spaces.filter { it.channels.isNotEmpty() }.map { s ->
      s.name to s.channels.map { c ->
        TvChannel("${c.space}-${c.index}", null, c.name, null, null, null, selected = c.space == cur?.space && c.index == cur.index) { model.tune(c) }
      }
    }
  }
  val offerScan = scanned.isEmpty() && state.connection == Connection.CONNECTED
  if (spaces.isEmpty() && !offerScan) {
    Text(
      "チャンネル一覧は、サーバーに接続すると表示されます。",
      modifier = Modifier.then(Modifier.initialFocus()).focusable().padding(12.dp),
    )
    return
  }
  var picked by remember { mutableIntStateOf(-1) }
  val index = (if (picked >= 0) picked else spaces.indexOfFirst { (_, l) -> l.any { it.selected } }).coerceIn(0, maxOf(spaces.size - 1, 0))
  val channels = spaces.getOrNull(index)?.second.orEmpty()
  Column(
    Modifier.fillMaxSize().onPreviewKeyEvent { e ->
      val delta = when (e.key) {
        Key.DirectionLeft -> -1
        Key.DirectionRight -> 1
        else -> return@onPreviewKeyEvent false
      }
      if (e.type == KeyEventType.KeyDown && spaces.size > 1) picked = (index + delta).mod(spaces.size)
      true
    },
  ) {
    Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
      Text(
        spaces.getOrNull(index)?.first ?: "チャンネル", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold,
        maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f),
      )
      if (spaces.size > 1) {
        Text("◀ ${index + 1}/${spaces.size} ▶", style = MaterialTheme.typography.bodyMedium, color = Color.White.copy(alpha = 0.7f))
      }
    }
    // A new list for each space, starting on the channel being watched, else on the first.
    key(index, offerScan) {
      val lead = if (offerScan) 1 else 0
      val watched = remember { channels.indexOfFirst { it.selected } }
      val start = if (offerScan || watched < 0) 0 else watched
      val list = rememberLazyListState(initialFirstVisibleItemIndex = (start - 3).coerceAtLeast(0))
      val first = Modifier.initialFocus()
      LazyColumn(Modifier.fillMaxSize(), state = list) {
        if (offerScan) {
          item(key = "scan") {
            TvFocusable(onScan, first.fillMaxWidth()) {
              Column(Modifier.padding(12.dp)) {
                Text("チャンネルスキャン", fontWeight = FontWeight.Bold)
                Text("放送局名とチャンネル番号の一覧を作ります。番組表にも必要です。", style = MaterialTheme.typography.bodySmall)
              }
            }
          }
        }
        itemsIndexed(channels, key = { _, c -> c.id }) { i, c ->
          TvFocusable({ onPicked(); c.tune() }, (if (lead == 0 && i == start) first else Modifier).fillMaxWidth()) { TvChannelRow(c, model) }
        }
      }
    }
  }
}

@Composable
private fun TvChannelRow(c: TvChannel, model: PlayerModel) {
  Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
    c.number?.let { Text(it, style = MaterialTheme.typography.titleSmall, modifier = Modifier.width(44.dp)) }
    if (c.serviceId != null) {
      StationLogo(model, c.originalNetworkId, c.serviceId, height = 20.dp, reserveSpace = true)
      Spacer(Modifier.width(10.dp))
    }
    Column(Modifier.weight(1f)) {
      Text(c.name, fontWeight = if (c.selected) FontWeight.Bold else FontWeight.Normal, maxLines = 1, overflow = TextOverflow.Ellipsis)
      c.program?.let {
        Text(
          it, style = MaterialTheme.typography.bodySmall, color = LocalContentColor.current.copy(alpha = 0.75f),
          maxLines = 1, overflow = TextOverflow.Ellipsis,
        )
      }
    }
    if (c.selected) Icon(Icons.Filled.PlayArrow, contentDescription = "視聴中", modifier = Modifier.size(20.dp))
  }
}

/** Services of the channel, audio streams, 二重音声 and captions; what there is a choice of. */
@Composable
private fun TvAudioCaptions(state: SessionState, model: PlayerModel) {
  val showCaptions by model.showCaptions.collectAsState()
  val style by model.captionStyle.collectAsState()
  val language by model.captionLanguage.collectAsState()
  val audioIndex by model.audioIndex.collectAsState()
  val dualMono by model.dualMono.collectAsState()
  val first = Modifier.initialFocus()
  Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
    TvHeader("字幕")
    TvChoice("字幕を表示", showCaptions, first) { model.setShowCaptions(!showCaptions) }
    if (state.selectedService != null && !state.hasCaptions) {
      Text(
        "この番組には字幕がありません", style = MaterialTheme.typography.bodySmall, color = Color.White.copy(alpha = 0.7f),
        modifier = Modifier.padding(horizontal = 12.dp, vertical = 4.dp),
      )
    }
    if (showCaptions) {
      for (s in CaptionStyle.entries) TvChoice(s.label, style == s) { model.setCaptionStyle(s) }
      if (state.captionLanguages.size > 1) {
        TvHeader("字幕の言語")
        state.captionLanguages.forEachIndexed { i, code -> TvChoice(captionLanguageName(code), language == i) { model.selectCaptionLanguage(i) } }
      }
    }
    if (state.audioCount >= 2) {
      TvHeader("音声")
      for (i in 0 until state.audioCount) TvChoice(state.audioLabels.getOrNull(i) ?: "音声${i + 1}", i == audioIndex) { model.selectAudio(i) }
    }
    if (state.status.dualMono) {
      TvHeader("二重音声")
      // 主 / 副 / 主+副 as on phones (modes: 0 主+副, 1 主, 2 副).
      val fallback = listOf("主+副", "主音声", "副音声")
      for (mode in listOf(1, 2, 0)) TvChoice(state.dualMonoLabels.getOrNull(mode) ?: fallback[mode], dualMono == mode) { model.setDualMono(mode) }
    }
    val services = state.services.filter { it.isViewable || it.id == state.selectedService }
    if (services.size > 1) {
      TvHeader("このチャンネルのサービス")
      for (s in services) TvChoice(s.name, s.id == state.selectedService) { model.selectService(s.id) }
    }
  }
}

@Composable
private fun TvHeader(text: String) {
  Text(
    text, style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.primary,
    modifier = Modifier.padding(start = 12.dp, end = 12.dp, top = 12.dp, bottom = 4.dp),
  )
}

@Composable
private fun TvChoice(label: String, selected: Boolean, modifier: Modifier = Modifier, onClick: () -> Unit) {
  TvFocusable(onClick, modifier.fillMaxWidth()) {
    Row(Modifier.padding(12.dp), verticalAlignment = Alignment.CenterVertically) {
      if (selected) Icon(Icons.Filled.Check, contentDescription = "選択中", modifier = Modifier.size(20.dp)) else Spacer(Modifier.size(20.dp))
      Spacer(Modifier.width(12.dp))
      Text(label, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
  }
}
