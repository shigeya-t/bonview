package io.github.shigeya_t.bonview.ui

import android.content.Context
import android.content.pm.PackageManager
import androidx.activity.compose.LocalOnBackPressedDispatcherOwner
import androidx.compose.foundation.IndicationNodeFactory
import androidx.compose.foundation.LocalIndication
import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.border
import androidx.compose.foundation.focusable
import androidx.compose.foundation.gestures.animateScrollBy
import androidx.compose.foundation.interaction.FocusInteraction
import androidx.compose.foundation.interaction.InteractionSource
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.ripple.RippleAlpha
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LocalRippleConfiguration
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.RippleConfiguration
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusDirection
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.drawscope.ContentDrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEvent
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onKeyEvent
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.node.DelegatableNode
import androidx.compose.ui.node.DrawModifierNode
import androidx.compose.ui.node.invalidateDraw
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.launch

/** An Android TV device: no touchscreen, everything is done with a remote control's D-pad. */
val Context.isTelevision: Boolean
  get() = packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK)

/** The app runs on a TV ([isTelevision]). */
val LocalTv = staticCompositionLocalOf { false }

/** The OK button in the middle of the D-pad (or a keyboard's Enter). */
val KeyEvent.isOk: Boolean
  get() = key == Key.DirectionCenter || key == Key.Enter || key == Key.NumPadEnter

/** On a TV the focused control must stand out from across the room: Material's own focus layer (10 %) does not. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun TvFocusStyle(content: @Composable () -> Unit) {
  val ripple = RippleConfiguration(
    color = Color.White,
    rippleAlpha = RippleAlpha(draggedAlpha = 0.16f, focusedAlpha = 0.2f, hoveredAlpha = 0.16f, pressedAlpha = 0.4f),
  )
  CompositionLocalProvider(
    LocalRippleConfiguration provides ripple, // buttons, chips, tabs, switches
    LocalIndication provides TvFocusIndication, // clickable rows
    content = content,
  )
}

/** A light fill and a frame around the focused row. */
private data object TvFocusIndication : IndicationNodeFactory {
  override fun create(interactionSource: InteractionSource): DelegatableNode = Node(interactionSource)

  private class Node(private val source: InteractionSource) : Modifier.Node(), DrawModifierNode {
    private var focused = false

    override fun onAttach() {
      coroutineScope.launch {
        source.interactions.collect {
          when (it) {
            is FocusInteraction.Focus -> focused = true
            is FocusInteraction.Unfocus -> focused = false
            else -> return@collect
          }
          invalidateDraw()
        }
      }
    }

    override fun ContentDrawScope.draw() {
      if (focused) drawRoundRect(Color.White.copy(alpha = 0.16f), cornerRadius = CornerRadius(8.dp.toPx()))
      drawContent()
      if (focused) {
        val w = 2.dp.toPx()
        drawRoundRect(
          Color.White, topLeft = Offset(w / 2, w / 2), size = Size(size.width - w, size.height - w),
          cornerRadius = CornerRadius(8.dp.toPx()), style = Stroke(w),
        )
      }
    }
  }
}

/**
 * For the control a screen starts on: on a TV it gets the focus when the screen (or, with [key],
 * that part of it) appears, so the remote control has somewhere to start. Nothing elsewhere.
 */
@Composable
fun Modifier.initialFocus(key: Any? = Unit): Modifier {
  if (!LocalTv.current) return this
  val requester = remember { FocusRequester() }
  LaunchedEffect(key) { requester.requestWhenAttached() }
  return focusRequester(requester)
}

/** Lists compose their rows a frame or two after the screen: try until the target is there. */
suspend fun FocusRequester.requestWhenAttached() {
  repeat(20) {
    withFrameNanos {}
    if (runCatching { requestFocus() }.getOrNull() == true) return
  }
}

/**
 * Long text on a TV: a remote control moves the focus, not the page, so the text takes the focus
 * and Up / Down scroll it. Up at the top goes on to what is above. Nothing elsewhere.
 */
@Composable
fun Modifier.tvScroll(scroll: ScrollState, initialFocus: Boolean = true): Modifier {
  if (!LocalTv.current) return this
  val scope = rememberCoroutineScope()
  return this
    .then(if (initialFocus) Modifier.initialFocus() else Modifier)
    .onPreviewKeyEvent { e ->
      val down = when (e.key) {
        Key.DirectionDown -> true
        Key.DirectionUp -> false
        else -> return@onPreviewKeyEvent false
      }
      if (!down && !scroll.canScrollBackward) return@onPreviewKeyEvent false
      if (e.type == KeyEventType.KeyDown) {
        val step = scroll.viewportSize * 0.4f
        scope.launch { scroll.animateScrollBy(if (down) step else -step) }
      }
      true
    }
    .focusable()
}

/**
 * For text fields on a TV, which otherwise keep the D-pad for the text cursor: Up / Down go to the
 * next control, OK opens the on-screen keyboard ([onEdit]). Nothing elsewhere.
 */
@Composable
fun Modifier.tvTextField(onEdit: () -> Unit = {}): Modifier {
  if (!LocalTv.current) return this
  val focus = LocalFocusManager.current
  val keyboard = LocalSoftwareKeyboardController.current
  return onPreviewKeyEvent { e ->
    val down = e.type == KeyEventType.KeyDown
    when (e.key) {
      Key.DirectionUp -> { if (down) focus.moveFocus(FocusDirection.Up); true }
      Key.DirectionDown -> { if (down) focus.moveFocus(FocusDirection.Down); true }
      Key.DirectionCenter -> { if (!down) { onEdit(); keyboard?.show() }; true }
      else -> false
    }
  }
}

/**
 * A field of a form. On a TV it is read-only until OK is pressed on it: a field that can be typed
 * in opens the keyboard over the form as soon as the focus passes through.
 */
@Composable
fun FormField(
  value: String,
  onValueChange: (String) -> Unit,
  label: String,
  placeholder: String? = null,
  isError: Boolean = false,
  keyboardType: KeyboardType = KeyboardType.Text,
) {
  val tv = LocalTv.current
  var editing by remember { mutableStateOf(false) }
  OutlinedTextField(
    value, onValueChange, label = { Text(label) }, placeholder = placeholder?.let { { Text(it) } }, singleLine = true,
    isError = isError, readOnly = tv && !editing, keyboardOptions = KeyboardOptions(keyboardType = keyboardType),
    modifier = Modifier.fillMaxWidth().tvTextField { editing = true }.onFocusChanged { if (!it.isFocused) editing = false },
  )
}

/** A white frame while focused, for the controls on which a TV's focus layer alone is hard to see. */
@Composable
fun Modifier.tvFocusFrame(shape: Shape): Modifier {
  if (!LocalTv.current) return this
  var focused by remember { mutableStateOf(false) }
  return onFocusChanged { focused = it.isFocused }.then(if (focused) Modifier.border(3.dp, Color.White, shape) else Modifier)
}

/**
 * The back button as such on every screen: with a control focused, Compose would use the key to
 * move the focus to what the control is in, and the screen's BackHandler would never see it.
 * (Android 16+ sends no key but calls the dispatcher itself.)
 */
@Composable
fun Modifier.tvBack(): Modifier {
  val dispatcher = LocalOnBackPressedDispatcherOwner.current?.onBackPressedDispatcher ?: return this
  var pressed by remember { mutableStateOf(false) }
  return onKeyEvent { e ->
    if (e.key != Key.Back) return@onKeyEvent false
    if (e.type == KeyEventType.KeyDown) {
      pressed = true
    } else if (pressed) {
      pressed = false
      dispatcher.onBackPressed()
    }
    true
  }
}

/** The app bar's back arrow; a remote control has its own back button. */
@Composable
fun BackButton(onBack: () -> Unit, label: String = "戻る") {
  if (LocalTv.current) return
  IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = label) }
}
