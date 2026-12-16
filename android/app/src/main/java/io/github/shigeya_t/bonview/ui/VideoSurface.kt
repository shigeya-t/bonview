package io.github.shigeya_t.bonview.ui

import android.content.Context
import android.opengl.GLSurfaceView
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import io.github.shigeya_t.bonview.NativeCore
import io.github.shigeya_t.bonview.PlayerModel
import io.github.shigeya_t.bonview.SessionState
import javax.microedition.khronos.egl.EGLConfig
import javax.microedition.khronos.opengles.GL10

/**
 * The picture: an OpenGL ES 3 surface the native session draws into at every refresh while
 * connected. Otherwise it stops drawing a second later (by then the picture has been cleared to
 * black), so a stopped player does not redraw the same frame 60 times a second.
 */
private class VideoGLView(context: Context, session: Long) : GLSurfaceView(context) {
  /** Set from the UI thread, read on the GL thread. */
  @Volatile private var playing = true
  private var idleFrames = 0 // GL thread

  fun setPlaying(on: Boolean) {
    playing = on
    // Always set: the GL thread may be about to switch to WHEN_DIRTY (it re-checks `playing` after).
    if (on) renderMode = RENDERMODE_CONTINUOUSLY
  }

  init {
    setEGLContextClientVersion(3)
    preserveEGLContextOnPause = true
    setRenderer(object : Renderer {
      private var width = 0
      private var height = 0

      override fun onSurfaceCreated(gl: GL10?, config: EGLConfig?) = NativeCore.glReset(session)

      override fun onSurfaceChanged(gl: GL10?, w: Int, h: Int) {
        width = w
        height = h
      }

      override fun onDrawFrame(gl: GL10?) {
        NativeCore.glDraw(session, width, height)
        if (playing) {
          idleFrames = 0
        } else if (++idleFrames >= 60) {
          // Drawn again only when the surface changes, or when playback starts.
          renderMode = RENDERMODE_WHEN_DIRTY
          // Playback may have started after `playing` was read above: setPlaying's CONTINUOUSLY
          // could then have come before this WHEN_DIRTY and been lost.
          if (playing) renderMode = RENDERMODE_CONTINUOUSLY
        }
      }
    })
    renderMode = RENDERMODE_CONTINUOUSLY
  }
}

@Composable
fun VideoSurface(model: PlayerModel, modifier: Modifier = Modifier) {
  val lifecycle = LocalLifecycleOwner.current.lifecycle
  val holder = remember { arrayOfNulls<VideoGLView>(1) }
  val playing by model.stateOf {
    it.connection == SessionState.Connection.CONNECTED || it.connection == SessionState.Connection.FILE
  }
  AndroidView(
    factory = { VideoGLView(it, model.session).also { v -> holder[0] = v } },
    modifier = modifier,
    update = { it.setPlaying(playing) },
  )
  DisposableEffect(lifecycle) {
    val observer = LifecycleEventObserver { _, event ->
      when (event) {
        // Started / stopped rather than resumed / paused: a PiP window shows a paused activity.
        Lifecycle.Event.ON_START -> holder[0]?.onResume()
        Lifecycle.Event.ON_STOP -> holder[0]?.onPause()
        else -> {}
      }
    }
    lifecycle.addObserver(observer)
    onDispose { lifecycle.removeObserver(observer) }
  }
}
