package io.github.shigeya_t.bonview.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import io.github.shigeya_t.bonview.NativeCore

/** What the app contains or builds on, with the licence texts bundled in assets/licenses. */
private data class LicenseItem(val title: String, val note: String, val files: List<String>)

private fun licenseItems(): List<LicenseItem> = listOf(
  LicenseItem("BonView", "MIT License", listOf("BonView-LICENSE.txt")),
  LicenseItem(
    "FFmpeg ${NativeCore.ffmpegVersion()}",
    "LGPL 2.1 以降。映像・音声のデコードに使っています（共有ライブラリとしてアプリに同梱）。" +
      "ソースコードは https://ffmpeg.org/releases/ から入手でき、BonView のリリースにも同梱しています。" +
      "Android 用のビルド手順（構成オプション）はリポジトリの scripts/build_ffmpeg_android.sh と scripts/ffmpeg_common.sh にあります。",
    listOf("FFmpeg/LICENSE.md", "FFmpeg/COPYING.LGPLv2.1"),
  ),
  LicenseItem("libaribcaption", "ARIB 外字の Unicode 対応表 (ISC License)", listOf("libaribcaption.txt")),
  LicenseItem(
    "Swift（標準ライブラリ、Foundation、Dispatch）",
    "Apache License 2.0（Runtime Library Exception 付き）。放送の受信・解析・再生の処理に使っています。",
    listOf("Apache-2.0.txt"),
  ),
  LicenseItem(
    "Android Jetpack (AndroidX)、Jetpack Compose、Kotlin、kotlinx.coroutines、LLVM libc++",
    "Apache License 2.0（LLVM libc++ は LLVM Exceptions 付き）。",
    listOf("Apache-2.0.txt"),
  ),
  LicenseItem(
    "Google Mobile Ads SDK / User Messaging Platform SDK",
    "広告の表示と、広告に関する同意の管理に使っています。Google の利用規約に従います（https://developers.google.com/admob/terms）。",
    emptyList(),
  ),
  LicenseItem("BonDriverProxy_Linux / BonDriverTunnel", "プロトコルの実装は各プロジェクト（MIT License）を参考にしています。", emptyList()),
)

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun LicensesScreen(onBack: () -> Unit) {
  val items = remember { licenseItems() }
  var open by rememberSaveable { mutableStateOf<String?>(null) }
  val item = items.firstOrNull { it.title == open }
  if (item != null) BackHandler { open = null }
  Scaffold(
    topBar = {
      TopAppBar(
        title = { Text(item?.title ?: "ライセンス", maxLines = 1) },
        navigationIcon = {
          IconButton(onClick = { if (item != null) open = null else onBack() }) {
            Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "戻る")
          }
        },
      )
    },
  ) { padding ->
    if (item != null) {
      LicenseText(item, Modifier.padding(padding))
    } else {
      LazyColumn(Modifier.padding(padding).fillMaxSize()) {
        items(items, key = { it.title }) { i ->
          Column(
            Modifier.fillMaxWidth()
              .clickable(enabled = i.files.isNotEmpty()) { open = i.title }
              .padding(horizontal = 16.dp, vertical = 12.dp),
          ) {
            Text(i.title)
            Text(i.note, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
          }
          HorizontalDivider()
        }
      }
    }
  }
}

@Composable
private fun LicenseText(item: LicenseItem, modifier: Modifier) {
  val assets = LocalContext.current.assets
  val texts = remember(item) {
    item.files.map { f ->
      runCatching { assets.open("licenses/$f").bufferedReader().use { it.readText() } }.getOrDefault("（$f が見つかりません）")
    }
  }
  SelectionContainer(modifier.fillMaxSize()) {
    Column(Modifier.verticalScroll(rememberScrollState()).padding(16.dp)) {
      Text(item.note, style = MaterialTheme.typography.bodyMedium)
      for (t in texts) {
        Spacer(Modifier.height(16.dp))
        Text(t, style = MaterialTheme.typography.bodySmall, fontFamily = FontFamily.Monospace)
      }
    }
  }
}
