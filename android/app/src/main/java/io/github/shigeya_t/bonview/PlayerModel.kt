package io.github.shigeya_t.bonview

import android.app.Application
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch

/**
 * The app's model: the saved servers and the native session (connection + player), whose state
 * is polled into [state].
 */
class PlayerModel(application: Application) : AndroidViewModel(application) {
  private val settings = Settings(application)
  val session: Long = NativeCore.create()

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

  /** The app is in the foreground: stay connected. */
  private var active = false

  /** Android 17+: the user allowed access to the local network (always true before). */
  private val _localNetworkAllowed = MutableStateFlow(true)
  val localNetworkAllowed: StateFlow<Boolean> = _localNetworkAllowed.asStateFlow()

  fun setLocalNetworkAllowed(allowed: Boolean) {
    _localNetworkAllowed.value = allowed
  }

  init {
    NativeCore.setVolume(session, _volume.value, false)
    viewModelScope.launch {
      while (true) {
        NativeCore.state(session, _state.value.version)?.let { bytes ->
          val old = _state.value
          val new = SessionState.parse(String(bytes, Charsets.UTF_8))
          _state.value = new
          stateChanged(old, new)
        }
        delay(100)
      }
    }
  }

  private fun stateChanged(old: SessionState, new: SessionState) {
    val profile = currentProfile ?: return
    // Just connected: go to the last channel (or the first).
    if (old.connection != SessionState.Connection.CONNECTED && new.connection == SessionState.Connection.CONNECTED && new.current == null) {
      val all = new.spaces.flatMap { it.channels }
      val last = settings.lastChannel(profile.id)
      val ch = all.firstOrNull { it.space == last?.first && it.index == last.second } ?: all.firstOrNull()
      if (ch != null) tune(ch, if (ch.space == last?.first && ch.index == last.second) last.third else null)
    }
    // Remember where we are.
    val cur = new.current
    if (cur != null && !new.tuning && !new.locked && (cur != old.current || new.selectedService != old.selectedService)) {
      settings.setLastChannel(profile.id, cur.space, cur.index, new.selectedService)
    }
  }

  // MARK: - Lifecycle

  fun start() {
    active = true
    if (_state.value.connection == SessionState.Connection.IDLE) connect()
  }

  fun stop() {
    active = false
    NativeCore.disconnect(session)
  }

  override fun onCleared() {
    NativeCore.destroy(session)
  }

  // MARK: - Actions

  fun connect() {
    if (!_localNetworkAllowed.value) return
    val profile = currentProfile ?: return
    NativeCore.connect(session, profile.toNativeJson())
  }

  fun tune(channel: SessionState.Channel, service: Int? = null) {
    NativeCore.tune(session, channel.space, channel.index, service ?: -1)
  }

  fun selectService(id: Int) = NativeCore.selectService(session, id)

  fun selectAudio(index: Int) = NativeCore.selectAudio(session, index)

  fun setVolume(volume: Float) {
    _volume.value = volume
    settings.volume = volume
    NativeCore.setVolume(session, volume, _muted.value)
  }

  fun toggleMute() {
    _muted.value = !_muted.value
    NativeCore.setVolume(session, _volume.value, _muted.value)
  }

  // MARK: - Servers

  fun selectProfile(id: String) {
    if (id == _currentProfileId.value && _state.value.connection == SessionState.Connection.CONNECTED) return
    _currentProfileId.value = id
    settings.currentProfileId = id
    NativeCore.disconnect(session)
    if (active) connect()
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
    if (_currentProfileId.value == id) {
      NativeCore.disconnect(session)
      _currentProfileId.value = list.firstOrNull()?.id
      settings.currentProfileId = _currentProfileId.value
      if (active && list.isNotEmpty()) connect()
    }
  }
}
