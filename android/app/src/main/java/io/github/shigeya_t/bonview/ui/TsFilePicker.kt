package io.github.shigeya_t.bonview.ui

import android.content.Context
import android.content.Intent
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import io.github.shigeya_t.bonview.PlayerModel

/**
 * 「TSファイルを再生…」: opens the system's file picker and plays what was picked ([onPlay] once it started),
 * or null where nothing can pick a file, as on most TVs.
 */
@Composable
fun rememberTsFilePicker(model: PlayerModel, onPlay: () -> Unit = {}): (() -> Unit)? {
  val canPick = rememberCanPickFiles()
  var error by remember { mutableStateOf<String?>(null) }
  val picker = rememberLauncherForActivityResult(OpenRecording) { uri ->
    if (uri == null) return@rememberLauncherForActivityResult
    error = model.playFile(uri)
    if (error == null) onPlay()
  }
  error?.let { message ->
    AlertDialog(
      onDismissRequest = { error = null },
      title = { Text("ファイルを再生できません") },
      text = { Text(message) },
      confirmButton = { TextButton(onClick = { error = null }) { Text("OK") } },
    )
  }
  // Recorded TS files have no dependable MIME type (video/mp2t, octet-stream, none): offer every file.
  return if (canPick) ({ picker.launch(arrayOf("*/*")) }) else null
}

/** The picker is not leaving the app: no `onUserLeaveHint`, which puts the picture in a PiP window before Android 12. */
private object OpenRecording : ActivityResultContracts.OpenDocument() {
  override fun createIntent(context: Context, input: Array<String>): Intent =
    super.createIntent(context, input).addFlags(Intent.FLAG_ACTIVITY_NO_USER_ACTION)
}

/** Most TVs have nothing to pick a file with. */
@Composable
internal fun rememberCanPickFiles(): Boolean {
  val tv = LocalTv.current
  val context = LocalContext.current
  return remember { !tv || canPickFiles(context) }
}

/** Something can pick a document; TVs answer with a stub that only says that nothing can. */
private fun canPickFiles(context: Context): Boolean {
  val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("*/*")
  val activity = intent.resolveActivity(context.packageManager) ?: return false
  return "stub" !in activity.packageName && "Stub" !in activity.className
}
