package io.github.shigeya_t.bonview.ui

import androidx.compose.runtime.Composable
import androidx.compose.runtime.State
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.remember
import io.github.shigeya_t.bonview.PlayerModel
import io.github.shigeya_t.bonview.SessionState
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map

/**
 * One part of the session state, as Compose state that changes only when that part does. The
 * whole state is replaced about twice a second while playing (status, signal level), so a screen
 * that reads `model.state` recomposes every time. `select` is taken from the first composition.
 */
@Composable
fun <T> PlayerModel.stateOf(select: (SessionState) -> T): State<T> {
  val flow = remember(this) { state.map(select).distinctUntilChanged() }
  // The current value only for the first composition (collectAsState ignores it afterwards), read
  // once rather than on every recomposition.
  val initial = remember(this) { select(state.value) }
  return flow.collectAsState(initial = initial)
}
