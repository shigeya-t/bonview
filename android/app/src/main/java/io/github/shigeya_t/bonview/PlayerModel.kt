package io.github.shigeya_t.bonview

import android.app.Application
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.provider.OpenableColumns
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

/**
 * The app's model: the saved servers, their channel lists and the native session (connection,
 * player, channel scan, programme guide), whose state is polled into [state].
 */
class PlayerModel(application: Application) : AndroidViewModel(application) {
  private val settings = Settings(application)
  val session: Long = NativeCore.create(application.filesDir.absolutePath.toByteArray(Charsets.UTF_8))

  private val _state = MutableStateFlow(SessionState())
  val state: StateFlow<SessionState> = _state.asStateFlow()

  private val _profiles = MutableStateFlow(settings.profiles)
  val profiles: StateFlow<List<ServerProfile>> = _profiles.asStateFlow()

  private val _currentProfileId = MutableStateFlow(settings.currentProfileId ?: _profiles.value.firstOrNull()?.id)
  val currentProfileId: StateFlow<String?> = _currentProfileId.asStateFlow()

  val currentProfile: ServerProfile? get() = _profiles.value.firstOrNull { it.id == _currentProfileId.value }

  private val _volume = MutableStateFlow(settings.volume)
  val volume: StateFlow<Float> = _volume.asStateFlow()
  private val _muted = MutableStateFlow(false)
  val muted: StateFlow<Boolean> = _muted.asStateFlow()

  /** The app is in the foreground (or plays in the background): stay connected. */
  private var active = false

  /** The user stopped playback (notification, headset, PiP window): don't reconnect on return. */
  private var userStopped = false
  /** Playback was stopped (by the user or another app taking the sound): offer to play again. */
  private val _stopped = MutableStateFlow(false)
  val stopped: StateFlow<Boolean> = _stopped.asStateFlow()
  /** A call or an alarm has the sound for now. */
  private var focusMuted = false

  private val _deinterlace = MutableStateFlow(DeinterlaceMode.of(settings.deinterlaceMode))
  val deinterlace: StateFlow<DeinterlaceMode> = _deinterlace.asStateFlow()

  private val _backgroundPlayback = MutableStateFlow(settings.backgroundPlayback)
  val backgroundPlayback: StateFlow<Boolean> = _backgroundPlayback.asStateFlow()

  val isPlaying: Boolean
    get() = _state.value.isPlaying

  /** Android 17+: the user allowed access to the local network (always true before). */
  private val _localNetworkAllowed = MutableStateFlow(true)
  val localNetworkAllowed: StateFlow<Boolean> = _localNetworkAllowed.asStateFlow()

  fun setLocalNetworkAllowed(allowed: Boolean) {
    _localNetworkAllowed.value = allowed
  }

  // Channel list of the current server.
  private val _scanned = MutableStateFlow<List<ScannedChannel>>(emptyList())
  val scanned: StateFlow<List<ScannedChannel>> = _scanned.asStateFlow()
  /** Every viewable scanned service, in the user's order. */
  private val _entries = MutableStateFlow<List<ChannelEntry>>(emptyList())
  val entries: StateFlow<List<ChannelEntry>> = _entries.asStateFlow()
  private val _hidden = MutableStateFlow<Set<String>>(emptySet())
  val hidden: StateFlow<Set<String>> = _hidden.asStateFlow()
  val visibleEntries: List<ChannelEntry> get() = _entries.value.filter { it.id !in _hidden.value }

  /** Programme on air per entry ID, refreshed when the guide changes and every minute. */
  private val _onAir = MutableStateFlow<Map<String, GuideEvent>>(emptyMap())
  val onAir: StateFlow<Map<String, GuideEvent>> = _onAir.asStateFlow()

  private val _epgAutoGrab = MutableStateFlow(settings.epgAutoGrab)
  val epgAutoGrab: StateFlow<Boolean> = _epgAutoGrab.asStateFlow()
  private val _epgLastGrab = MutableStateFlow(0L)
  val epgLastGrab: StateFlow<Long> = _epgLastGrab.asStateFlow()

  // Captions and audio.
  private val _captions = MutableStateFlow(Captions.EMPTY)
  val captions: StateFlow<Captions> = _captions.asStateFlow()
  private val _showCaptions = MutableStateFlow(settings.showCaptions)
  val showCaptions: StateFlow<Boolean> = _showCaptions.asStateFlow()
  private val _captionStyle = MutableStateFlow(CaptionStyle.of(settings.captionStyle))
  val captionStyle: StateFlow<CaptionStyle> = _captionStyle.asStateFlow()
  /** Index into the state's `captionLanguages` (this session only, as in the Apple apps). */
  private val _captionLanguage = MutableStateFlow(0)
  val captionLanguage: StateFlow<Int> = _captionLanguage.asStateFlow()
  private val _audioIndex = MutableStateFlow(0)
  val audioIndex: StateFlow<Int> = _audioIndex.asStateFlow()
  /** 0 main + sub, 1 main, 2 sub. */
  private val _dualMono = MutableStateFlow(0)
  val dualMono: StateFlow<Int> = _dualMono.asStateFlow()

  /** Decoded broadcaster logos by (onid, sid); emptied when new logos arrive (state's `logoVersion`). */
  private val logoCache = HashMap<Long, ImageBitmap?>()

  /** Spaces of the scan being run (the others keep their saved result). */
  private var scanSpaces: Set<Int> = emptySet()
  private var handledScan = -1
  private var handledGrab = -1
  private var lastAutoCheck = 0L
  /** The user stopped a grab: no automatic one until the next connection. */
  private var grabCancelled = false
  /** Another profile's BonDriver failed: automatic grabs leave the others alone until the next connection. */
  private var otherGrabFailed = false

  val controls = MediaControls(application, this)

  init {
    MediaControls.current = controls
    NativeCore.setVolume(session, _volume.value, false)
    NativeCore.setDeinterlace(session, _deinterlace.value.ordinal)
    loadChannels()
    viewModelScope.launch {
      var lastMinute = 0L
      while (true) {
        NativeCore.state(session, _state.value.version)?.let { bytes ->
          val old = _state.value
          val new = SessionState.parse(String(bytes, Charsets.UTF_8))
          _state.value = new
          stateChanged(old, new)
          controls.update(new)
        }
        val now = System.currentTimeMillis()
        if (now / 60_000 != lastMinute) {
          lastMinute = now / 60_000
          refreshOnAir()
          checkAutoGrab()
        }
        delay(100)
      }
    }
  }

  private fun stateChanged(old: SessionState, new: SessionState) {
    val profile = currentProfile ?: return
    // Just connected: go to the last channel (or the first). By the connection's number: switching
    // servers can go from connected to connected between two polls.
    if (new.connection == SessionState.Connection.CONNECTED && new.connectionId != old.connectionId) {
      if (new.current == null) tuneToLastChannel(new)
      lastAutoCheck = 0
      grabCancelled = false
      otherGrabFailed = false
      checkAutoGrab()
    }
    // Remember where we are.
    val cur = new.current
    if (cur != null && !new.tuning && !new.locked && (cur != old.current || new.selectedService != old.selectedService)) {
      settings.setLastChannel(profile.id, cur.space, cur.index, new.selectedService)
      new.selectedService?.let { settings.setLastService(profile.id, cur.space, cur.index, it) }
    }
    new.scan?.let { scan ->
      if (!scan.running && scan.id != handledScan) {
        handledScan = scan.id
        scanFinished(profile, scan, new)
      }
    }
    new.grab?.let { grab ->
      if (!grab.running && grab.id != handledGrab) {
        handledGrab = grab.id
        if (grab.warning != null) otherGrabFailed = true
        val now = System.currentTimeMillis()
        for (id in grab.done) {
          if (_profiles.value.none { it.id == id }) continue
          settings.setEpgLastGrab(id, now)
          if (id == profile.id) _epgLastGrab.value = now
        }
      }
    }
    if (new.epgVersion != old.epgVersion) refreshOnAir()
    if (new.captionVersion != old.captionVersion) {
      _captions.value = NativeCore.captions(session)?.let { Captions.parse(String(it, Charsets.UTF_8)) } ?: Captions.EMPTY
    }
    if (new.captionLanguages != old.captionLanguages && _captionLanguage.value !in new.captionLanguages.indices) {
      _captionLanguage.value = 0
    }
    if (new.selectedService != old.selectedService || new.audioCount != old.audioCount) _audioIndex.value = 0
    if (new.logoVersion != old.logoVersion) logoCache.clear()
  }

  private fun tuneToLastChannel(state: SessionState) {
    val profile = currentProfile ?: return
    val all = state.spaces.flatMap { it.channels }
    val last = settings.lastChannel(profile.id)
    val lastCh = all.firstOrNull { it.space == last?.first && it.index == last.second }
    when {
      lastCh != null -> tune(lastCh, last?.third)
      visibleEntries.isNotEmpty() -> tune(visibleEntries.first())
      all.isNotEmpty() -> tune(all.first())
    }
  }

  // MARK: - Lifecycle

  /** The activity is started (on screen, also as a PiP window). */
  private var visible = false

  /** The app came to the foreground: connect, unless the user stopped playback. */
  fun start() {
    active = true
    visible = true
    setVideoVisible(true)
    if (_state.value.connection == SessionState.Connection.IDLE && !userStopped) connect()
  }

  /**
   * The app was left, the screen turned off or the PiP window was closed: keep the sound going
   * (`keepPlaying`, background playback) or release the tuner; a file is paused.
   */
  fun leave(keepPlaying: Boolean) {
    visible = false
    if (keepPlaying && isPlaying) {
      setVideoVisible(false)
    } else if (fileOpen) {
      // It holds no tuner: paused, it is where it was on return.
      active = false
      setFilePaused(true)
      setVideoVisible(false)
      controls.stopService()
    } else {
      active = false
      controls.stopService()
      NativeCore.disconnect(session)
    }
  }

  /** Nothing shows the picture (playing in the background): decode the sound only. */
  fun setVideoVisible(visible: Boolean) = NativeCore.setVideoEnabled(session, visible)

  /** Pause, where there is one: live TV can't, so the stream is released. */
  fun pause() {
    if (fileOpen) setFilePaused(true) else stopPlayback(byUser = true)
  }

  /** Stop: releases the stream and the tuner, or closes the file. */
  fun stopPlayback(byUser: Boolean) {
    if (!isPlaying) return
    if (byUser) userStopped = true
    _stopped.value = true
    active = false
    NativeCore.disconnect(session)
  }

  /** Play from the media controls or the stopped overlay. */
  fun play() {
    if (fileOpen) {
      // Left without background playback: it stays paused until the app is back.
      if (active) setFilePaused(false)
      return
    }
    // Not from the background: a foreground service can't be started there to keep it playing.
    if (!visible) return
    active = true
    if (!isPlaying) connect()
  }

  fun setDeinterlace(mode: DeinterlaceMode) {
    _deinterlace.value = mode
    settings.deinterlaceMode = mode.key
    NativeCore.setDeinterlace(session, mode.ordinal)
  }

  fun setBackgroundPlayback(on: Boolean) {
    _backgroundPlayback.value = on
    settings.backgroundPlayback = on
  }

  override fun onCleared() {
    controls.release()
    if (MediaControls.current === controls) MediaControls.current = null
    NativeCore.destroy(session)
  }

  // MARK: - Actions

  fun connect() {
    if (!_localNetworkAllowed.value) return
    val profile = currentProfile ?: return
    userStopped = false
    _stopped.value = false
    NativeCore.connect(session, profile.toNativeJson())
  }

  /**
   * Plays a recorded TS the user picked (as the Apple apps' 「TSファイルを再生…」), straight from where it
   * is: the native session reads the descriptor. Returns an error message, or null when it started.
   */
  fun playFile(uri: Uri): String? {
    val resolver = getApplication<Application>().contentResolver
    val name = runCatching {
      resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
        if (c.moveToFirst()) c.getString(0) else null
      }
    }.getOrNull() ?: uri.lastPathSegment?.substringAfterLast('/') ?: "TS"
    val fd = try {
      resolver.openFileDescriptor(uri, "r")?.detachFd()
    } catch (e: Exception) {
      return e.message ?: "ファイルを開けません"
    } ?: return "ファイルを開けません"
    userStopped = false
    _stopped.value = false
    active = true
    NativeCore.playFile(session, fd, name.toByteArray(Charsets.UTF_8))
    return null
  }

  // MARK: - Controls of a file

  /** A recorded TS is open, playing or paused. */
  val fileOpen: Boolean get() = _state.value.connection == SessionState.Connection.FILE

  private fun file(command: FileCommand, value: Double = 0.0) = NativeCore.fileControl(session, command.ordinal, value)

  fun setFilePaused(paused: Boolean) {
    controls.resumeOnFocus = false
    file(if (paused) FileCommand.PAUSE else FileCommand.PLAY)
  }

  /** The play / pause button. */
  fun toggleFilePause() = setFilePaused(_state.value.file?.playResumes == false)

  /** [scrubbing]: the seek bar is being dragged; end with a call without it. */
  fun seekFile(seconds: Double, scrubbing: Boolean = false) = file(if (scrubbing) FileCommand.SCRUB else FileCommand.SEEK, seconds)

  fun skipFileBack() = file(FileCommand.SKIP, -SKIP_BACK)

  fun skipFileForward() = file(FileCommand.SKIP, SKIP_FORWARD)

  /** 早送り / 早戻し. */
  fun scanFile(forward: Boolean) = file(FileCommand.SCAN, if (forward) 1.0 else -1.0)

  // MARK: - Channels

  /** Next / previous channel in the list (the BonDriver's channels before a scan). */
  fun stepChannel(delta: Int) {
    val s = _state.value
    if (s.connection != SessionState.Connection.CONNECTED) return
    val list = visibleEntries
    if (list.isNotEmpty()) {
      val i = list.indexOfFirst {
        it.channel.space == s.current?.space && it.channel.channel == s.current.index && it.service.id == s.selectedService
      }
      tune(if (i < 0) list.first() else list[(i + delta).mod(list.size)])
      return
    }
    val all = s.spaces.flatMap { it.channels }
    if (all.isEmpty()) return
    val i = all.indexOfFirst { it.space == s.current?.space && it.index == s.current.index }
    tune(if (i < 0) all.first() else all[(i + delta).mod(all.size)])
  }

  /** A physical channel: `service`, else the one last watched there (also in an earlier run), else the first. */
  fun tune(channel: SessionState.Channel, service: Int? = null) {
    val last = currentProfile?.let { settings.lastService(it.id, channel.space, channel.index) }
    if (connectTo(channel.space, channel.index, service ?: last)) return
    NativeCore.tune(session, channel.space, channel.index, service ?: last ?: -1)
  }

  fun tune(entry: ChannelEntry) {
    if (connectTo(entry.channel.space, entry.channel.channel, entry.service.id)) return
    NativeCore.tune(session, entry.channel.space, entry.channel.channel, entry.service.id)
  }

  /**
   * A channel picked while not connected (a file is open, stopped, or the connection failed): connect to the
   * server, which starts on the last channel: this one. False when connected: just tune.
   */
  private fun connectTo(space: Int, channel: Int, service: Int?): Boolean {
    val connection = _state.value.connection
    if (connection == SessionState.Connection.CONNECTED) return false
    val profile = currentProfile ?: return true
    settings.setLastChannel(profile.id, space, channel, service)
    if (connection == SessionState.Connection.CONNECTING) return true
    active = true
    if (_localNetworkAllowed.value) {
      connect()
    } else {
      // Close the file: the player then asks for the permission, and connects once it is given.
      userStopped = false
      _stopped.value = false
      NativeCore.disconnect(session)
    }
    return true
  }

  fun selectService(id: Int) = NativeCore.selectService(session, id)

  fun selectAudio(index: Int) {
    _audioIndex.value = index
    NativeCore.selectAudio(session, index)
  }

  fun setDualMono(mode: Int) {
    _dualMono.value = mode
    NativeCore.setDualMono(session, mode)
  }

  fun setShowCaptions(on: Boolean) {
    _showCaptions.value = on
    settings.showCaptions = on
  }

  fun setCaptionStyle(style: CaptionStyle) {
    _captionStyle.value = style
    settings.captionStyle = style.key
  }

  fun selectCaptionLanguage(index: Int) {
    _captionLanguage.value = index
    NativeCore.selectCaptionLanguage(session, index)
  }

  /**
   * A service's broadcaster logo, or null when none has been received. Read `state.logoVersion`
   * where this is called, so the view asks again when logos arrive.
   */
  fun logo(originalNetworkId: Int?, serviceId: Int): ImageBitmap? {
    val key = ((originalNetworkId ?: 0xFFFF).toLong() shl 16) or serviceId.toLong() or (if (originalNetworkId == null) 1L shl 40 else 0L)
    return logoCache.getOrPut(key) {
      NativeCore.logo(session, originalNetworkId ?: -1, serviceId)
        ?.let { BitmapFactory.decodeByteArray(it, 0, it.size)?.asImageBitmap() }
    }
  }

  fun logo(entry: ChannelEntry): ImageBitmap? = logo(entry.channel.originalNetworkId, entry.service.id)

  /** The logo of the service being watched (media session artwork). */
  fun currentLogo(): Bitmap? {
    val s = _state.value
    val sid = s.selectedService ?: return null
    val onid = _entries.value.firstOrNull {
      it.channel.space == s.current?.space && it.channel.channel == s.current.index && it.service.id == sid
    }?.channel?.originalNetworkId
    return logo(onid, sid)?.asAndroidBitmap()
  }

  fun setVolume(volume: Float) {
    _volume.value = volume
    settings.volume = volume
    applyVolume()
  }

  fun toggleMute() {
    _muted.value = !_muted.value
    applyVolume()
  }

  fun setFocusMuted(muted: Boolean) {
    if (focusMuted == muted) return
    focusMuted = muted
    applyVolume()
  }

  private fun applyVolume() = NativeCore.setVolume(session, _volume.value, _muted.value || focusMuted)

  // MARK: - Servers

  fun selectProfile(id: String) {
    if (id == _currentProfileId.value && _state.value.connection == SessionState.Connection.CONNECTED) return
    _currentProfileId.value = id
    settings.currentProfileId = id
    NativeCore.disconnect(session)
    loadChannels()
    if (active) connect()
  }

  /** From the server menu on the player: switch to `id` and play, also after playback was stopped. */
  fun switchServer(id: String) {
    // Not from the background: a foreground service can't be started there to keep it playing.
    if (visible) active = true
    selectProfile(id)
  }

  fun saveProfile(profile: ServerProfile) {
    val list = _profiles.value.toMutableList()
    val i = list.indexOfFirst { it.id == profile.id }
    if (i >= 0) list[i] = profile else list.add(profile)
    _profiles.value = list
    settings.profiles = list
    if (_currentProfileId.value == null || _currentProfileId.value == profile.id || list.size == 1) {
      // A new first server, or the current one changed: (re)connect with it.
      _currentProfileId.value = null
      selectProfile(profile.id)
    }
  }

  fun deleteProfile(id: String) {
    val list = _profiles.value.filter { it.id != id }
    _profiles.value = list
    settings.profiles = list
    settings.removeData(id)
    File(getApplication<Application>().filesDir, "EPG/$id.json").delete()
    if (_currentProfileId.value == id) {
      NativeCore.disconnect(session)
      _currentProfileId.value = list.firstOrNull()?.id
      settings.currentProfileId = _currentProfileId.value
      loadChannels()
      if (active && list.isNotEmpty()) connect()
    }
  }

  // MARK: - Settings file

  /** Every server with its channel list, and the display settings ([SettingsBackup]). */
  fun exportSettings(): ByteArray {
    val list = _profiles.value
    val prefs = JSONObject().apply {
      put("showCaptions", _showCaptions.value)
      put("captionStyle", _captionStyle.value.key)
      put("backgroundPlayback", _backgroundPlayback.value)
      put("deinterlaceMode", _deinterlace.value.key)
      put("volume", _volume.value.toDouble())
      put("epgAutoGrab", _epgAutoGrab.value)
    }
    val backup = SettingsBackup(list, _currentProfileId.value, list.associate { it.id to settings.profileData(it.id) }, prefs)
    return backup.toJson().toString(2).toByteArray(Charsets.UTF_8)
  }

  /**
   * Adds the servers of a settings file (replacing those with the same ID, with their channel
   * lists) and applies its display settings. Servers that are not in the file are kept.
   */
  fun importSettings(backup: SettingsBackup) {
    val list = _profiles.value.toMutableList()
    val imported = mutableListOf<String>()
    for (p in backup.profiles) {
      // IDs are UUIDs, in upper case from the Apple apps: a server that went there and back keeps its ID here.
      val i = list.indexOfFirst { it.id.equals(p.id, ignoreCase = true) }
      val profile = if (i >= 0) p.copy(id = list[i].id) else p
      if (i >= 0) list[i] = profile else list.add(profile)
      settings.setProfileData(profile.id, backup.profileData[p.id] ?: JSONObject())
      imported.add(profile.id)
    }
    _profiles.value = list
    settings.profiles = list
    val o = backup.preferences
    (o.opt("showCaptions") as? Boolean)?.let(::setShowCaptions)
    (o.opt("captionStyle") as? String)?.let { setCaptionStyle(CaptionStyle.of(it)) }
    (o.opt("backgroundPlayback") as? Boolean)?.let(::setBackgroundPlayback)
    (o.opt("deinterlaceMode") as? String)?.let { setDeinterlace(DeinterlaceMode.of(it)) }
    (o.opt("volume") as? Number)?.toFloat()?.takeIf { !it.isNaN() }?.let { setVolume(it.coerceIn(0f, 1f)) }
    (o.opt("epgAutoGrab") as? Boolean)?.let(::setEpgAutoGrab)
    // The current server was replaced (address, channel list), or there was none: (re)connect.
    val current = _currentProfileId.value?.takeIf { id -> list.any { it.id == id } }
    if (current == null || current in imported) {
      val target = current ?: list.firstOrNull { it.id.equals(backup.currentProfileId, ignoreCase = true) }?.id ?: list.first().id
      _currentProfileId.value = null
      selectProfile(target)
    }
  }

  // MARK: - Channel list

  private fun loadChannels() {
    val id = _currentProfileId.value
    _scanned.value = if (id != null) settings.scan(id) else emptyList()
    _hidden.value = if (id != null) settings.hiddenChannels(id) else emptySet()
    _epgLastGrab.value = if (id != null) settings.epgLastGrab(id) else 0
    _onAir.value = emptyMap()
    rebuildEntries()
  }

  private fun rebuildEntries() {
    val id = _currentProfileId.value
    val all = _scanned.value.flatMap { ch -> ch.services.filter { it.isViewable }.map { ChannelEntry(ch, it) } }
    val rank = (if (id != null) settings.channelOrder(id) else emptyList()).withIndex().associate { it.value to it.index }
    _entries.value = all.withIndex()
      .sortedWith(compareBy({ rank[it.value.id] ?: Int.MAX_VALUE }, { it.index }))
      .map { it.value }
    pushChannels()
    refreshOnAir()
  }

  /** The native side needs the list for the guide grab (which channels, in which order). */
  private fun pushChannels() {
    val o = JSONObject()
    o.put("scan", JSONArray(_scanned.value.map { it.json }))
    o.put("visible", JSONArray(visibleEntries.map { it.id }))
    NativeCore.setChannels(session, o.toString().toByteArray(Charsets.UTF_8))
  }

  fun setHidden(entry: ChannelEntry, hidden: Boolean) {
    val id = _currentProfileId.value ?: return
    _hidden.value = if (hidden) _hidden.value + entry.id else _hidden.value - entry.id
    settings.setHiddenChannels(id, _hidden.value)
    pushChannels()
  }

  /** Move an entry one place up or down among the entries of its tuning space. */
  fun move(entry: ChannelEntry, delta: Int) {
    val pos = spaceEntries(entry).indexOfFirst { it.id == entry.id }
    if (pos >= 0) moveTo(entry, pos + delta)
  }

  /** The entries of [entry]'s tuning space, in the current order. */
  fun spaceEntries(entry: ChannelEntry): List<ChannelEntry> =
    _entries.value.filter { it.channel.space == entry.channel.space }

  /**
   * Move an entry to [target] among the entries of its tuning space (0 = first; clamped), shifting
   * the ones between. [save] false while a drag is under way: the order is saved when it ends.
   */
  fun moveTo(entry: ChannelEntry, target: Int, save: Boolean = true) {
    val list = _entries.value.toMutableList()
    val slots = list.indices.filter { list[it].channel.space == entry.channel.space }
    val order = slots.map { list[it] }.toMutableList()
    val pos = order.indexOfFirst { it.id == entry.id }
    val to = target.coerceIn(0, order.size - 1)
    if (pos < 0 || pos == to) {
      if (save) saveOrder()
      return
    }
    order.add(to, order.removeAt(pos))
    slots.forEachIndexed { i, slot -> list[slot] = order[i] }
    _entries.value = list
    if (save) saveOrder()
  }

  fun saveOrder() {
    val id = _currentProfileId.value ?: return
    settings.setChannelOrder(id, _entries.value.map { it.id })
    pushChannels()
  }

  // MARK: - Channel scan

  fun startScan(spaces: Set<Int>) {
    if (spaces.isEmpty()) return
    scanSpaces = spaces
    NativeCore.startScan(session, spaces.toIntArray())
  }

  fun cancelScan() = NativeCore.cancelScan(session)

  private fun scanFinished(profile: ServerProfile, scan: SessionState.Scan, state: SessionState) {
    if (!scan.cancelled) {
      val kept = _scanned.value.filter { it.space !in scanSpaces }
      val result = (kept + scan.found).sortedWith(compareBy({ it.space }, { it.channel }))
      _scanned.value = result
      settings.setScan(profile.id, result)
      autoHideSubChannels(profile, result)
      rebuildEntries()
    }
    // Back to watching: the channel we were on, else the first one found.
    if (state.connection == SessionState.Connection.CONNECTED) tuneToLastChannel(state)
  }

  /**
   * Hide multi-programming sub-channels (same name as the main service on the same channel) the
   * first time they are found. Entries seen before keep whatever the user chose.
   */
  private fun autoHideSubChannels(profile: ServerProfile, channels: List<ScannedChannel>) {
    val known = settings.knownChannels(profile.id).toMutableSet()
    val hidden = _hidden.value.toMutableSet()
    for (ch in channels) {
      val dups = ch.duplicateNameServiceIds
      for (s in ch.services.filter { it.isViewable }) {
        val e = ChannelEntry(ch, s)
        if (e.id in known) continue
        if (s.id in dups) hidden.add(e.id)
        known.add(e.id)
      }
    }
    _hidden.value = hidden
    settings.setHiddenChannels(profile.id, hidden)
    settings.setKnownChannels(profile.id, known)
  }

  fun clearScan() {
    val id = _currentProfileId.value ?: return
    settings.setScan(id, emptyList())
    settings.setChannelOrder(id, emptyList())
    settings.setHiddenChannels(id, emptySet())
    settings.setKnownChannels(id, emptySet())
    loadChannels()
  }

  // MARK: - Programme guide

  fun startEpgGrab() = startEpgGrab(auto = false)

  /**
   * Grab the current BonDriver's guide, then other profiles' for the bands it does not receive
   * (their guides go to their own files, as in the Apple apps). Automatic grabs visit only the
   * BonDrivers whose last full grab is older than [autoGrabInterval].
   */
  private fun startEpgGrab(auto: Boolean) {
    val current = currentProfile ?: return
    val now = System.currentTimeMillis()
    fun due(id: String) = !auto || now - settings.epgLastGrab(id) > autoGrabInterval && (id == current.id || !otherGrabFailed)
    // Other BonDrivers of the same server first.
    val others = _profiles.value.filter { it.id != current.id }.sortedBy { it.address.trim() != current.address.trim() }
      .mapNotNull { p ->
        val scan = settings.scan(p.id)
        if (scan.isEmpty()) return@mapNotNull null
        JSONObject().apply {
          put("name", p.displayName)
          put("server", p.toNative())
          put("scan", JSONArray(scan.map { it.json }))
          put("order", JSONArray(settings.channelOrder(p.id)))
          put("hidden", JSONArray(settings.hiddenChannels(p.id).toList()))
          put("due", due(p.id))
        }
      }
    val currentDue = due(current.id)
    if (auto && !currentDue && others.none { it.getBoolean("due") }) return
    val o = JSONObject()
    o.put("auto", auto)
    o.put("currentDue", currentDue)
    o.put("others", JSONArray(others))
    NativeCore.startEpgGrab(session, o.toString().toByteArray(Charsets.UTF_8))
  }

  fun cancelEpgGrab() {
    grabCancelled = true
    NativeCore.cancelEpgGrab(session)
  }

  fun clearEpg() {
    val id = _currentProfileId.value ?: return
    NativeCore.clearEpg(session)
    settings.setEpgLastGrab(id, 0)
    _epgLastGrab.value = 0
    _onAir.value = emptyMap()
  }

  fun setEpgAutoGrab(on: Boolean) {
    _epgAutoGrab.value = on
    settings.epgAutoGrab = on
    lastAutoCheck = 0
    checkAutoGrab()
  }

  /**
   * Automatic grabs while connected, checked once a minute: when the last complete one of the
   * current BonDriver, or of another profile's for a band it does not receive, is older than [autoGrabInterval];
   * not again after an error or a cancel (until the next connection).
   */
  private fun checkAutoGrab() {
    val s = _state.value
    val now = System.currentTimeMillis()
    if (!_epgAutoGrab.value || s.connection != SessionState.Connection.CONNECTED) return
    if (s.scan?.running == true || s.grab?.running == true || visibleEntries.isEmpty()) return
    if (s.grab?.error != null || grabCancelled) return
    if (now - lastAutoCheck < 60_000) return
    lastAutoCheck = now
    startEpgGrab(auto = true)
  }

  /** Events of each entry overlapping `from`…`to` (Unix seconds), off the main thread. */
  suspend fun guide(entries: List<ChannelEntry>, from: Double, to: Double): List<List<GuideEvent>> =
    withContext(Dispatchers.Default) {
      query(entries, from, to, null) ?: entries.map { emptyList() }
    }

  /**
   * Programmes of `entries` from `from` (Unix seconds) on matching `search` (words, all of which
   * must appear) and `genre`, by start time, at most `limit` (the core's `EPGSearch`).
   */
  suspend fun searchGuide(entries: List<ChannelEntry>, search: String, genre: Int?, from: Double, limit: Int = 500): List<Pair<ChannelEntry, GuideEvent>> =
    withContext(Dispatchers.Default) {
      // The guide holds at most about a week ahead.
      val lists = query(entries, from, from + 30 * 86400.0, null, search, genre, limit) ?: return@withContext emptyList()
      lists.flatMapIndexed { i, events -> events.map { Triple(i, entries[i], it) } }
        .sortedWith(compareBy({ it.third.start }, { it.first }))
        .take(limit)
        .map { it.second to it.third }
    }

  /** One event with its extended items. */
  suspend fun guideEvent(entry: ChannelEntry, event: GuideEvent): GuideEvent? = withContext(Dispatchers.Default) {
    query(listOf(entry), event.start, event.end, event.id)?.firstOrNull()?.firstOrNull()
  }

  private fun query(
    entries: List<ChannelEntry>, from: Double, to: Double, eventId: Int?, search: String? = null, genre: Int? = null,
    limit: Int? = null,
  ): List<List<GuideEvent>>? {
    val q = JSONObject()
    q.put("services", JSONArray(entries.map { e ->
      JSONObject().apply {
        e.channel.originalNetworkId?.let { put("onid", it) }
        put("tsid", e.channel.transportStreamId)
        put("sid", e.service.id)
      }
    }))
    q.put("from", from)
    q.put("to", to)
    eventId?.let { q.put("eventID", it) }
    search?.let { q.put("search", it) }
    genre?.let { q.put("genre", it) }
    limit?.let { q.put("limit", it) }
    val bytes = NativeCore.epgQuery(session, q.toString().toByteArray(Charsets.UTF_8)) ?: return null
    val services = JSONObject(String(bytes, Charsets.UTF_8)).optJSONArray("services") ?: return null
    return (0 until services.length()).map { i ->
      val list = services.getJSONArray(i)
      (0 until list.length()).map { GuideEvent.parse(list.getJSONObject(it)) }
    }
  }

  private fun refreshOnAir() {
    val entries = _entries.value
    if (entries.isEmpty()) {
      _onAir.value = emptyMap()
      return
    }
    viewModelScope.launch {
      val now = System.currentTimeMillis() / 1000.0
      val events = guide(entries, now, now + 1)
      if (entries != _entries.value) return@launch
      _onAir.value = entries.zip(events).mapNotNull { (e, list) -> list.firstOrNull()?.let { e.id to it } }.toMap()
    }
  }

  companion object {
    /** Seconds the skip buttons of a file move by, as in the Apple apps. */
    private const val SKIP_BACK = 10.0
    private const val SKIP_FORWARD = 30.0

    const val autoGrabInterval = 6 * 3600 * 1000L
  }
}
