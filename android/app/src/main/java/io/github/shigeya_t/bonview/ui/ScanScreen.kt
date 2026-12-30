package io.github.shigeya_t.bonview.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.selection.toggleable
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Checkbox
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import io.github.shigeya_t.bonview.PlayerModel
import io.github.shigeya_t.bonview.SessionState.Connection

/** Channel scan: pick tuning spaces, then watch the progress and what was found. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ScanScreen(model: PlayerModel, onBack: () -> Unit) {
  val state by model.state.collectAsState()
  // The scan this screen started (state.scan may still hold an earlier one).
  var startedAfter by remember { mutableStateOf<Int?>(null) }
  val scan = state.scan?.takeIf { s -> startedAfter.let { it != null && s.id > it } }
  val running = scan?.running == true
  val previous by model.scanned.collectAsState()
  // Tuning spaces never scanned before, or all on the first scan (as in the Apple apps).
  var selected by remember {
    val all = state.spaces.filter { it.channels.isNotEmpty() }.map { it.index }
    val scanned = previous.map { it.space }.toSet()
    mutableStateOf(all.filter { it !in scanned }.ifEmpty { all }.toSet())
  }

  Scaffold(
    topBar = {
      TopAppBar(
        title = { Text("チャンネルスキャン") },
        navigationIcon = {
          BackButton(onBack = { if (running) model.cancelScan(); onBack() })
        },
      )
    },
  ) { padding ->
    Column(Modifier.padding(padding).fillMaxSize()) {
      if (scan == null) {
        Text(
          "選んだチューニング空間のチャンネルを順に選局し、放送を探します。スキャン中は視聴できません。",
          style = MaterialTheme.typography.bodyMedium,
          modifier = Modifier.padding(16.dp),
        )
        LazyColumn(Modifier.weight(1f)) {
          items(state.spaces.filter { it.channels.isNotEmpty() }, key = { it.index }) { space ->
            val on = space.index in selected
            Row(
              Modifier.fillMaxWidth()
                .toggleable(on, role = Role.Checkbox) { selected = if (it) selected + space.index else selected - space.index }
                .padding(horizontal = 8.dp),
              verticalAlignment = Alignment.CenterVertically,
            ) {
              // The row toggles it: one stop for a remote control or a screen reader.
              Checkbox(checked = on, onCheckedChange = null, modifier = Modifier.padding(12.dp))
              Text(space.name, Modifier.weight(1f))
              val n = previous.count { it.space == space.index }
              Text(
                "${space.channels.size} ch" + if (n > 0) "・前回 $n 件" else "",
                style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.padding(end = 16.dp),
              )
            }
          }
        }
        Button(
          onClick = {
            startedAfter = state.scan?.id ?: -1
            model.startScan(selected)
          },
          enabled = selected.isNotEmpty() && state.connection == Connection.CONNECTED,
          modifier = Modifier.fillMaxWidth().padding(16.dp).then(Modifier.initialFocus()).tvFocusFrame(ButtonDefaults.shape),
        ) { Text("スキャン開始") }
        return@Column
      }

      Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        LinearProgressIndicator(
          progress = { if (scan.total > 0) scan.index.toFloat() / scan.total else 0f },
          modifier = Modifier.fillMaxWidth(),
        )
        Text(
          when {
            running -> "スキャン中 ${minOf(scan.index + 1, scan.total)}/${scan.total}  ${scan.current}"
            scan.error != null -> "スキャンが中断されました: ${scan.error}"
            scan.cancelled -> "スキャンを中止しました（保存されていた結果はそのままです）"
            else -> "${scan.found.size} 物理チャンネルが見つかりました"
          },
          style = MaterialTheme.typography.bodyMedium,
        )
      }
      HorizontalDivider()
      LazyColumn(Modifier.weight(1f)) {
        items(scan.found, key = { it.id }) { ch ->
          Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
              Text(
                "${ch.spaceName} ${ch.channelName}", style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.primary,
                modifier = Modifier.weight(1f),
              )
              Text(
                "TSID 0x%04X".format(ch.transportStreamId),
                style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
              )
            }
            Text(
              ch.services.filter { it.isViewable }.joinToString("、") { it.displayName }.ifEmpty { "（視聴できるサービスなし）" },
              maxLines = 2, overflow = TextOverflow.Ellipsis,
            )
          }
        }
      }
      if (running) {
        OutlinedButton(onClick = model::cancelScan, modifier = Modifier.fillMaxWidth().padding(16.dp).then(Modifier.initialFocus()).tvFocusFrame(ButtonDefaults.shape)) { Text("中止") }
      } else {
        Button(onClick = onBack, modifier = Modifier.fillMaxWidth().padding(16.dp).then(Modifier.initialFocus()).tvFocusFrame(ButtonDefaults.shape)) { Text("完了") }
      }
    }
  }
}
