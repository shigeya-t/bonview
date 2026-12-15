package io.github.shigeya_t.bonview

import android.app.Activity
import android.content.Context
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.viewinterop.AndroidView
import com.google.android.gms.ads.AdListener
import com.google.android.gms.ads.AdRequest
import com.google.android.gms.ads.AdSize
import com.google.android.gms.ads.AdView
import com.google.android.gms.ads.LoadAdError
import com.google.android.gms.ads.MobileAds
import com.google.android.ump.ConsentInformation
import com.google.android.ump.ConsentRequestParameters
import com.google.android.ump.UserMessagingPlatform
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlin.coroutines.resume

/**
 * Consent (UMP: Google's form where the law needs one) and the Mobile Ads SDK, as `Ads.swift` in
 * the iOS app. Android has no App Tracking Transparency prompt.
 */
class Ads {
  /** Consent allows ad requests and the SDK has started. */
  var ready by mutableStateOf(false)
    private set
  /** Some consent messages (GDPR) need a way back to the choices: 広告のプライバシー設定 in the settings. */
  var privacyOptionsRequired by mutableStateOf(false)
    private set
  private var gathering = false

  /** Runs each time the app comes to the front until ads may be requested (consent can expire). */
  suspend fun gatherConsent(activity: Activity) {
    if (ready || gathering || screenshotMode(activity)) return
    gathering = true
    try {
      val consent = UserMessagingPlatform.getConsentInformation(activity)
      // On failure (offline, no message configured) the choices of an earlier launch still apply.
      suspendCancellableCoroutine { continuation ->
        consent.requestConsentInfoUpdate(
          activity, ConsentRequestParameters.Builder().build(),
          { continuation.resume(Unit) }, { continuation.resume(Unit) },
        )
      }
      // Consent from an earlier launch: start loading while any form is shown.
      start(activity, consent)
      suspendCancellableCoroutine { continuation ->
        UserMessagingPlatform.loadAndShowConsentFormIfRequired(activity) { continuation.resume(Unit) }
      }
      privacyOptionsRequired =
        consent.privacyOptionsRequirementStatus == ConsentInformation.PrivacyOptionsRequirementStatus.REQUIRED
      start(activity, consent)
    } finally {
      gathering = false
    }
  }

  /** Settings > 広告のプライバシー設定 (offered only when [privacyOptionsRequired]). */
  fun showPrivacyOptions(activity: Activity) {
    UserMessagingPlatform.showPrivacyOptionsForm(activity) {
      start(activity, UserMessagingPlatform.getConsentInformation(activity))
    }
  }

  private fun start(activity: Activity, consent: ConsentInformation) {
    if (ready || !consent.canRequestAds()) return
    ready = true
    // Starting the SDK takes a while; it is meant to run off the main thread.
    CoroutineScope(Dispatchers.IO).launch { MobileAds.initialize(activity.applicationContext) }
  }

  companion object {
    /**
     * Debug builds started for store screenshots show no consent form and no test banner:
     * `adb shell am start -n io.github.shigeya_t.bonview/.MainActivity --ez BonViewScreenshots true`
     * (remembered until the app is reinstalled).
     */
    fun screenshotMode(context: Context): Boolean =
      BuildConfig.DEBUG && context.getSharedPreferences("settings", Context.MODE_PRIVATE).getBoolean("BonViewScreenshots", false)

    fun setScreenshotMode(context: Context, on: Boolean) {
      if (!BuildConfig.DEBUG) return
      context.getSharedPreferences("settings", Context.MODE_PRIVATE).edit().putBoolean("BonViewScreenshots", on).apply()
    }
  }
}

/**
 * An inline adaptive banner across the width, as in the iOS app: the ad picks its height (usually
 * 50 dp), at most [maxHeightDp] so a tall ad can't squeeze the panel. It takes no room until an ad
 * has arrived; a later refresh that fails keeps the ad on show.
 */
@Composable
fun BannerAd(ads: Ads, modifier: Modifier = Modifier) {
  if (!ads.ready) return
  BoxWithConstraints(modifier.fillMaxWidth()) {
    val width = maxWidth.value.toInt()
    if (width < 300) return@BoxWithConstraints
    // Height of the ad on show, in pixels; 0 until one arrives.
    var height by remember { mutableIntStateOf(0) }
    val density = LocalDensity.current
    // A new width (rotation, a resized window) needs an ad of the new size.
    key(width) {
      Box(Modifier.fillMaxWidth().height(with(density) { height.toDp() }).clipToBounds()) {
        // Measured at its own height even before an ad arrives (the SDK does not load into a
        // zero-height view); the box above hides it until then.
        AndroidView(
          modifier = Modifier.fillMaxWidth().wrapContentHeight(Alignment.Top, unbounded = true),
          factory = { context ->
            AdView(context).apply {
              setAdSize(AdSize.getInlineAdaptiveBannerAdSize(width, maxHeightDp))
              adUnitId = BuildConfig.BANNER_UNIT_ID
              adListener = object : AdListener() {
                // An inline adaptive ad reports its own size.
                override fun onAdLoaded() {
                  height = adSize?.getHeightInPixels(context) ?: 0
                }

                override fun onAdFailedToLoad(error: LoadAdError) {}
              }
              loadAd(AdRequest.Builder().build())
            }
          },
          onRelease = { it.destroy() },
        )
      }
    }
  }
}

/** Tallest ad allowed (the standard sizes are 50 and 90 dp; a 250 dp rectangle would hide the panel). */
private const val maxHeightDp = 90
