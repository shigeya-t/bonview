package io.github.shigeya_t.bonview.ui

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import android.widget.Toast
import androidx.activity.compose.LocalActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.FileOpen
import androidx.compose.material.icons.filled.Movie
import androidx.compose.material.icons.filled.Remove
import androidx.compose.material.icons.filled.Save
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.FilterChipDefaults
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.RadioButton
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
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import io.github.shigeya_t.bonview.Ads
import io.github.shigeya_t.bonview.BuildConfig
import io.github.shigeya_t.bonview.DeinterlaceMode
import io.github.shigeya_t.bonview.NativeCore
import io.github.shigeya_t.bonview.PlayerModel
import io.github.shigeya_t.bonview.ServerProfile
import io.github.shigeya_t.bonview.SessionState
import io.github.shigeya_t.bonview.SettingsBackup
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.nio.charset.Charset
import java.nio.charset.CodingErrorAction
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SettingsScreen(
  model: PlayerModel,
  ads: Ads,
  onBack: () -> Unit,
  onEdit: (ServerProfile) -> Unit,
  onAdd: () -> Unit,
  onImported: (ServerProfile) -> Unit,
  onScan: () -> Unit,
  onEditChannels: () -> Unit,
  onLicenses: () -> Unit,
) {
  val activity = LocalActivity.current
  val profiles by model.profiles.collectAsState()
  val scanned by model.scanned.collectAsState()
  val autoGrab by model.epgAutoGrab.collectAsState()
  val backgroundPlayback by model.backgroundPlayback.collectAsState()
  val deinterlace by model.deinterlace.collectAsState()
  val currentId by model.currentProfileId.collectAsState()
  val connected by model.stateOf { it.connection == SessionState.Connection.CONNECTED }
  val ffmpegVersion = remember { NativeCore.ffmpegVersion() }
  val context = LocalContext.current
  var importError by remember { mutableStateOf<String?>(null) }
  var fileError by remember { mutableStateOf<String?>(null) }
  // Recorded TS files have no dependable MIME type (video/mp2t, octet-stream, none): offer every file.
  val tsPicker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
    if (uri == null) return@rememberLauncherForActivityResult
    val error = model.playFile(uri)
    if (error == null) onBack() else fileError = error
  }
  var pendingBackup by remember { mutableStateOf<SettingsBackup?>(null) }
  var exportError by remember { mutableStateOf<String?>(null) }
  val scope = rememberCoroutineScope()
  // A BonView settings file (written by 「設定を書き出す…」), else a BonDriver .ini / .conf.
  val importer = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
    if (uri == null) return@rememberLauncherForActivityResult
    runCatching { readConfigFile(context, uri) }
      .mapCatching { (text, name) ->
        SettingsBackup.parse(text)?.let { return@mapCatching it }
        require(text.length <= MAX_CONFIG_SIZE) { "設定ファイルとしては大きすぎます" }
        ServerProfile.fromConfigFile(text, name).getOrThrow()
      }
      .onSuccess { result ->
        when (result) {
          is SettingsBackup -> pendingBackup = result
          is ServerProfile -> onImported(result)
        }
      }
      .onFailure { importError = it.message ?: "設定ファイルを読めません" }
  }
  val exporter = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/json")) { uri ->
    if (uri == null) return@rememberLauncherForActivityResult
    val bytes = model.exportSettings()
    scope.launch {
      val result = withContext(Dispatchers.IO) {
        runCatching {
          context.contentResolver.openOutputStream(uri, "wt")?.use { it.write(bytes) } ?: error("ファイルを作れません")
        }
      }
      result
        .onSuccess { Toast.makeText(context, "設定を書き出しました", Toast.LENGTH_SHORT).show() }
        .onFailure { exportError = it.message ?: "ファイルを作れません" }
    }
  }
  pendingBackup?.let { backup ->
    val replaced = backup.profiles.count { p -> profiles.any { it.id.equals(p.id, ignoreCase = true) } }
    AlertDialog(
      onDismissRequest = { pendingBackup = null },
      title = { Text("設定を読み込みますか？") },
      text = {
        Text(
          "サーバー ${backup.profiles.size} 件と、それぞれのチャンネルリスト、表示の設定を読み込みます。" +
            (if (replaced > 0) "\n今あるサーバーのうち同じもの $replaced 件は、ファイルの内容で置き換えられます。" else ""),
        )
      },
      confirmButton = {
        TextButton(onClick = {
          pendingBackup = null
          model.importSettings(backup)
          Toast.makeText(context, "設定を読み込みました", Toast.LENGTH_SHORT).show()
        }) { Text("読み込む") }
      },
      dismissButton = { TextButton(onClick = { pendingBackup = null }) { Text("キャンセル") } },
    )
  }
  exportError?.let { message ->
    AlertDialog(
      onDismissRequest = { exportError = null },
      title = { Text("設定を書き出せません") },
      text = { Text(message) },
      confirmButton = { TextButton(onClick = { exportError = null }) { Text("OK") } },
    )
  }
  importError?.let { message ->
    AlertDialog(
      onDismissRequest = { importError = null },
      title = { Text("設定ファイルを読み込めません") },
      text = { Text(message) },
      confirmButton = { TextButton(onClick = { importError = null }) { Text("OK") } },
    )
  }
  fileError?.let { message ->
    AlertDialog(
      onDismissRequest = { fileError = null },
      title = { Text("ファイルを再生できません") },
      text = { Text(message) },
      confirmButton = { TextButton(onClick = { fileError = null }) { Text("OK") } },
    )
  }
  val tv = LocalTv.current
  // Most TVs have nothing to pick a file with.
  val canPickFiles = remember { !tv || canPickFiles(context) }
  val first = Modifier.initialFocus()
  Scaffold(
    topBar = {
      TopAppBar(
        title = { Text("設定") },
        navigationIcon = { BackButton(onBack) },
      )
    },
  ) { padding ->
    Column(Modifier.padding(padding).fillMaxSize().verticalScroll(rememberScrollState())) {
      SectionHeader("BonDriver サーバー")
      for (p in profiles) {
        // The edit button beside the row, not in it, where a remote control could not reach it.
        Row(Modifier.padding(end = 8.dp), verticalAlignment = Alignment.CenterVertically) {
          Row(
            Modifier.weight(1f)
              .then(if (p.id == (currentId ?: profiles.first().id)) first else Modifier)
              .selectable(selected = p.id == currentId, role = Role.RadioButton) { model.selectProfile(p.id) }
              .padding(start = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
          ) {
            RadioButton(selected = p.id == currentId, onClick = null, modifier = Modifier.padding(12.dp))
            Column(Modifier.weight(1f).padding(vertical = 8.dp)) {
              Text(p.displayName)
              Text(
                "${p.address}:${p.port}  ${p.bonDriver}",
                style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
              )
              if (p.id == currentId && connected) {
                Text("接続中", style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.primary)
              }
            }
          }
          IconButton(onClick = { onEdit(p) }, modifier = Modifier.tvFocusFrame(CircleShape)) { Icon(Icons.Filled.Edit, contentDescription = "編集") }
        }
      }
      Row(
        (if (profiles.isEmpty()) first else Modifier).fillMaxWidth().clickable(onClick = onAdd).padding(horizontal = 20.dp, vertical = 14.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
      ) {
        Icon(Icons.Filled.Add, contentDescription = null)
        Text("サーバーを追加")
      }
      if (canPickFiles) Row(
        Modifier.fillMaxWidth().clickable { importer.launch(arrayOf("*/*")) }.padding(horizontal = 20.dp, vertical = 14.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
      ) {
        Icon(Icons.Filled.FileOpen, contentDescription = null)
        Column {
          Text("設定ファイルから読み込む…")
          Text(
            "BonDriver_Proxy.ini / .conf、BonDriver_Tunnel の ini、BonView で書き出した設定",
            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
          )
        }
      }
      if (canPickFiles && profiles.isNotEmpty()) {
        Row(
          Modifier.fillMaxWidth()
            .clickable {
              val date = SimpleDateFormat("yyyyMMdd", Locale.US).format(Date())
              exporter.launch("BonView設定_$date.json")
            }
            .padding(horizontal = 20.dp, vertical = 14.dp),
          verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
          Icon(Icons.Filled.Save, contentDescription = null)
          Column {
            Text("設定を書き出す…")
            Text(
              "サーバー（アドレスを含む）、チャンネルリスト、表示の設定を 1 つのファイルに保存します。番組表は含みません",
              style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
          }
        }
      }
      if (profiles.isNotEmpty()) {
        HorizontalDivider()
        SectionHeader("チャンネル")
        SettingsRow(
          "チャンネルスキャン",
          if (scanned.isEmpty()) "未スキャン" else "${scanned.size} 物理チャンネル",
          enabled = connected,
          onClick = onScan,
        )
        SettingsRow("チャンネルの並べ替えと表示", null, enabled = scanned.isNotEmpty(), onClick = onEditChannels)
        HorizontalDivider()
        SectionHeader("番組表")
        Row(
          Modifier.fillMaxWidth().toggleable(autoGrab, role = Role.Switch, onValueChange = model::setEpgAutoGrab).padding(horizontal = 16.dp, vertical = 8.dp),
          verticalAlignment = Alignment.CenterVertically,
        ) {
          Column(Modifier.weight(1f)) {
            Text("自動取得")
            Text(
              "接続中、6時間ごとに別の接続で全局の番組表を取得します（空きチューナーが必要です）",
              style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
          }
          Switch(checked = autoGrab, onCheckedChange = null)
        }
        GuideGrabStatus(model, Modifier.padding(horizontal = 16.dp, vertical = 8.dp))
        SettingsRow("番組表を消去", null, enabled = true, onClick = model::clearEpg)
      }
      if (canPickFiles) {
        HorizontalDivider()
        SectionHeader("ファイル")
      }
      if (canPickFiles) Row(
        Modifier.fillMaxWidth().clickable { tsPicker.launch(arrayOf("*/*")) }.padding(horizontal = 20.dp, vertical = 14.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
      ) {
        Icon(Icons.Filled.Movie, contentDescription = null)
        Column {
          Text("TSファイルを再生…")
          Text(
            "録画した .ts / .m2ts ファイルを、サーバーの代わりに再生します",
            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
          )
        }
      }
      HorizontalDivider()
      SectionHeader("再生")
      // A TV stops when the app is left.
      if (!tv) Row(
        Modifier.fillMaxWidth().toggleable(backgroundPlayback, role = Role.Switch, onValueChange = model::setBackgroundPlayback)
          .padding(horizontal = 16.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
      ) {
        Column(Modifier.weight(1f)) {
          Text("バックグラウンドで音声を再生")
          Text(
            "ほかのアプリに切り替えたり画面を消したりしても音声を再生し続けます。ホーム画面に戻ると、映像は小さなウインドウ（ピクチャー・イン・ピクチャー）で表示します",
            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
          )
        }
        Switch(checked = backgroundPlayback, onCheckedChange = null)
      }
      Text(
        "インターレース解除",
        Modifier.padding(start = 16.dp, end = 16.dp, top = 8.dp),
      )
      Text(
        "地上デジタルや BS の 1080i の番組で使います。29.97p にすると、なめらかさと引き換えに GPU の処理が軽くなります",
        style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.padding(horizontal = 16.dp),
      )
      for (mode in DeinterlaceMode.entries) {
        Row(
          Modifier.fillMaxWidth().selectable(selected = deinterlace == mode, role = Role.RadioButton) { model.setDeinterlace(mode) }
            .padding(horizontal = 8.dp),
          verticalAlignment = Alignment.CenterVertically,
        ) {
          RadioButton(selected = deinterlace == mode, onClick = null, modifier = Modifier.padding(8.dp))
          Text(mode.label)
        }
      }
      HorizontalDivider()
      SectionHeader("情報")
      Text(
        "BonView ${BuildConfig.VERSION_NAME}\nFFmpeg $ffmpegVersion (LGPL 2.1)",
        style = MaterialTheme.typography.bodySmall,
        modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
      )
      SettingsRow("ライセンス", null, enabled = true, onClick = onLicenses)
      // Where the consent rules (GDPR) need a way back to the choices made in Google's form.
      if (ads.privacyOptionsRequired && activity != null) {
        SettingsRow("広告のプライバシー設定", null, enabled = true) { ads.showPrivacyOptions(activity) }
      }
    }
  }
}

@Composable
private fun SettingsRow(title: String, detail: String?, enabled: Boolean, onClick: () -> Unit) {
  val alpha = if (enabled) 1f else 0.4f
  Column(
    Modifier.fillMaxWidth().clickable(enabled = enabled, onClick = onClick).padding(horizontal = 16.dp, vertical = 12.dp),
  ) {
    Text(title, color = MaterialTheme.colorScheme.onSurface.copy(alpha = alpha))
    if (detail != null) {
      Text(detail, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = alpha))
    }
  }
}

@Composable
internal fun SectionHeader(text: String) {
  Text(
    text, style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.primary,
    modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 16.dp, bottom = 4.dp),
  )
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ServerEditor(
  initial: ServerProfile,
  isNew: Boolean,
  onCancel: () -> Unit,
  onSave: (ServerProfile) -> Unit,
  onDelete: (ServerProfile) -> Unit,
) {
  var p by remember { mutableStateOf(initial) }
  var portText by remember { mutableStateOf(initial.port.toString()) }
  val port = portText.toIntOrNull()?.takeIf { it in 1..65535 }
  val valid = p.address.isNotBlank() && port != null
  val tv = LocalTv.current
  val first = Modifier.initialFocus()
  Scaffold(
    topBar = {
      TopAppBar(
        title = { Text(if (isNew) "サーバーを追加" else "サーバーを編集") },
        navigationIcon = { BackButton(onCancel) },
        actions = { TextButton(onClick = { onSave(p.copy(port = port ?: p.port)) }, enabled = valid) { Text("保存") } },
      )
    },
  ) { padding ->
    Column(
      Modifier.padding(padding).fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp),
      verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
      FormField(p.name, { p = p.copy(name = it) }, "表示名")
      Text("接続方式", style = MaterialTheme.typography.labelLarge)
      FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        for (kind in ServerProfile.Kind.entries) {
          FilterChip(
            modifier = (if (kind == p.kind) first else Modifier).tvFocusFrame(FilterChipDefaults.shape),
            selected = p.kind == kind,
            onClick = {
              if (p.kind != kind) {
                // Keep a custom port; switch the default one.
                if (portText == p.kind.defaultPort.toString()) portText = kind.defaultPort.toString()
                p = p.copy(kind = kind)
              }
            },
            label = { Text(kind.label) },
          )
        }
      }
      FormField(p.address, { p = p.copy(address = it) }, "アドレス", keyboardType = KeyboardType.Uri)
      FormField(
        portText, { portText = it.filter(Char::isDigit).take(5) }, "ポート", isError = port == null, keyboardType = KeyboardType.Number,
      )
      when (p.kind) {
        ServerProfile.Kind.PROXY -> {
          FormField(p.bonDriver, { p = p.copy(bonDriver = it) }, "BonDriver", placeholder = "BonDriver_PT3-T.dll / ProxyExのグループ名")
          Text("チャンネルロック", style = MaterialTheme.typography.labelLarge)
          FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            val locks = listOf(0 to "なし (0)", 1 to "1", 2 to "2", 3 to "3", 255 to "占有 (255)")
            // Any other value (from an .ini) is listed too, so it stays visible and selected.
            val all = if (locks.any { it.first == p.channelLock }) locks else locks + (p.channelLock to "${p.channelLock}")
            for ((value, label) in all) {
              FilterChip(
                selected = p.channelLock == value, onClick = { p = p.copy(channelLock = value) }, label = { Text(label) },
                modifier = Modifier.tvFocusFrame(FilterChipDefaults.shape),
              )
            }
          }
          Row(
            Modifier.fillMaxWidth().toggleable(p.requestB25, role = Role.Switch) { p = p.copy(requestB25 = it) }.padding(vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
          ) {
            Text("サーバーにスクランブル解除を要求 (B25)", Modifier.weight(1f))
            Switch(checked = p.requestB25, onCheckedChange = null)
          }
        }
        ServerProfile.Kind.TUNNEL -> {
          FormField(p.bonDriver, { p = p.copy(bonDriver = it) }, "接続先BonDriver (ORIGIN)", placeholder = "PT3-T")
          Text(
            "ORIGIN はサーバー側の BonDriver_*.dll の * 部分です（BonDriverTunnel.exe と同じフォルダに置いたもの）。BonDriverLocalProxy と多段接続する場合は Proxy0_PT3-T のように指定します。チャンネルロックはありません。",
            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
          )
        }
      }
      SecondsStepper("接続タイムアウト", p.connectTimeout) { p = p.copy(connectTimeout = it) }
      if (p.kind == ServerProfile.Kind.TUNNEL) {
        SecondsStepper("送受信タイムアウト", p.sendRecvTimeout) { p = p.copy(sendRecvTimeout = it) }
      }
      // Where a remote control gets to after the last field, too.
      if (tv) Button(onClick = { onSave(p.copy(port = port ?: p.port)) }, enabled = valid, modifier = Modifier.tvFocusFrame(ButtonDefaults.shape)) { Text("保存") }
      if (!isNew) {
        TextButton(onClick = { onDelete(initial) }) { Text("このサーバーを削除", color = MaterialTheme.colorScheme.error) }
      }
    }
  }
}

/** "label: N 秒" with − / + buttons (1–120 s), like the Apple apps' Stepper. */
@Composable
private fun SecondsStepper(label: String, value: Int, onChange: (Int) -> Unit) {
  Row(verticalAlignment = Alignment.CenterVertically) {
    Text("$label: $value 秒", Modifier.weight(1f))
    IconButton(onClick = { onChange(value - 1) }, enabled = value > ServerProfile.TIMEOUTS.first) {
      Icon(Icons.Filled.Remove, contentDescription = "$label を短く")
    }
    IconButton(onClick = { onChange(value + 1) }, enabled = value < ServerProfile.TIMEOUTS.last) {
      Icon(Icons.Filled.Add, contentDescription = "$label を長く")
    }
  }
}

/** Something can pick a document; TVs answer with a stub that only says that nothing can. */
private fun canPickFiles(context: Context): Boolean {
  val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("*/*")
  val activity = intent.resolveActivity(context.packageManager) ?: return false
  return "stub" !in activity.packageName && "Stub" !in activity.className
}

/** The text and name of a picked settings file. Windows .ini files are usually Shift_JIS; BonView's own are UTF-8. */
private fun readConfigFile(context: Context, uri: Uri): Pair<String, String> {
  val resolver = context.contentResolver
  val name = resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
    if (c.moveToFirst()) c.getString(0) else null
  } ?: uri.lastPathSegment?.substringAfterLast('/') ?: "BonDriver.ini"
  val bytes = resolver.openInputStream(uri)?.use { input ->
    // An .ini is a few hundred bytes, BonView's settings file with many scanned servers a few hundred KiB:
    // refuse anything that is clearly something else.
    val out = ByteArrayOutputStream()
    val buffer = ByteArray(8192)
    while (true) {
      val n = input.read(buffer)
      if (n < 0) break
      out.write(buffer, 0, n)
      require(out.size() <= MAX_SETTINGS_FILE_SIZE) { "設定ファイルとしては大きすぎます" }
    }
    out.toByteArray()
  } ?: throw IllegalArgumentException("ファイルを開けません")
  val utf8 = Charsets.UTF_8.newDecoder()
    .onMalformedInput(CodingErrorAction.REPORT).onUnmappableCharacter(CodingErrorAction.REPORT)
  val text = runCatching { utf8.decode(ByteBuffer.wrap(bytes)).toString() }
    .getOrElse { String(bytes, Charset.forName("windows-31j")) }
  return text.removePrefix("\uFEFF") to name
}

/** An .ini / .conf (as the native parser expects). */
private const val MAX_CONFIG_SIZE = 256 * 1024
/** BonView's own settings file. */
private const val MAX_SETTINGS_FILE_SIZE = 8 * 1024 * 1024
