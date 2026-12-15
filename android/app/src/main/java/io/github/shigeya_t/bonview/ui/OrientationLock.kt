package io.github.shigeya_t.bonview.ui

import android.app.Activity
import android.content.pm.ActivityInfo
import android.view.OrientationEventListener

/**
 * The full-screen button's rotation, as `OrientationLock` in the iOS app: landscape even with the
 * phone held upright, and on leaving, portrait even with the phone held sideways, until it is held
 * upright again; then the sensor decides once more (turning the phone still enters full screen).
 */
class OrientationLock(private val activity: Activity) {
  private var waitingForUpright = false
  private val listener = object : OrientationEventListener(activity) {
    override fun onOrientationChanged(degrees: Int) {
      if (degrees == ORIENTATION_UNKNOWN || !waitingForUpright) return
      if (degrees <= 30 || degrees >= 330) release()
    }
  }

  fun lockLandscape() {
    stopWaiting()
    activity.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
  }

  fun returnToPortrait() {
    activity.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
    if (listener.canDetectOrientation()) {
      waitingForUpright = true
      listener.enable()
    } else {
      release()
    }
  }

  fun release() {
    stopWaiting()
    activity.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
  }

  private fun stopWaiting() {
    waitingForUpright = false
    listener.disable()
  }
}
