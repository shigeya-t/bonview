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

    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "BonView", category: "ads")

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

/// Anchored adaptive banner for a given width; takes no space until the SDK may load ads.
struct AdBanner: View {
    @Environment(Ads.self) private var ads
    var width: CGFloat

    var body: some View {
        if ads.isReady, width >= 300 {
            // Whole points, so small layout changes don't make a new banner (and a new request).
            let w = width.rounded(.down)
            let size = largeAnchoredAdaptiveBanner(width: w)
            BannerContainer(adSize: size)
                .frame(width: size.size.width, height: size.size.height)
                .frame(maxWidth: .infinity)
                .id(w)
        }
    }
}

private struct BannerContainer: UIViewRepresentable {
    let adSize: AdSize

    func makeUIView(context: Context) -> BannerView {
        let banner = BannerView(adSize: adSize)
        banner.adUnitID = Ads.bannerUnitID
        banner.load(Request())
        return banner
    }

    func updateUIView(_ uiView: BannerView, context: Context) {}
}
