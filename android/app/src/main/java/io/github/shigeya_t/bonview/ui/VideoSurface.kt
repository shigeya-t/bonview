package io.github.shigeya_t.bonview.ui

import android.content.Context
import android.opengl.GLSurfaceView
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import io.github.shigeya_t.bonview.NativeCore
import javax.microedition.khronos.egl.EGLConfig
import javax.microedition.khronos.opengles.GL10

/** The picture: an OpenGL ES 3 surface the native session draws into at every refresh. */
private class VideoGLView(context: Context, session: Long) : GLSurfaceView(context) {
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

      override fun onDrawFrame(gl: GL10?) = NativeCore.glDraw(session, width, height)
    })
    renderMode = RENDERMODE_CONTINUOUSLY
  }
}

@Composable
fun VideoSurface(session: Long, modifier: Modifier = Modifier) {
  val lifecycle = LocalLifecycleOwner.current.lifecycle
  val holder = remember { arrayOfNulls<VideoGLView>(1) }
  AndroidView(factory = { VideoGLView(it, session).also { v -> holder[0] = v } }, modifier = modifier)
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
