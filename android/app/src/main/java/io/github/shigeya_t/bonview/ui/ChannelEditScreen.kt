package io.github.shigeya_t.bonview.ui

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.KeyboardArrowUp
import androidx.compose.material3.AlertDialog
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
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import io.github.shigeya_t.bonview.PlayerModel

/** Order and visibility of the scanned channel list. */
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
  Scaffold(
    topBar = {
      TopAppBar(
        title = { Text("チャンネルの並べ替えと表示") },
        navigationIcon = { IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "戻る") } },
        actions = { TextButton(onClick = { confirmClear = true }) { Text("スキャン結果を消去") } },
      )
    },
  ) { padding ->
    LazyColumn(Modifier.padding(padding).fillMaxSize()) {
      item(key = "hint") {
        Text(
          "オフにしたチャンネルは一覧と番組表に表示されず、番組表の取得でも飛ばします。同じ名前のサブチャンネルは最初のスキャンでオフになります。",
          style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
          modifier = Modifier.padding(16.dp),
        )
      }
      for ((spaceName, list) in entries.groupBy { it.channel.spaceName }) {
        item(key = "space-$spaceName") { SectionHeader(spaceName) }
        list.forEachIndexed { i, e ->
          item(key = e.id) {
            Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = 4.dp), verticalAlignment = Alignment.CenterVertically) {
              Text(
                e.numberText ?: "", style = MaterialTheme.typography.labelLarge,
                color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.width(44.dp),
              )
              Column(Modifier.weight(1f)) {
                Text(e.service.displayName, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(
                  e.channel.channelName, style = MaterialTheme.typography.bodySmall,
                  color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
              }
              IconButton(onClick = { model.move(e, -1) }, enabled = i > 0) {
                Icon(Icons.Filled.KeyboardArrowUp, contentDescription = "上へ")
              }
              IconButton(onClick = { model.move(e, 1) }, enabled = i < list.size - 1) {
                Icon(Icons.Filled.KeyboardArrowDown, contentDescription = "下へ")
              }
              Switch(checked = e.id !in hidden, onCheckedChange = { model.setHidden(e, !it) })
            }
          }
        }
      }
    }
  }
}
