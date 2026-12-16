import DeviceShare
import Foundation
import os
import TSCore

/// Shares the programme guide files and broadcaster logos between the user's devices through
/// iCloud Drive (the app's ubiquity container; key-value storage is far too small for them).
///
/// Each device exports its own files (`EPG/<profile>.json`, `Logos.json`, compressed) to its own
/// folder in the container (`DeviceFolders`) when they changed, at most hourly and after a guide
/// grab, and imports the other devices' copies: guide data with `EPGStore.mergeShared` (per
/// service, the schedule that reaches further ahead wins), logos only where this device has none.
/// Merging what came back from another device changes nothing, so devices settle. Each device
/// also shares when it last grabbed each profile's guide (`LastGrab.json`), so a device whose guide
/// comes from another one does not show its own, older grab time (`epgSharedLastGrab`).
///
/// On when iCloud settings sync is on and `iCloudShareGuide` (local, default on) is not off; works
/// only in builds signed with the iCloud Drive container entitlement (`iCloud.<bundle id>`, the
/// first and only container: scripts/bundle.sh, iOS/BonView/BonView.entitlements).
enum CloudGuide {
    /// Local-only switch (設定 → 番組表と局ロゴも共有).
    static let enabledKey = "iCloudShareGuide"
    static let exportInterval: TimeInterval = 3600
    static let importInterval: TimeInterval = 600
    /// Folders of devices that wrote nothing for this long are removed.
    static let deviceExpiry: TimeInterval = 60 * 86400

    static let log = Logger(subsystem: "io.github.shigeya-t.BonView", category: "icloud-guide")

    static var isEnabled: Bool {
        CloudSettings.isEnabled && (UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true)
    }

    /// This installation's folder name in the container (local, never synced).
    static var deviceID: String {
        if let id = UserDefaults.standard.string(forKey: "iCloudDeviceID") { return id }
        let id = UUID().uuidString
        UserDefaults.standard.set(id, forKey: "iCloudDeviceID")
        return id
    }

    // MARK: State (`AppModel.epgFileQueue` only)

    private static var folders: DeviceFolders?
    private static var lookedUp = false
    /// Modification date of each other device's file when it was last imported, by path.
    private static var importedDates: [String: Date] = [:]
    private static var removedOldDevices = false

    /// The container, looked up once (blocks the first time; nil without the entitlement or iCloud).
    static func sharedFolders() -> DeviceFolders? {
        if !lookedUp {
            lookedUp = true
            if let root = FileManager.default.url(forUbiquityContainerIdentifier: nil) {
                folders = DeviceFolders(root: root, deviceID: deviceID)
            } else {
                log.info("no iCloud container (not signed in, iCloud Drive off, or a build without the entitlement)")
            }
        }
        return folders
    }

    /// Local key: shared name → modification date of the local file when it was exported.
    private static let exportedKey = "iCloudExportedFiles"

    /// Name of the shared file with this device's last grab time per profile (`[uuid: Date]`).
    static let lastGrabName = "LastGrab.json"
    /// Local key: the last-grab times last exported.
    private static let exportedLastGrabKey = "iCloudExportedLastGrab"

    /// Copy this device's guide and logo files to iCloud where they changed since the last export
    /// (`AppModel.epgFileQueue` or `--update-epg`).
    static func exportFiles() {
        guard isEnabled, let folders = sharedFolders() else { return }
        let defaults = UserDefaults.standard
        var exported = defaults.dictionary(forKey: exportedKey) as? [String: Date] ?? [:]
        var files: [(name: String, url: URL)] = [("Logos.json", AppModel.logoURL)]
        let deleted = Preferences.deletedProfileIDs
        for p in Preferences.loadProfiles() where !deleted.contains(p.id) {
            files.append(("EPG/\(p.id.uuidString).json", Preferences.epgURL(for: p.id)))
        }
        for f in files {
            guard let date = AppModel.modificationDate(f.url) else {
                if exported[f.name] != nil {
                    folders.remove(f.name)
                    exported[f.name] = nil
                }
                continue
            }
            guard exported[f.name] != date,
                  let data = AppModel.withEPGFileLock({ try? Data(contentsOf: f.url) }) else { continue }
            do {
                try folders.write(data, as: f.name)
                exported[f.name] = date
                log.info("exported \(f.name, privacy: .public) (\(data.count) bytes)")
            } catch {
                // The error text may hold a path in the user's home folder.
                log.error("export of \(f.name, privacy: .public) failed: \(error.localizedDescription, privacy: .private)")
            }
        }
        // Servers removed on this device: their copies go too.
        let names = Set(files.map(\.name))
        for name in exported.keys where !names.contains(name) {
            folders.remove(name)
            exported[name] = nil
        }
        defaults.set(exported, forKey: exportedKey)
        exportLastGrab(to: folders)
    }

    private static func exportLastGrab(to folders: DeviceFolders) {
        let defaults = UserDefaults.standard
        let deleted = Preferences.deletedProfileIDs
        var grabs: [String: Date] = [:]
        for p in Preferences.loadProfiles() where !deleted.contains(p.id) {
            if let d = Preferences.epgLastGrab(for: p.id) { grabs[p.id.uuidString] = d }
        }
        let previous = defaults.dictionary(forKey: exportedLastGrabKey) as? [String: Date]
        guard grabs != previous else { return }
        do {
            if grabs.isEmpty {
                folders.remove(lastGrabName)
            } else {
                try folders.write(try JSONEncoder().encode(grabs), as: lastGrabName)
            }
            defaults.set(grabs, forKey: exportedLastGrabKey)
        } catch {
            log.error("export of \(lastGrabName, privacy: .public) failed: \(error.localizedDescription, privacy: .private)")
        }
    }

    /// Record another device's last grab times (`LastGrab.json`) where they are newer than what
    /// is known. Returns the profiles whose shared time changed.
    static func importLastGrab(_ data: Data, known: Set<UUID>) -> [UUID: Date] {
        guard let grabs = try? JSONDecoder().decode([String: Date].self, from: data) else { return [:] }
        var changed: [UUID: Date] = [:]
        for (key, date) in grabs {
            guard let id = UUID(uuidString: key), known.contains(id),
                  Preferences.epgSharedLastGrab(for: id).map({ date > $0 }) ?? true else { continue }
            Preferences.setEPGSharedLastGrab(date, for: id)
            changed[id] = date
        }
        return changed
    }

    /// The other devices' files that changed since they were last imported (`AppModel.epgFileQueue`).
    static func changedFiles() -> [DeviceFolders.Entry] {
        guard let folders = sharedFolders() else { return [] }
        if !removedOldDevices {
            removedOldDevices = true
            folders.removeDevices(notUpdatedSince: Date().addingTimeInterval(-deviceExpiry))
        }
        return folders.otherDevicesFiles().filter { importedDates[$0.url.path] != $0.modified }
    }

    static func didImport(_ entry: DeviceFolders.Entry) {
        importedDates[entry.url.path] = entry.modified
    }

    /// The profile a shared guide file belongs to (`EPG/<uuid>.json`).
    static func profileID(ofGuide name: String) -> UUID? {
        guard name.hasPrefix("EPG/"), name.hasSuffix(".json") else { return nil }
        return UUID(uuidString: String(name.dropFirst(4).dropLast(5)))
    }
}

extension AppModel {
    /// Called every second from `epgTick`.
    func cloudTick() {
        let enabled = CloudGuide.isEnabled
        defer { cloudWasEnabled = enabled }
        guard enabled else {
            stopCloudQuery()
            return
        }
        if !cloudWasEnabled {
            // Just turned on (or launched): import now, export soon.
            cloudLastImport = .distantPast
            startCloudQuery()
        }
        if Date().timeIntervalSince(cloudLastImport) >= CloudGuide.importInterval { importSharedFiles() }
        if Date().timeIntervalSince(cloudLastExport) >= CloudGuide.exportInterval { exportSharedFiles() }
    }

    /// Watch the container so files another device wrote are imported (and downloaded) soon after
    /// iCloud delivers them, not only on the periodic check.
    private func startCloudQuery() {
        guard cloudQuery == nil else { return }
        let q = NSMetadataQuery()
        q.searchScopes = [NSMetadataQueryUbiquitousDataScope]
        q.predicate = NSPredicate(format: "%K LIKE %@", NSMetadataItemFSNameKey, "*.lzfse")
        cloudQueryObservers = [Notification.Name.NSMetadataQueryDidFinishGathering, .NSMetadataQueryDidUpdate].map { name in
            NotificationCenter.default.addObserver(forName: name, object: q, queue: .main) { [weak self] _ in
                // Several updates arrive together: import once, a little later.
                guard let self else { return }
                let soon = Date().addingTimeInterval(15 - CloudGuide.importInterval)
                if self.cloudLastImport < soon { return }
                self.cloudLastImport = soon
            }
        }
        if q.start() { cloudQuery = q } else { stopCloudQuery() }
    }

    private func stopCloudQuery() {
        cloudQuery?.stop()
        cloudQuery = nil
        for o in cloudQueryObservers { NotificationCenter.default.removeObserver(o) }
        cloudQueryObservers = []
    }

    func exportSharedFiles() {
        guard CloudGuide.isEnabled else { return }
        cloudLastExport = Date()
        Self.epgFileQueue.async { CloudGuide.exportFiles() }
    }

    /// Merge the other devices' guide and logo files into the saved files, and into what is shown.
    func importSharedFiles() {
        cloudLastImport = Date()
        let known = Set(profiles.map(\.id))
        let current = epgProfileID
        let token = epgLoadToken
        Self.epgFileQueue.async { [weak self] in
            for entry in CloudGuide.changedFiles() {
                CloudGuide.didImport(entry)
                guard let data = DeviceFolders.read(entry.url) else { continue }
                let decoder = JSONDecoder()
                if entry.name == "Logos.json" {
                    guard let shared = try? decoder.decode(LogoStore.self, from: data),
                          let saved = Self.mergeSharedLogos(shared) else { continue }
                    CloudGuide.log.info("imported logos from \(entry.device, privacy: .public)")
                    DispatchQueue.main.async { self?.adoptSavedLogos(saved) }
                } else if entry.name == CloudGuide.lastGrabName {
                    let changed = CloudGuide.importLastGrab(data, known: known)
                    if let current, let date = changed[current] {
                        DispatchQueue.main.async {
                            guard let self, self.epgProfileID == current else { return }
                            self.epgSharedLastGrab = date
                        }
                    }
                } else if let id = CloudGuide.profileID(ofGuide: entry.name), known.contains(id) {
                    // A copy from a different text decoder version is left for that device to update.
                    guard let shared = try? decoder.decode(EPGStore.self, from: data),
                          let saved = Self.mergeSharedEPG(shared, for: id) else { continue }
                    CloudGuide.log.info("imported \(entry.name, privacy: .public) from \(entry.device, privacy: .public)")
                    if id == current { DispatchQueue.main.async { self?.adoptSavedEPG(saved, token: token) } }
                }
            }
        }
    }
}
