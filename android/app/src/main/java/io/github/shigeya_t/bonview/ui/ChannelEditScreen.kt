package io.github.shigeya_t.bonview.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectDragGesturesAfterLongPress
import androidx.compose.foundation.gestures.scrollBy
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.DragHandle
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.zIndex
import io.github.shigeya_t.bonview.ChannelEntry
import io.github.shigeya_t.bonview.PlayerModel

/**
 * Order and visibility of the scanned channel list. A long press on a row picks it up to drag it
 * within its tuning space (the list scrolls while it is held near an edge); the ⋮ menu moves it to
 * the top, one place, or to the bottom.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ChannelEditScreen(model: PlayerModel, onBack: () -> Unit) {
  val entries by model.entries.collectAsState()
  val hidden by model.hidden.collectAsState()
  var confirmClear by remember { mutableStateOf(false) }
  if (confirmClear) {
    AlertDialog(
      onDismissRequest = { confirmClear = false },
      title = { Text("スキャン結果を消去しますか？") },
      text = { Text("チャンネル一覧と並び順、表示の設定が消えます。もう一度スキャンするまで、BonDriver のチャンネル一覧から選局します。") },
      confirmButton = {
        TextButton(onClick = { confirmClear = false; model.clearScan(); onBack() }) {
          Text("消去", color = MaterialTheme.colorScheme.error)
        }
      },
      dismissButton = { TextButton(onClick = { confirmClear = false }) { Text("キャンセル") } },
    )
  }
  val listState = rememberLazyListState()
  val drag = remember { ChannelDrag(model, listState) }
  val edge = with(LocalDensity.current) { 64.dp.toPx() }
  LaunchedEffect(drag.key) {
    if (drag.key == null) return@LaunchedEffect
    while (true) {
      withFrameNanos {}
      val speed = drag.edgeSpeed(edge)
      if (speed != 0f) drag.scrolled(listState.scrollBy(speed))
    }
  }
  val tv = LocalTv.current
  val first = Modifier.initialFocus()
  Scaffold(
    topBar = {
      TopAppBar(
        title = { Text("チャンネルの並べ替えと表示") },
        navigationIcon = { BackButton(onBack) },
        actions = { TextButton(onClick = { confirmClear = true }) { Text("スキャン結果を消去") } },
      )
    },
  ) { padding ->
    LazyColumn(Modifier.padding(padding).fillMaxSize(), state = listState) {
      item(key = "hint") {
        Text(
          (if (tv) "⋮ から並べ替えられます。" else "長押ししてドラッグすると並べ替えられます（⋮ から先頭・末尾へも移動できます）。") + "オフにしたチャンネルは一覧と番組表に表示されず、番組表の取得でも飛ばします。同じ名前のサブチャンネルは最初のスキャンでオフになります。",
          style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
          modifier = Modifier.padding(16.dp),
        )
      }
      for ((spaceName, list) in entries.groupBy { it.channel.spaceName }) {
        item(key = "space-$spaceName") { SectionHeader(spaceName) }
        list.forEachIndexed { i, e ->
          item(key = e.id) {
            val dragging = drag.key == e.id
            ChannelRow(
              entry = e, index = i, count = list.size, visible = e.id !in hidden, dragging = dragging,
              model = model, drag = drag, focus = if (e.id == entries.first().id) first else Modifier,
              modifier = if (dragging) {
                Modifier.zIndex(1f).graphicsLayer { translationY = drag.offset }
              } else {
                Modifier.animateItem(fadeInSpec = null, fadeOutSpec = null)
              },
            )
          }
        }
      }
    }
  }
}

@Composable
private fun ChannelRow(
  entry: ChannelEntry,
  index: Int,
  count: Int,
  visible: Boolean,
  dragging: Boolean,
  model: PlayerModel,
  drag: ChannelDrag,
  modifier: Modifier,
  focus: Modifier,
) {
  val haptics = LocalHapticFeedback.current
  val current by rememberUpdatedState(entry)
  var menu by remember { mutableStateOf(false) }
  Row(
    modifier
      .fillMaxWidth()
      .then(if (dragging) Modifier.shadow(6.dp) else Modifier)
      .background(if (dragging) MaterialTheme.colorScheme.surfaceContainerHigh else MaterialTheme.colorScheme.surface)
      .pointerInput(entry.id) {
        detectDragGesturesAfterLongPress(
          onDragStart = {
            haptics.performHapticFeedback(HapticFeedbackType.LongPress)
            drag.start(current)
          },
          onDragEnd = { drag.end() },
          onDragCancel = { drag.end() },
        ) { change, amount ->
          change.consume()
          drag.by(amount.y)
        }
      }
      .padding(start = 16.dp, end = 4.dp),
    verticalAlignment = Alignment.CenterVertically,
  ) {
    Text(
      entry.numberText ?: "", style = MaterialTheme.typography.labelLarge,
      color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.width(44.dp),
    )
    Column(Modifier.weight(1f).padding(vertical = 8.dp)) {
      Text(entry.service.displayName, maxLines = 1, overflow = TextOverflow.Ellipsis)
      Text(
        entry.channel.channelName, style = MaterialTheme.typography.bodySmall,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
      )
    }
    if (!LocalTv.current) {
      Icon(
        Icons.Filled.DragHandle, contentDescription = null,
        tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(horizontal = 4.dp),
      )
    }
    Box {
      IconButton(onClick = { menu = true }, modifier = focus.tvFocusFrame(CircleShape)) { Icon(Icons.Filled.MoreVert, contentDescription = "移動") }
      DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
        DropdownMenuItem(text = { Text("先頭へ移動") }, enabled = index > 0, onClick = { menu = false; model.moveTo(entry, 0) })
        DropdownMenuItem(text = { Text("1 つ上へ") }, enabled = index > 0, onClick = { menu = false; model.move(entry, -1) })
        DropdownMenuItem(text = { Text("1 つ下へ") }, enabled = index < count - 1, onClick = { menu = false; model.move(entry, 1) })
        DropdownMenuItem(
          text = { Text("末尾へ移動") }, enabled = index < count - 1,
          onClick = { menu = false; model.moveTo(entry, count - 1) },
        )
      }
    }
    Switch(checked = visible, onCheckedChange = { model.setHidden(entry, !it) }, modifier = Modifier.tvFocusFrame(CircleShape))
  }
}

/**
 * The row being dragged: [offset] is how far it is drawn from its place in the list. When its middle
 * passes into a neighbour of the same tuning space, it takes that place in the model (saved when the
 * drag ends) and [offset] is corrected so the row stays under the finger. No further move until the
 * list has been laid out with the new order.
 */
private class ChannelDrag(private val model: PlayerModel, private val list: LazyListState) {
  var key by mutableStateOf<String?>(null)
    private set
  var offset by mutableFloatStateOf(0f)
    private set
  private var entry: ChannelEntry? = null
  /** List index the row moves to with the last change, until the layout shows it there. */
  private var pendingIndex: Int? = null

  fun start(e: ChannelEntry) {
    entry = e
    key = e.id
    offset = 0f
    pendingIndex = null
  }

  fun by(dy: Float) {
    offset += dy
    moveIfPassed()
  }

  /** The list scrolled under the held row: keep it under the finger. */
  fun scrolled(dy: Float) {
    offset += dy
    moveIfPassed()
  }

  fun end() {
    if (key != null) model.saveOrder()
    key = null
    entry = null
    offset = 0f
    pendingIndex = null
  }

  /** Scroll speed (pixels a frame) while the row is held within [edge] of the list's ends. */
  fun edgeSpeed(edge: Float): Float {
    val info = list.layoutInfo
    val item = info.visibleItemsInfo.firstOrNull { it.key == key } ?: return 0f
    val top = item.offset + offset
    val bottom = top + item.size
    val start = info.viewportStartOffset + edge
    val end = info.viewportEndOffset - edge
    return when {
      top < start -> -((start - top) / edge).coerceAtMost(1f) * 20f
      bottom > end -> ((bottom - end) / edge).coerceAtMost(1f) * 20f
      else -> 0f
    }
  }

  private fun moveIfPassed() {
    val e = entry ?: return
    val items = list.layoutInfo.visibleItemsInfo
    val item = items.firstOrNull { it.key == e.id } ?: return
    pendingIndex?.let { if (item.index != it) return }
    pendingIndex = null
    val middle = item.offset + offset + item.size / 2f
    val ids = model.spaceEntries(e).map { it.id }
    val target = items.firstOrNull {
      it.key != e.id && it.key in ids && middle > it.offset && middle < it.offset + it.size
    } ?: return
    model.moveTo(e, ids.indexOf(target.key as String), save = false)
    offset += item.offset - target.offset
    pendingIndex = target.index
  }
}
