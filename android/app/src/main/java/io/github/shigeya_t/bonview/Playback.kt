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
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.SystemClock
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import io.github.shigeya_t.bonview.SessionState.Connection

/**
 * The media session (lock screen, the system media controls, headset buttons), audio focus and
 * the notification of the background playback service.
 *
 * Live TV cannot pause: pause and stop release the stream and the tuner, play connects again
 * (as on iOS); next / previous step through the channel list.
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

  /** Headphones unplugged / Bluetooth gone: stop rather than play out of the speaker. */
  private val noisy = object : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
      if (intent.action == AudioManager.ACTION_AUDIO_BECOMING_NOISY) model.stopPlayback(byUser = true)
    }
  }

  init {
    notifications.createNotificationChannel(
      NotificationChannel(CHANNEL, "再生中", NotificationManager.IMPORTANCE_LOW).apply { setShowBadge(false) },
    )
    session.setCallback(object : MediaSession.Callback() {
      override fun onPlay() = model.play()
      override fun onPause() = model.stopPlayback(byUser = true)
      override fun onStop() = model.stopPlayback(byUser = true)
      override fun onSkipToNext() = model.stepChannel(1)
      override fun onSkipToPrevious() = model.stepChannel(-1)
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
    if (nowPlaying) acquireFocus() else releaseFocus()

    val channel = s.currentService?.name ?: s.current?.name ?: s.fileName ?: ""
    val event = if (streaming && !s.tuning) s.present else null
    val key = "${s.connection}|$channel|${event?.id}|${event?.title}|${s.logoVersion}"
    if (key == lastKey) return
    lastKey = key
    playing = nowPlaying
    title = event?.title ?: channel.ifEmpty { "BonView" }
    text = if (event != null) channel else if (s.connection == Connection.CONNECTING) "接続中…" else ""
    logo = model.currentLogo()

    val metadata = MediaMetadata.Builder()
      .putString(MediaMetadata.METADATA_KEY_TITLE, title)
      .putString(MediaMetadata.METADATA_KEY_ARTIST, if (event != null) channel else "BonView")
    // The programme's progress as the position (seeking is not offered).
    var position = PlaybackState.PLAYBACK_POSITION_UNKNOWN
    val start = event?.start
    val duration = event?.duration
    if (start != null && duration != null && duration > 0) {
      metadata.putLong(MediaMetadata.METADATA_KEY_DURATION, (duration * 1000).toLong())
      position = ((System.currentTimeMillis() - start * 1000).toLong()).coerceIn(0, (duration * 1000).toLong())
    }
    logo?.let { metadata.putBitmap(MediaMetadata.METADATA_KEY_ART, it) }
    session.setMetadata(metadata.build())

    val state = when (s.connection) {
      Connection.CONNECTED, Connection.FILE -> PlaybackState.STATE_PLAYING
      Connection.CONNECTING -> PlaybackState.STATE_BUFFERING
      Connection.FAILED -> PlaybackState.STATE_ERROR
      Connection.IDLE -> PlaybackState.STATE_STOPPED
    }
    session.setPlaybackState(
      PlaybackState.Builder()
        .setActions(
          PlaybackState.ACTION_PLAY or PlaybackState.ACTION_PAUSE or PlaybackState.ACTION_PLAY_PAUSE or
            PlaybackState.ACTION_STOP or PlaybackState.ACTION_SKIP_TO_NEXT or PlaybackState.ACTION_SKIP_TO_PREVIOUS,
        )
        .setState(state, position, if (streaming) 1f else 0f, SystemClock.elapsedRealtime())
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

  /** The notification of [PlaybackService]: the programme, the station logo, channel and stop buttons. */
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
      .addAction(action(R.drawable.ic_skip_previous, "前のチャンネル", ACTION_PREVIOUS))
      .addAction(action(R.drawable.ic_stop, "停止", ACTION_STOP))
      .addAction(action(R.drawable.ic_skip_next, "次のチャンネル", ACTION_NEXT))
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
      // Another app plays now: release the stream (returning to the app connects again).
      AudioManager.AUDIOFOCUS_LOSS -> {
        hasFocus = false
        model.stopPlayback(byUser = false)
      }
      // A call or an alarm: silent until it is over.
      AudioManager.AUDIOFOCUS_LOSS_TRANSIENT -> model.setFocusMuted(true)
      AudioManager.AUDIOFOCUS_GAIN -> {
        hasFocus = true
        model.setFocusMuted(false)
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
