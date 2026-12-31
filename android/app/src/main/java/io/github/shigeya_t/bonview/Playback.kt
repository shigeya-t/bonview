package io.github.shigeya_t.bonview

import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ServiceInfo
import android.graphics.Bitmap
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaMetadata
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.SystemClock
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import io.github.shigeya_t.bonview.SessionState.Connection
import kotlin.math.abs

/**
 * The media session (lock screen, the system media controls, headset buttons), audio focus and
 * the notification of the background playback service.
 *
 * Live TV cannot pause: pause and stop release the stream and the tuner, play connects again
 * (as on iOS); next / previous step through the channel list. A recorded file pauses, seeks and
 * skips back / forward.
 */
class MediaControls(private val context: Context, private val model: PlayerModel) {
  private val session = MediaSession(context, "BonView")
  private val audioManager = context.getSystemService(AudioManager::class.java)
  private val notifications = context.getSystemService(NotificationManager::class.java)
  private val main = Handler(Looper.getMainLooper())

  private var title = "BonView"
  private var text = ""
  private var logo: Bitmap? = null
  private var playing = false
  private var lastKey = ""
  private var paused = false
  private var file: SessionState.FileProgress? = null
  /** When [file]'s position was last given to the session, which counts on from there. */
  private var fileUpdatedAt = 0L
  /** The file was paused by a call or an alarm: play on when it is over. Any other pause or play clears it. */
  var resumeOnFocus = false
  private var hasFocus = false
  private var noisyRegistered = false

  private enum class ServiceState { NONE, STARTING, RUNNING }
  private var serviceState = ServiceState.NONE
  /** Stopped before the service came up: it stops right after its (obligatory) startForeground. */
  private var stopWhenStarted = false

  private val focusRequest = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
    .setAudioAttributes(
      AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_MEDIA)
        .setContentType(AudioAttributes.CONTENT_TYPE_MOVIE)
        .build(),
    )
    // Notification sounds and navigation duck the volume (done by the system).
    .setWillPauseWhenDucked(false)
    .setOnAudioFocusChangeListener(::focusChanged, main)
    .build()

  /** Headphones unplugged / Bluetooth gone: pause or stop rather than play out of the speaker. */
  private val noisy = object : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
      if (intent.action == AudioManager.ACTION_AUDIO_BECOMING_NOISY) model.pause()
    }
  }

  init {
    notifications.createNotificationChannel(
      NotificationChannel(CHANNEL, "再生中", NotificationManager.IMPORTANCE_LOW).apply { setShowBadge(false) },
    )
    session.setCallback(object : MediaSession.Callback() {
      override fun onPlay() = model.play()
      override fun onPause() = model.pause()
      override fun onStop() = model.stopPlayback(byUser = true)
      override fun onSkipToNext() = model.stepChannel(1)
      override fun onSkipToPrevious() = model.stepChannel(-1)
      override fun onSeekTo(pos: Long) = model.seekFile(pos / 1000.0)
      override fun onRewind() = model.skipFileBack()
      override fun onFastForward() = model.skipFileForward()
      override fun onCustomAction(action: String, extras: Bundle?) = handle(action)
    }, main)
    session.setSessionActivity(openApp(context))
  }

  /** Called with every new state: metadata, playback state, audio focus, the notification. */
  // The notification belongs to a media session (MediaStyle with the session token): exempt from
  // POST_NOTIFICATIONS, like the foreground service's own (see AndroidManifest.xml).
  @SuppressLint("NotificationPermission")
  fun update(s: SessionState) {
    val nowPlaying = s.isPlaying
    val streaming = s.connection == Connection.CONNECTED || s.connection == Connection.FILE
    // A paused file keeps what it has, and asks again when it plays on.
    if (!nowPlaying) releaseFocus() else if (!s.isPaused) acquireFocus()

    val channel = s.currentService?.name ?: s.current?.name ?: s.fileName ?: ""
    val event = if (streaming && !s.tuning) s.present else null
    val f = s.file
    // The session counts on by itself: only jumps are news.
    val moved = f != null && abs(f.position - expectedFilePosition()) > 1.5
    val key = "${s.connection}|$channel|${event?.id}|${event?.title}|${s.logoVersion}|${f?.copy(position = 0.0)}" +
      if (moved) "|${f.position}" else lastMoved
    if (key == lastKey) return
    lastKey = key
    lastMoved = if (moved) "|${f.position}" else lastMoved
    file = f
    fileUpdatedAt = SystemClock.elapsedRealtime()
    paused = s.isPaused
    playing = nowPlaying
    title = event?.title ?: channel.ifEmpty { "BonView" }
    text = if (event != null) channel else if (s.connection == Connection.CONNECTING) "接続中…" else ""
    logo = model.currentLogo()

    val metadata = MediaMetadata.Builder()
      .putString(MediaMetadata.METADATA_KEY_TITLE, title)
      .putString(MediaMetadata.METADATA_KEY_ARTIST, if (event != null) channel else "BonView")
    // Live, the programme's progress as the position (seeking is not offered).
    var position = PlaybackState.PLAYBACK_POSITION_UNKNOWN
    val start = event?.start
    val duration = event?.duration
    if (f != null) {
      f.duration?.let { metadata.putLong(MediaMetadata.METADATA_KEY_DURATION, (it * 1000).toLong()) }
      position = (f.position * 1000).toLong()
    } else if (start != null && duration != null && duration > 0) {
      metadata.putLong(MediaMetadata.METADATA_KEY_DURATION, (duration * 1000).toLong())
      position = ((System.currentTimeMillis() - start * 1000).toLong()).coerceIn(0, (duration * 1000).toLong())
    }
    logo?.let { metadata.putBitmap(MediaMetadata.METADATA_KEY_ART, it) }
    session.setMetadata(metadata.build())

    val state = when (s.connection) {
      Connection.CONNECTED -> PlaybackState.STATE_PLAYING
      Connection.FILE -> when {
        paused -> PlaybackState.STATE_PAUSED
        f != null && f.scanSpeed > 0 -> PlaybackState.STATE_FAST_FORWARDING
        f != null && f.scanSpeed < 0 -> PlaybackState.STATE_REWINDING
        else -> PlaybackState.STATE_PLAYING
      }
      Connection.CONNECTING -> PlaybackState.STATE_BUFFERING
      Connection.FAILED -> PlaybackState.STATE_ERROR
      Connection.IDLE -> PlaybackState.STATE_STOPPED
    }
    session.setPlaybackState(
      PlaybackState.Builder()
        .setActions(
          PlaybackState.ACTION_PLAY or PlaybackState.ACTION_PAUSE or PlaybackState.ACTION_PLAY_PAUSE or PlaybackState.ACTION_STOP or
            when {
              s.connection != Connection.FILE -> PlaybackState.ACTION_SKIP_TO_NEXT or PlaybackState.ACTION_SKIP_TO_PREVIOUS
              f?.canSeek == true -> PlaybackState.ACTION_SEEK_TO or PlaybackState.ACTION_REWIND or PlaybackState.ACTION_FAST_FORWARD
              else -> 0L
            },
        )
        .apply {
          // Android 13+ takes the buttons from here, not from the notification.
          if (f?.canSeek == true) {
            addCustomAction(ACTION_SKIP_BACK, "10秒戻る", R.drawable.ic_skip_back)
            addCustomAction(ACTION_SKIP_FORWARD, "30秒進む", R.drawable.ic_skip_forward)
          }
        }
        .setState(state, position, if (streaming) fileRate(f) else 0f, SystemClock.elapsedRealtime())
        // Not the error text: it can hold the server's address, and the media session is visible
        // to other apps (controllers, the lock screen).
        .apply { if (s.connection == Connection.FAILED) setErrorMessage("接続できません") }
        .build(),
    )
    session.isActive = nowPlaying

    // Nothing to play in the background any more (stopped, or the connection failed).
    if (!nowPlaying) stopService()
    else if (serviceState == ServiceState.RUNNING) notifications.notify(NOTIFICATION_ID, notification())
  }

  private var lastMoved = ""

  /** Times real time. */
  private fun fileRate(f: SessionState.FileProgress?): Float = when {
    f == null -> 1f
    f.isPaused -> 0f
    f.scanSpeed != 0 -> f.scanSpeed.toFloat()
    else -> 1f
  }

  private fun expectedFilePosition(): Double =
    file?.let { it.position + (SystemClock.elapsedRealtime() - fileUpdatedAt) / 1000.0 * fileRate(it) } ?: 0.0

  /** The notification of [PlaybackService]: the programme, the station logo, channel (or skip) and stop (or pause) buttons. */
  fun notification(): Notification {
    fun action(icon: Int, label: String, action: String) =
      Notification.Action.Builder(android.graphics.drawable.Icon.createWithResource(context, icon), label, actionIntent(context, action)).build()
    return Notification.Builder(context, CHANNEL)
      .setSmallIcon(R.drawable.ic_notification)
      .setContentTitle(title)
      .setContentText(text)
      .setLargeIcon(logo)
      .setContentIntent(openApp(context))
      .setVisibility(Notification.VISIBILITY_PUBLIC)
      .setCategory(Notification.CATEGORY_TRANSPORT)
      .setOngoing(true)
      .setShowWhen(false)
      .apply {
        if (file != null) {
          addAction(action(R.drawable.ic_skip_back, "10秒戻る", ACTION_SKIP_BACK))
          addAction(if (paused) action(R.drawable.ic_play, "再生", ACTION_PLAY) else action(R.drawable.ic_pause, "一時停止", ACTION_PAUSE))
          addAction(action(R.drawable.ic_skip_forward, "30秒進む", ACTION_SKIP_FORWARD))
        } else {
          addAction(action(R.drawable.ic_skip_previous, "前のチャンネル", ACTION_PREVIOUS))
          addAction(action(R.drawable.ic_stop, "停止", ACTION_STOP))
          addAction(action(R.drawable.ic_skip_next, "次のチャンネル", ACTION_NEXT))
        }
      }
      .setStyle(Notification.MediaStyle().setMediaSession(session.sessionToken).setShowActionsInCompactView(0, 1, 2))
      .build()
  }

  /**
   * Keep the process playing after the activity stops. Called while the activity is still
   * visible (Android only lets a visible app start a foreground service).
   */
  fun startService() {
    if (!playing) return
    stopWhenStarted = false
    if (serviceState != ServiceState.NONE) return
    serviceState = ServiceState.STARTING
    runCatching { context.startForegroundService(Intent(context, PlaybackService::class.java)) }
      .onFailure { serviceState = ServiceState.NONE }
  }

  fun stopService() {
    when (serviceState) {
      ServiceState.NONE -> {}
      // Stopping a service started in the foreground before it called startForeground() crashes the app.
      ServiceState.STARTING -> stopWhenStarted = true
      ServiceState.RUNNING -> {
        serviceState = ServiceState.NONE
        context.stopService(Intent(context, PlaybackService::class.java))
      }
    }
  }

  /** [PlaybackService] is in the foreground; false: it should stop again. */
  internal fun serviceStarted(): Boolean {
    if (stopWhenStarted || !playing) {
      stopWhenStarted = false
      serviceState = ServiceState.NONE
      return false
    }
    serviceState = ServiceState.RUNNING
    return true
  }

  internal fun serviceStopped() {
    if (serviceState == ServiceState.RUNNING) serviceState = ServiceState.NONE
  }

  /** From the notification, the PiP window and [MediaActionReceiver]. */
  fun handle(action: String?) {
    when (action) {
      ACTION_PREVIOUS -> model.stepChannel(-1)
      ACTION_NEXT -> model.stepChannel(1)
      ACTION_STOP -> model.stopPlayback(byUser = true)
      ACTION_PLAY -> model.play()
      ACTION_PAUSE -> model.pause()
      ACTION_SKIP_BACK -> model.skipFileBack()
      ACTION_SKIP_FORWARD -> model.skipFileForward()
    }
  }

  fun release() {
    stopService()
    releaseFocus()
    session.release()
  }

  private fun acquireFocus() {
    if (!hasFocus) {
      hasFocus = audioManager.requestAudioFocus(focusRequest) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
    }
    if (!noisyRegistered) {
      ContextCompat.registerReceiver(
        context, noisy, IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY), ContextCompat.RECEIVER_NOT_EXPORTED,
      )
      noisyRegistered = true
    }
  }

  private fun releaseFocus() {
    if (hasFocus) {
      audioManager.abandonAudioFocusRequest(focusRequest)
      hasFocus = false
    }
    model.setFocusMuted(false)
    if (noisyRegistered) {
      context.unregisterReceiver(noisy)
      noisyRegistered = false
    }
  }

  private fun focusChanged(change: Int) {
    when (change) {
      // Another app plays now: release the stream (returning to the app connects again) or pause the file.
      AudioManager.AUDIOFOCUS_LOSS -> {
        hasFocus = false
        if (model.fileOpen) model.setFilePaused(true) else model.stopPlayback(byUser = false)
      }
      // A call or an alarm: silent, or paused, until it is over.
      AudioManager.AUDIOFOCUS_LOSS_TRANSIENT ->
        if (model.fileOpen) {
          if (!model.state.value.isPaused) {
            model.setFilePaused(true)
            resumeOnFocus = true
          }
        } else {
          model.setFocusMuted(true)
        }
      AudioManager.AUDIOFOCUS_GAIN -> {
        hasFocus = true
        model.setFocusMuted(false)
        if (resumeOnFocus) model.play()
      }
    }
  }

  companion object {
    /** The model's controls, for [PlaybackService] and [MediaActionReceiver]. */
    var current: MediaControls? = null

    const val CHANNEL = "playback"
    const val NOTIFICATION_ID = 1
    const val ACTION_PREVIOUS = "io.github.shigeya_t.bonview.PREVIOUS"
    const val ACTION_NEXT = "io.github.shigeya_t.bonview.NEXT"
    const val ACTION_STOP = "io.github.shigeya_t.bonview.STOP"
    const val ACTION_PLAY = "io.github.shigeya_t.bonview.PLAY"
    const val ACTION_PAUSE = "io.github.shigeya_t.bonview.PAUSE"
    const val ACTION_SKIP_BACK = "io.github.shigeya_t.bonview.SKIP_BACK"
    const val ACTION_SKIP_FORWARD = "io.github.shigeya_t.bonview.SKIP_FORWARD"

    fun actionIntent(context: Context, action: String): PendingIntent = PendingIntent.getBroadcast(
      context, action.hashCode(),
      Intent(context, MediaActionReceiver::class.java).setAction(action),
      PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )

    /** Brings the app's task to the front, as the launcher does. */
    fun openApp(context: Context): PendingIntent = PendingIntent.getActivity(
      context, 0,
      Intent(context, MainActivity::class.java)
        .setAction(Intent.ACTION_MAIN)
        .addCategory(Intent.CATEGORY_LAUNCHER)
        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED),
      PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )
  }
}

/** Keeps the process (and the sound) going while the app is in the background. */
class PlaybackService : Service() {
  override fun onBind(intent: Intent?): IBinder? = null

  override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
    val controls = MediaControls.current
    // startForegroundService() must be answered with startForeground(), even when there is nothing to play.
    val notification = controls?.notification()
      ?: Notification.Builder(this, MediaControls.CHANNEL).setSmallIcon(R.drawable.ic_notification).build()
    ServiceCompat.startForeground(this, MediaControls.NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK)
    if (controls?.serviceStarted() != true) stopSelf()
    return START_NOT_STICKY
  }

  /** Swiped away from the recent apps while playing in the background: stop. */
  override fun onTaskRemoved(rootIntent: Intent?) {
    MediaControls.current?.handle(MediaControls.ACTION_STOP)
    stopSelf()
  }

  override fun onDestroy() {
    MediaControls.current?.serviceStopped()
    super.onDestroy()
  }
}

/** Buttons of the notification and of the picture-in-picture window. */
class MediaActionReceiver : BroadcastReceiver() {
  override fun onReceive(context: Context, intent: Intent) {
    MediaControls.current?.handle(intent.action)
  }
}
