package io.github.shigeya_t.bonview.ui

import android.app.Activity
import android.graphics.Rect
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import io.github.shigeya_t.bonview.Ads
import io.github.shigeya_t.bonview.BannerAd
import io.github.shigeya_t.bonview.PlayerModel
import io.github.shigeya_t.bonview.ServerProfile

private sealed interface Screen {
  data object Player : Screen
  data object Settings : Screen
  data class EditServer(val profile: ServerProfile, val isNew: Boolean) : Screen
  data object Scan : Screen
  data object EditChannels : Screen
  data object Guide : Screen
  data object Licenses : Screen
}

/**
 * The screens. In a picture-in-picture window only the picture is shown; the screens' state is
 * kept meanwhile and comes back with the full window.
 */
@Composable
fun App(
  model: PlayerModel,
  ads: Ads,
  onRequestLocalNetwork: () -> Unit,
  inPictureInPicture: Boolean,
  onPictureInPicture: (() -> Unit)?,
  onVideoBounds: (Rect) -> Unit,
) {
  MaterialTheme(colorScheme = if (isSystemInDarkTheme()) darkColorScheme() else lightColorScheme()) {
    var screen by remember { mutableStateOf<Screen>(Screen.Player) }
    val saved = rememberSaveableStateHolder()
    // Full screen chosen with the button or a swipe up. Kept, with landscape locked, while the
    // guide or settings opened from it is shown (the iOS app shows them as sheets over it).
    val activity = LocalContext.current as? Activity
    val orientation = remember(activity) { activity?.let { OrientationLock(it) } }
    var lockedFullScreen by rememberSaveable { mutableStateOf(false) }
    LaunchedEffect(orientation, lockedFullScreen) { if (lockedFullScreen) orientation?.lockLandscape() }
    DisposableEffect(orientation) { onDispose { orientation?.release() } }
    if (inPictureInPicture) {
      PictureInPictureContent(model)
      return@MaterialTheme
    }
    saved.SaveableStateProvider("screens") {
      when (val s = screen) {
        Screen.Player -> PlayerScreen(
          model,
          onSettings = { screen = Screen.Settings },
          onAddServer = { screen = Screen.EditServer(ServerProfile(), isNew = true) },
          onRequestLocalNetwork = onRequestLocalNetwork,
          onGuide = { screen = Screen.Guide },
          onScan = { screen = Screen.Scan },
          onPictureInPicture = onPictureInPicture,
          onVideoBounds = onVideoBounds,
          orientation = orientation,
          lockedFullScreen = lockedFullScreen,
          onLockedFullScreen = { lockedFullScreen = it },
          banner = { BannerAd(ads) },
        )
        Screen.Settings -> {
          BackHandler { screen = Screen.Player }
          SettingsScreen(
            model,
            ads,
            onBack = { screen = Screen.Player },
            onEdit = { screen = Screen.EditServer(it, isNew = false) },
            onImported = { screen = Screen.EditServer(it, isNew = true) },
            onAdd = { screen = Screen.EditServer(ServerProfile(), isNew = true) },
            onScan = { screen = Screen.Scan },
            onEditChannels = { screen = Screen.EditChannels },
            onLicenses = { screen = Screen.Licenses },
          )
        }
        Screen.Licenses -> {
          BackHandler { screen = Screen.Settings }
          LicensesScreen(onBack = { screen = Screen.Settings })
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
}

/** The PiP window: the picture and the captions. */
@Composable
private fun PictureInPictureContent(model: PlayerModel) {
  val videoWidth by model.stateOf { it.videoWidth }
  val videoHeight by model.stateOf { it.videoHeight }
  val captions by model.captions.collectAsState()
  val showCaptions by model.showCaptions.collectAsState()
  val captionStyle by model.captionStyle.collectAsState()
  Box(Modifier.fillMaxSize().background(Color.Black)) {
    VideoSurface(model, Modifier.fillMaxSize())
    CaptionLayer(captions, showCaptions, captionStyle, videoWidth, videoHeight, Modifier.fillMaxSize())
  }
}
