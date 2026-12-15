package io.github.shigeya_t.bonview

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.viewModels
import io.github.shigeya_t.bonview.ui.App

class MainActivity : ComponentActivity() {
  private val model: PlayerModel by viewModels()
  private var started = false
  private var askedThisLaunch = false

  private val requestLocalNetwork = registerForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
    model.setLocalNetworkAllowed(granted)
    if (granted && started) model.start()
  }

  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    enableEdgeToEdge()
    // Watching TV: keep the screen on while the app is open.
    window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    setContent { App(model, onRequestLocalNetwork = ::askLocalNetwork) }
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
  }

  override fun onStop() {
    super.onStop()
    started = false
    // Rotation does not recreate the activity (configChanges), so this is leaving the app.
    // Playing in the background comes later; for now the tuner is released.
    if (!isChangingConfigurations) model.stop()
  }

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
