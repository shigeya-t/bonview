package io.github.shigeya_t.bonview.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import io.github.shigeya_t.bonview.PlayerModel
import io.github.shigeya_t.bonview.ServerProfile

private sealed interface Screen {
  data object Player : Screen
  data object Settings : Screen
  data class EditServer(val profile: ServerProfile, val isNew: Boolean) : Screen
  data object Scan : Screen
  data object EditChannels : Screen
  data object Guide : Screen
}

@Composable
fun App(model: PlayerModel, onRequestLocalNetwork: () -> Unit) {
  MaterialTheme(colorScheme = if (isSystemInDarkTheme()) darkColorScheme() else lightColorScheme()) {
    var screen by remember { mutableStateOf<Screen>(Screen.Player) }
    when (val s = screen) {
      Screen.Player -> PlayerScreen(
        model,
        onSettings = { screen = Screen.Settings },
        onAddServer = { screen = Screen.EditServer(ServerProfile(), isNew = true) },
        onRequestLocalNetwork = onRequestLocalNetwork,
        onGuide = { screen = Screen.Guide },
        onScan = { screen = Screen.Scan },
      )
      Screen.Settings -> {
        BackHandler { screen = Screen.Player }
        SettingsScreen(
          model,
          onBack = { screen = Screen.Player },
          onEdit = { screen = Screen.EditServer(it, isNew = false) },
          onAdd = { screen = Screen.EditServer(ServerProfile(), isNew = true) },
          onScan = { screen = Screen.Scan },
          onEditChannels = { screen = Screen.EditChannels },
        )
      }
      Screen.Scan -> {
        val back = {
          if (model.state.value.scan?.running == true) model.cancelScan()
          screen = Screen.Player
        }
        BackHandler { back() }
        ScanScreen(model, onBack = back)
      }
      Screen.EditChannels -> {
        BackHandler { screen = Screen.Settings }
        ChannelEditScreen(model, onBack = { screen = Screen.Settings })
      }
      Screen.Guide -> {
        BackHandler { screen = Screen.Player }
        GuideScreen(model, onBack = { screen = Screen.Player }, onWatch = { screen = Screen.Player })
      }
      is Screen.EditServer -> {
        val back = { screen = if (model.profiles.value.isEmpty()) Screen.Player else Screen.Settings }
        BackHandler { back() }
        ServerEditor(
          s.profile, s.isNew,
          onCancel = back,
          onSave = { model.saveProfile(it); screen = Screen.Settings },
          onDelete = { model.deleteProfile(it.id); screen = Screen.Settings },
        )
      }
    }
  }
}
