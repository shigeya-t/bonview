package io.github.shigeya_t.bonview

import android.Manifest
import android.app.PictureInPictureParams
import android.app.RemoteAction
import android.content.pm.PackageManager
import android.graphics.Rect
import android.graphics.drawable.Icon
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.util.Rational
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.viewModels
import androidx.compose.runtime.mutableStateOf
import androidx.lifecycle.lifecycleScope
import io.github.shigeya_t.bonview.SessionState.Connection
import io.github.shigeya_t.bonview.ui.App
import io.github.shigeya_t.bonview.ui.isTelevision
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch

class MainActivity : ComponentActivity() {
  private val model: PlayerModel by viewModels()
  private val ads = Ads()
  private var started = false
  private var askedThisLaunch = false

  /** Android TV: no ads (AdMob has none for TVs), and leaving the app stops it: no PiP, no background playback. */
  private val tv by lazy { isTelevision }
  private val pipSupported by lazy { !tv && packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE) }
  private val inPictureInPicture = mutableStateOf(false)
  /** Where the picture is in the window: the PiP window grows out of it. */
  private val videoBounds = MutableStateFlow<Rect?>(null)
  private var lastPipKey = ""

  private val requestLocalNetwork = registerForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
    model.setLocalNetworkAllowed(granted)
    if (granted && started) model.start()
  }

  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    enableEdgeToEdge()
    addOnPictureInPictureModeChangedListener { inPictureInPicture.value = it.isInPictureInPictureMode }
    if (intent.hasExtra("BonViewScreenshots")) Ads.setScreenshotMode(this, intent.getBooleanExtra("BonViewScreenshots", false))
    setContent {
      App(
        model,
        ads,
        onRequestLocalNetwork = ::askLocalNetwork,
        inPictureInPicture = inPictureInPicture.value,
        onPictureInPicture = if (pipSupported) ::enterPip else null,
        onVideoBounds = { videoBounds.value = it },
      )
    }
    // Watching TV: keep the screen on while connected or playing a file (as on iOS), not while stopped or paused.
    lifecycleScope.launch {
      model.state.map { (it.connection == Connection.CONNECTED || it.connection == Connection.FILE) && !it.isPaused }.distinctUntilChanged().collect { on ->
        if (on) {
          window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        } else {
          window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
      }
    }
    if (pipSupported) {
      lifecycleScope.launch {
        combine(model.state, model.backgroundPlayback, videoBounds) { _, _, _ -> }.collect { updatePip() }
      }
    }
  }

  override fun onStart() {
    super.onStart()
    started = true
    val allowed = hasLocalNetworkAccess()
    model.setLocalNetworkAllowed(allowed)
    if (allowed) {
      model.start()
    } else if (!askedThisLaunch) {
      askLocalNetwork()
    }
    // Consent (and Google's form where needed), then the ads SDK; not over a PiP window.
    if (!tv && !isInPictureInPictureMode) lifecycleScope.launch { ads.gatherConsent(this@MainActivity) }
  }

  override fun onResume() {
    super.onResume()
    // Back in the app: no background service (and no notification) while it is on screen.
    model.controls.stopService()
  }

  override fun onPause() {
    super.onPause()
    // The app may be on its way to the background (or into a PiP window, or the screen turns off).
    // A foreground service can only be started while the activity is still visible: now.
    if (!tv && !isChangingConfigurations && model.backgroundPlayback.value) model.controls.startService()
  }

  override fun onStop() {
    super.onStop()
    started = false
    // Rotation does not recreate the activity (configChanges); this is leaving the app.
    if (isChangingConfigurations) return
    // Stopped while in PiP with the screen on: the user closed the PiP window, which stops playback.
    val pipClosed = isInPictureInPictureMode && getSystemService(PowerManager::class.java).isInteractive
    model.leave(keepPlaying = !tv && model.backgroundPlayback.value && !pipClosed)
  }

  /** Android 8–11 have no automatic PiP: enter it when the user leaves (home, recent apps). */
  override fun onUserLeaveHint() {
    super.onUserLeaveHint()
    if (Build.VERSION.SDK_INT < 31 && autoPip()) enterPip()
  }

  // MARK: - Picture in picture

  /** Leaving the app while playing shows the picture in a PiP window (with background playback, as on iOS). */
  private fun autoPip(): Boolean = pipSupported && model.backgroundPlayback.value && model.isPlaying && !model.state.value.isPaused

  private fun enterPip() {
    if (!pipSupported) return
    // Throws when the user turned PiP off for the app.
    runCatching { enterPictureInPictureMode(pipParams()) }
  }

  private fun updatePip() {
    val s = model.state.value
    val key = "${aspectRatio(s)}|${s.connection}|${s.isPaused}|${s.file?.canSeek}|${autoPip()}|${videoBounds.value}"
    if (key == lastPipKey) return
    lastPipKey = key
    runCatching { setPictureInPictureParams(pipParams()) }
  }

  private fun pipParams(): PictureInPictureParams {
    val s = model.state.value
    val connected = s.connection == Connection.CONNECTED
    fun action(icon: Int, title: String, action: String, enabled: Boolean = true) =
      RemoteAction(Icon.createWithResource(this, icon), title, title, MediaControls.actionIntent(this, action))
        .apply { isEnabled = enabled }
    val file = s.file
    val actions = if (file != null) listOf(
      action(R.drawable.ic_skip_back, "10秒戻る", MediaControls.ACTION_SKIP_BACK, file.canSeek),
      if (file.isPaused) {
        action(R.drawable.ic_play, "再生", MediaControls.ACTION_PLAY)
      } else {
        action(R.drawable.ic_pause, "一時停止", MediaControls.ACTION_PAUSE)
      },
      action(R.drawable.ic_skip_forward, "30秒進む", MediaControls.ACTION_SKIP_FORWARD, file.canSeek),
    ) else listOf(
      action(R.drawable.ic_skip_previous, "前のチャンネル", MediaControls.ACTION_PREVIOUS, connected),
      if (model.isPlaying) {
        action(R.drawable.ic_stop, "停止", MediaControls.ACTION_STOP)
      } else {
        action(R.drawable.ic_play, "再生", MediaControls.ACTION_PLAY)
      },
      action(R.drawable.ic_skip_next, "次のチャンネル", MediaControls.ACTION_NEXT, connected),
    )
    val builder = PictureInPictureParams.Builder()
      .setAspectRatio(aspectRatio(s))
      .setActions(actions)
    videoBounds.value?.let { builder.setSourceRectHint(it) }
    if (Build.VERSION.SDK_INT >= 31) {
      builder.setAutoEnterEnabled(autoPip())
      // Video: resize by the system's crossfade rather than relayout.
      builder.setSeamlessResizeEnabled(false)
    }
    return builder.build()
  }

  /** The picture's display aspect ratio, within what PiP accepts (1:2.39 … 2.39:1). */
  private fun aspectRatio(s: SessionState): Rational {
    if (s.videoWidth <= 0 || s.videoHeight <= 0) return Rational(16, 9)
    val r = s.videoWidth.toFloat() / s.videoHeight
    return when {
      r > 2.39f -> Rational(239, 100)
      r < 1 / 2.39f -> Rational(100, 239)
      else -> Rational(s.videoWidth, s.videoHeight)
    }
  }

  // MARK: - Local network

  /** The server is on the LAN: Android 17 blocks that without ACCESS_LOCAL_NETWORK. */
  private fun hasLocalNetworkAccess(): Boolean =
    Build.VERSION.SDK_INT < 37 ||
      checkSelfPermission(Manifest.permission.ACCESS_LOCAL_NETWORK) == PackageManager.PERMISSION_GRANTED

  private fun askLocalNetwork() {
    if (Build.VERSION.SDK_INT < 37) return
    askedThisLaunch = true
    requestLocalNetwork.launch(Manifest.permission.ACCESS_LOCAL_NETWORK)
  }
}
