package io.github.shigeya_t.bonview.ui

import android.graphics.Rect
import androidx.activity.compose.BackHandler
import androidx.activity.compose.LocalActivity
import androidx.compose.foundation.background
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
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
import androidx.compose.ui.unit.dp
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
  val context = LocalContext.current
  val tv = remember { context.isTelevision }
  if (tv) {
    // Always dark: a TV is watched in a dim room.
    MaterialTheme(colorScheme = darkColorScheme()) {
      CompositionLocalProvider(LocalTv provides true) { TvFocusStyle { Box(Modifier.fillMaxSize().tvBack()) { TvApp(model, ads, onRequestLocalNetwork) } } }
    }
    return
  }
  MaterialTheme(colorScheme = if (isSystemInDarkTheme()) darkColorScheme() else lightColorScheme()) {
    var screen by remember { mutableStateOf<Screen>(Screen.Player) }
    val saved = rememberSaveableStateHolder()
    // Full screen chosen with the button or a swipe up. Kept, with landscape locked, while the
    // guide or settings opened from it is shown (the iOS app shows them as sheets over it).
    val activity = LocalActivity.current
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
        else -> OtherScreen(s, model, ads) { screen = it }
      }
    }
  }
}

/** On a TV: the player for a remote control, and the other screens within what every TV shows of the picture. */
@Composable
private fun TvApp(model: PlayerModel, ads: Ads, onRequestLocalNetwork: () -> Unit) {
  var screen by remember { mutableStateOf<Screen>(Screen.Player) }
  when (val s = screen) {
    Screen.Player -> TvPlayerScreen(
      model,
      onSettings = { screen = Screen.Settings },
      onAddServer = { screen = Screen.EditServer(ServerProfile(), isNew = true) },
      onRequestLocalNetwork = onRequestLocalNetwork,
      onGuide = { screen = Screen.Guide },
      onScan = { screen = Screen.Scan },
    )
    else -> Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.surface).padding(horizontal = 32.dp, vertical = 16.dp)) {
      OtherScreen(s, model, ads) { screen = it }
    }
  }
}

/** Every screen but the player. */
@Composable
private fun OtherScreen(screen: Screen, model: PlayerModel, ads: Ads, open: (Screen) -> Unit) {
  val tv = LocalTv.current
  when (screen) {
    Screen.Player -> {}
    Screen.Settings -> {
      BackHandler { open(Screen.Player) }
      SettingsScreen(
        model,
        ads,
        onBack = { open(Screen.Player) },
        onEdit = { open(Screen.EditServer(it, isNew = false)) },
        onImported = { open(Screen.EditServer(it, isNew = true)) },
        onAdd = { open(Screen.EditServer(ServerProfile(), isNew = true)) },
        onScan = { open(Screen.Scan) },
        onEditChannels = { open(Screen.EditChannels) },
        onLicenses = { open(Screen.Licenses) },
      )
    }
    Screen.Licenses -> {
      BackHandler { open(Screen.Settings) }
      LicensesScreen(onBack = { open(Screen.Settings) })
    }
    Screen.Scan -> {
      val back = {
        if (model.state.value.scan?.running == true) model.cancelScan()
        open(Screen.Player)
      }
      BackHandler { back() }
      ScanScreen(model, onBack = back)
    }
    Screen.EditChannels -> {
      BackHandler { open(Screen.Settings) }
      ChannelEditScreen(model, onBack = { open(Screen.Settings) })
    }
    Screen.Guide -> {
      BackHandler { open(Screen.Player) }
      GuideScreen(model, onBack = { open(Screen.Player) }, onWatch = { open(Screen.Player) })
    }
    is Screen.EditServer -> {
      val back = { open(if (model.profiles.value.isEmpty()) Screen.Player else Screen.Settings) }
      BackHandler { back() }
      ServerEditor(
        screen.profile, screen.isNew,
        onCancel = back,
        // A TV goes straight to the picture, which offers the channel scan next.
        onSave = { model.saveProfile(it); open(if (tv && screen.isNew) Screen.Player else Screen.Settings) },
        onDelete = { model.deleteProfile(it.id); open(Screen.Settings) },
      )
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
