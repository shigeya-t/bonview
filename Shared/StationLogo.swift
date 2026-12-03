import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import TSCore

/// Broadcaster logos: collected from every stream the app reads (the one being watched and the
/// background guide grab, CDT + SDT logo descriptors, see `TSCore/Logo.swift`), kept in
/// `~/Library/Application Support/BonView/Logos.json`, shared with `BonView --update-epg`.
extension AppModel {
    static var logoURL: URL {
        URL.applicationSupportDirectory.appendingPathComponent("BonView/Logos.json")
    }

    /// Modification date of the logo file when this process last read or wrote it
    /// (`epgFileQueue` only).
    private static var logoFileDate: Date?

    func addLogos(_ updates: LogoStore) {
        guard !updates.isEmpty else { return }
        var merged = logos
        merged.merge(updates)
        guard merged != logos else { return }
        logos = merged
        logosUnsaved.merge(updates)
    }

    /// Called every second from `epgTick`.
    func logoTick() {
        addLogos(passiveEPG.takeLogoUpdates())
        if Date().timeIntervalSince(logoLastSync) >= 60 { syncLogos() }
    }

    /// Write what was received since the last write, and pick up what another process
    /// (`--update-epg`) wrote.
    func syncLogos() {
        logoLastSync = Date()
        let unsaved = logosUnsaved
        logosUnsaved = LogoStore()
        let url = Self.logoURL
        Self.epgFileQueue.async { [weak self] in
            let changed = Self.modificationDate(url) != Self.logoFileDate
            guard changed || !unsaved.isEmpty else { return }
            let store = Self.withEPGFileLock { Self.mergeLogos(unsaved, into: url) }
            DispatchQueue.main.async { self?.adoptSavedLogos(store) }
        }
    }

    /// Add logos to the saved file (`--update-epg`).
    static func mergeIntoLogoFile(_ updates: LogoStore) {
        let url = logoURL
        epgFileQueue.async { _ = withEPGFileLock { mergeLogos(updates, into: url) } }
    }

    /// Read-merge-write under the file lock; returns what is now saved.
    private static func mergeLogos(_ updates: LogoStore, into url: URL) -> LogoStore {
        let date = modificationDate(url)
        var store = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(LogoStore.self, from: $0) } ?? LogoStore()
        logoFileDate = date
        let before = store
        store.merge(updates)
        if store != before {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let data = try? JSONEncoder().encode(store) {
                try? data.write(to: url, options: .atomic)
                logoFileDate = modificationDate(url)
            }
        }
        return store
    }

    /// Add another device's logos (`CloudGuide`) to the saved file (`epgFileQueue` only): only
    /// what this device lacks, so two devices with different versions of a logo don't keep
    /// replacing each other's. Returns what is now saved when that changed it.
    static func mergeSharedLogos(_ shared: LogoStore) -> LogoStore? {
        let url = logoURL
        return withEPGFileLock {
            let date = modificationDate(url)
            let saved = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(LogoStore.self, from: $0) } ?? LogoStore()
            logoFileDate = date
            var store = shared
            store.merge(saved)
            guard store != saved, let data = try? JSONEncoder().encode(store) else { return nil }
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
            logoFileDate = modificationDate(url)
            return store
        }
    }

    /// Show the saved logos plus what was received since the last write.
    func adoptSavedLogos(_ saved: LogoStore) {
        var merged = saved
        merged.merge(logosUnsaved)
        if merged != logos { logos = merged }
    }

    /// The logo of a service, decoded once per image.
    func logoImage(originalNetworkID: UInt16?, serviceID: UInt16) -> CGImage? {
        guard let image = logos.image(originalNetworkID: originalNetworkID, serviceID: serviceID) else { return nil }
        if let cached = logoImageCache[image.png] { return cached }
        guard let source = CGImageSourceCreateWithData(image.png as CFData, nil),
              let cg = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        logoImageCache[image.png] = cg
        return cg
    }

    var hasLogos: Bool { logos.logoCount > 0 }
}

/// A service's broadcaster logo, at 16:9 (the logo sizes differ, but all are shown at about 16:9).
/// Shows nothing, or an empty space of the same size with `reserveSpace`, when it is not known.
struct StationLogo: View {
    @Environment(AppModel.self) private var model
    let originalNetworkID: UInt16?
    let serviceID: UInt16
    var height: CGFloat = 16
    var reserveSpace = false

    var body: some View {
        if let image = model.logoImage(originalNetworkID: originalNetworkID, serviceID: serviceID) {
            Image(decorative: image, scale: 1)
                .resizable()
                .interpolation(.high)
                .frame(width: height * 16 / 9, height: height)
                .clipShape(RoundedRectangle(cornerRadius: height / 8))
                .accessibilityHidden(true)
        } else if reserveSpace && model.hasLogos {
            Color.clear.frame(width: height * 16 / 9, height: height)
        }
    }
}
