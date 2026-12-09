import AppTrackingTransparency
import GoogleMobileAds
import os
import SwiftUI
import UserMessagingPlatform

/// AdMob banner ads (iOS only). On each launch: Google's consent check (UMP; a form only where the
/// law needs one, e.g. EEA / UK), then App Tracking Transparency, then the SDK starts and banners load.
/// IDs come from `iOS/AdMob.xcconfig` (Google's test IDs unless `AdMob.local.xcconfig` sets real ones).
@MainActor @Observable
final class Ads {
    /// Consent allows ad requests and the SDK has started: banners may load.
    private(set) var isReady = false
    /// The user must be able to change their consent (EEA / UK): Settings shows a button for it.
    private(set) var privacyOptionsRequired = false
    @ObservationIgnored private var started = false

    static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "BonView", category: "ads")

    /// Google's sample banner unit, which always serves test ads.
    private static let testBannerUnitID = "ca-app-pub-3940256099942544/2435281174"

    /// Debug builds always use the test unit (clicking real ads in development counts as invalid traffic).
    static var bannerUnitID: String {
        #if DEBUG
        return testBannerUnitID
        #else
        return Bundle.main.object(forInfoDictionaryKey: "BonViewAdMobBannerUnitID") as? String ?? testBannerUnitID
        #endif
    }

    /// Runs the consent flow once per launch (Google asks for a consent update on every launch).
    func start() {
        guard !started else { return }
        started = true
        #if DEBUG
        // App Store screenshots (docs/app-store-review.md): launch with `-BonViewScreenshots YES` for no
        // consent / ATT prompts and no test banner, which only Simulators and Debug builds would show.
        if UserDefaults.standard.bool(forKey: "BonViewScreenshots") { return }
        #endif
        Task { await run() }
    }

    private func run() async {
        let consent = ConsentInformation.shared
        do {
            try await consent.requestConsentInfoUpdate(with: RequestParameters())
            // Consent from an earlier launch: start loading while any form is shown.
            startSDKIfAllowed()
            await waitUntilActive()
            try await ConsentForm.loadAndPresentIfRequired(from: Self.topViewController())
        } catch {
            // Offline or no form configured: consent obtained earlier still allows requests.
            Self.log.error("consent: \(error.localizedDescription, privacy: .public)")
        }
        privacyOptionsRequired = consent.privacyOptionsRequirementStatus == .required
        // The UMP "IDFA explainer" message (if configured in AdMob) has asked already; otherwise ask here.
        // Only an active app can show the prompt.
        if ATTrackingManager.trackingAuthorizationStatus == .notDetermined {
            await waitUntilActive()
            _ = await ATTrackingManager.requestTrackingAuthorization()
        }
        startSDKIfAllowed()
    }

    /// Settings > 広告のプライバシー設定 (only offered when `privacyOptionsRequired`).
    func presentPrivacyOptions() {
        Task {
            do {
                try await ConsentForm.presentPrivacyOptionsForm(from: Self.topViewController())
            } catch {
                Self.log.error("privacy options: \(error.localizedDescription, privacy: .public)")
            }
            startSDKIfAllowed()
        }
    }

    private func startSDKIfAllowed() {
        guard !isReady, ConsentInformation.shared.canRequestAds else { return }
        MobileAds.shared.start()
        isReady = true
    }

    private func waitUntilActive() async {
        while UIApplication.shared.applicationState != .active {
            try? await Task.sleep(for: .milliseconds(250))
        }
    }

    /// The forms are presented over whatever is on top (the settings sheet, for the privacy options).
    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap(\.windows).first { $0.isKeyWindow } ?? scenes.first?.windows.first
        var vc = window?.rootViewController
        while let presented = vc?.presentedViewController, !presented.isBeingDismissed { vc = presented }
        return vc
    }
}

/// Anchored adaptive banner for a given width (the standard size, 50–90 pt high: the large one took about
/// 125 pt of an iPhone's panel); takes no space until the SDK may load ads.
struct AdBanner: View {
    @Environment(Ads.self) private var ads
    var width: CGFloat

    var body: some View {
        if ads.isReady, width >= 300 {
            // Whole points, so small layout changes don't make a new banner (and a new request).
            let w = width.rounded(.down)
            // Deprecated in SDK 13 in favour of the large size, which is too tall under the picture.
            LoadedBanner(adSize: currentOrientationAnchoredAdaptiveBanner(width: w))
                .id(w)
        }
    }
}

/// Keeps the banner out of the layout until an ad has arrived, so an unfilled request (common before the
/// app is approved in AdMob, or offline) leaves no empty slot. Once shown it stays: a later refresh that
/// fails keeps the previous ad on screen.
private struct LoadedBanner: View {
    let adSize: AdSize
    @State private var hasAd = false

    var body: some View {
        let size = adSize.size
        // The banner view always has its full size (the SDK expects that); the slot around it is clipped
        // to nothing until then.
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: hasAd ? size.height : 0)
            .overlay(alignment: .top) {
                BannerContainer(adSize: adSize) {
                    withAnimation { hasAd = true }
                }
                .frame(width: size.width, height: size.height)
            }
            .clipped()
    }
}

private struct BannerContainer: UIViewRepresentable {
    let adSize: AdSize
    var didReceiveAd: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> BannerView {
        let banner = BannerView(adSize: adSize)
        banner.adUnitID = Ads.bannerUnitID
        context.coordinator.didReceiveAd = didReceiveAd
        banner.delegate = context.coordinator
        banner.load(Request())
        return banner
    }

    func updateUIView(_ uiView: BannerView, context: Context) {
        context.coordinator.didReceiveAd = didReceiveAd
    }

    final class Coordinator: NSObject, BannerViewDelegate {
        var didReceiveAd: () -> Void = {}

        func bannerViewDidReceiveAd(_ bannerView: BannerView) {
            didReceiveAd()
        }

        func bannerView(_ bannerView: BannerView, didFailToReceiveAdWithError error: Error) {
            Ads.log.notice("banner: \(error.localizedDescription, privacy: .public)")
        }
    }
}
