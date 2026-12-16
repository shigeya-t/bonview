import AppKit
import ChannelScan
import Foundation
import os
import TSCore

/// `BonView --update-epg`: grab the programme guide without showing anything, then quit.
///
/// Runs before SwiftUI (and NSApplication) start, so there is no window, Dock icon or decoding;
/// meant for launchd / cron. It walks the same BonDrivers as 番組表を取得 (the current profile,
/// then other profiles for the bands it lacks) on connections with channel lock 0, and merges
/// what it collects into the saved guide files.
enum SilentEPGUpdate {
    static let flag = "--update-epg"

    enum ExitCode: Int32 {
        case ok = 0
        case failed = 1
        case usage = 2
        /// BonView is open, or another update is running.
        case busy = 3
    }

    struct Options: Equatable {
        var profile: String?
        var dueOnly = false
        var quiet = false
        var help = false
    }

    struct UsageError: Error, Equatable {
        var message: String
    }

    static let usage = """
        使い方: BonView --update-epg [--profile <名前|UUID>] [--if-due] [--quiet]

        画面を表示せずに番組表を取得して保存し、終了します。
          --profile <名前|UUID>  取得の起点にする BonDriver (省略時は最後に使ったもの)
          --if-due               前回の取得から 6 時間以上たった BonDriver だけ取得する
          --quiet                進み具合を表示しない (エラーは表示します)

        終了コード: 0 成功、1 失敗、2 引数の誤り、3 BonView の起動中または別の更新の実行中
        """

    /// Nil when the arguments do not ask for an update (start the app normally).
    static func parse(_ args: [String]) -> Result<Options, UsageError>? {
        guard args.contains(flag) else { return nil }
        var o = Options()
        var it = args.makeIterator()
        while let a = it.next() {
            switch a {
            case flag: break
            case "--profile":
                guard let v = it.next(), !v.hasPrefix("--") else { return .failure(UsageError(message: "--profile に名前を指定してください")) }
                o.profile = v
            case "--if-due": o.dueOnly = true
            case "--quiet", "-q": o.quiet = true
            case "--help", "-h": o.help = true
            default: return .failure(UsageError(message: "不明な引数: \(a)"))
            }
        }
        return .success(o)
    }

    /// Runs the update and exits when the arguments ask for it; returns otherwise.
    static func runIfRequested(_ arguments: [String] = CommandLine.arguments) {
        guard let parsed = parse(Array(arguments.dropFirst())) else { return }
        switch parsed {
        case .failure(let e):
            printError("\(e.message)\n\n\(usage)")
            exit(ExitCode.usage.rawValue)
        case .success(let o) where o.help:
            print(usage)
            exit(ExitCode.ok.rawValue)
        case .success(let o):
            let (code, summary) = run(o)
            if let summary { LastRun(date: Date(), succeeded: code == .ok, message: summary).save() }
            UserDefaults.standard.synchronize()
            exit(code.rawValue)
        }
    }

    /// Outcome of the latest update, shown in the settings (local to this Mac, not synced).
    struct LastRun: Equatable {
        static let key = "epgUpdateLastRun"
        var date: Date
        var succeeded: Bool
        var message: String

        static func load() -> LastRun? {
            guard let d = UserDefaults.standard.dictionary(forKey: key), let date = d["date"] as? Date,
                  let ok = d["succeeded"] as? Bool, let message = d["message"] as? String else { return nil }
            return LastRun(date: date, succeeded: ok, message: message)
        }

        func save() {
            UserDefaults.standard.set(["date": date, "succeeded": succeeded, "message": message], forKey: Self.key)
        }
    }

    /// What a running update is doing, for the settings (the app may be opened meanwhile).
    /// A small JSON file next to the guide files, written by the update process and removed when
    /// it ends; ignored when that process is gone (e.g. killed).
    struct Progress: Codable, Equatable {
        var pid: Int32
        var started: Date
        /// The BonDriver being read, and its position among those this run visits.
        var profile: String
        var profileIndex: Int
        var profileCount: Int
        /// The channel being read (1-based; skipped channels are passed over) and how many.
        var channel: String?
        var channelIndex = 0
        var channelCount: Int

        static var url: URL {
            URL.applicationSupportDirectory.appendingPathComponent("BonView/EPG/.update-progress.json")
        }

        /// The progress of an update that is still running, if any.
        static func load() -> Progress? {
            guard let data = try? Data(contentsOf: url),
                  let p = try? JSONDecoder().decode(Progress.self, from: data),
                  // kill(0 or a negative pid) asks about process groups, which always answer.
                  p.pid > 0, kill(p.pid, 0) == 0,
                  // A pid can be reused after a crash; an update never runs this long.
                  (-60..<6 * 3600).contains(Date().timeIntervalSince(p.started)) else { return nil }
            return p
        }

        func save() {
            guard let data = try? JSONEncoder().encode(self) else { return }
            try? data.write(to: Self.url, options: .atomic)
        }

        static func clear() {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "BonView", category: "update-epg")

    /// The exit code and a one-line summary for `LastRun` (nil: not recorded).
    private static func run(_ o: Options) -> (ExitCode, String?) {
        // Also in the unified log (Console.app, `log stream --predicate 'category == "update-epg"'`).
        // There, what the user named (servers, often their address) and error texts (which may hold
        // an address) are private; fixed texts, counts and channel names (broadcast data) are public.
        func log(_ s: String) {
            logger.notice("\(s, privacy: .public)")
            if !o.quiet { printError(s) }
        }
        func log(profile: String, _ s: String) {
            logger.notice("\(profile, privacy: .private): \(s, privacy: .public)")
            if !o.quiet { printError("\(profile): \(s)") }
        }
        /// `logged`: false when the caller logged it already (with its private parts marked).
        func fail(_ code: ExitCode, _ message: String, logged: Bool = false) -> (ExitCode, String?) {
            if !logged { logger.error("\(message, privacy: .public)") }
            printError(message)
            return (code, message)
        }
        logger.notice("番組表の更新を開始します\(o.dueOnly ? " (6 時間以上たったものだけ)" : "", privacy: .public)")

        // The app keeps the guide in memory and saves it over the file, and its own grab would
        // compete for tuners: leave it to the running app.
        if let id = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: { $0.processIdentifier != getpid() }) {
            // Not recorded: the app is open and keeps the guide up to date itself.
            let message = "BonView が起動しているため番組表を更新しません (アプリの「番組表を取得」を使ってください)"
            logger.notice("\(message, privacy: .public)")
            printError(message)
            return (.busy, nil)
        }
        guard let lock = UpdateLock() else {
            logger.notice("別の番組表の更新を実行中です")
            printError("別の番組表の更新を実行中です")
            return (.busy, nil)
        }
        defer { lock.release() }

        let profiles = Preferences.loadProfiles()
        let base: ServerProfile?
        if let name = o.profile {
            base = profiles.first { $0.id.uuidString.caseInsensitiveCompare(name) == .orderedSame }
                ?? profiles.first { $0.name == name || $0.displayName == name }
        } else {
            base = profiles.first { $0.id == Preferences.currentProfileID } ?? profiles.first
        }
        guard let base else {
            if let name = o.profile {
                logger.error("BonDriver が見つかりません: \(name, privacy: .private)")
                return fail(.failed, "BonDriver「\(name)」が見つかりません", logged: true)
            }
            return fail(.failed, "BonDriver が登録されていません")
        }
        let jobs = AppModel.epgGrabJobs(for: base, channels: AppModel.epgChannels(profile: base.id),
                                        lastGrab: Preferences.epgLastGrab(for: base.id),
                                        profiles: profiles, dueOnly: o.dueOnly)
        guard !jobs.isEmpty else {
            if o.dueOnly {
                // Not recorded: the hourly check would hide the last actual update.
                log("更新が必要な番組表はありません")
                return (.ok, nil)
            }
            logger.error("\(base.displayName, privacy: .private): チャンネルスキャンを行ってください")
            return fail(.failed, "\(base.displayName): チャンネルスキャンを行ってください", logged: true)
        }

        // SIGINT / SIGTERM stop the grab; what was collected is still saved.
        let session = EPGGrabSession()
        let signalQueue = DispatchQueue(label: "bonview.update-epg.signals")
        let sources = [SIGINT, SIGTERM].map { sig in
            signal(sig, SIG_IGN)
            let s = DispatchSource.makeSignalSource(signal: sig, queue: signalQueue)
            s.setEventHandler { session.cancel() }
            s.resume()
            return s
        }
        defer { sources.forEach { $0.cancel() } }

        var failures: [String] = []
        var updated: [String] = []
        let started = Date()
        defer { Progress.clear() }
        for (n, job) in jobs.enumerated() {
            if session.isCancelled { break }
            log(profile: job.profile.displayName, "\(job.channels.count) チャンネル")
            var progress = Progress(pid: getpid(), started: started, profile: job.profile.displayName,
                                    profileIndex: n, profileCount: jobs.count, channelCount: job.channels.count)
            progress.save()
            var pending = EPGStore()
            var logos = LogoStore()
            func flush() {
                if !logos.isEmpty {
                    AppModel.mergeIntoLogoFile(logos)
                    logos = LogoStore()
                }
                guard !pending.isEmpty else { return }
                AppModel.mergeIntoEPGFile(pending, for: job.profile.id)
                pending = EPGStore()
            }
            let r = AppModel.runEPGGrab(job, session: session) { ev in
                switch ev {
                case .started(let ch, let i, let total):
                    let name = ch.services.first?.displayName ?? ch.channelName
                    log("  [\(i + 1)/\(total)] \(name)")
                    progress.channel = name
                    progress.channelIndex = i + 1
                    progress.save()
                case .locked(let ch):
                    log("  \(ch.channelName): 空きチューナーがないため選局できませんでした")
                case .updates(let u):
                    pending.merge(u)
                case .logos(let l):
                    logos.merge(l)
                case .finished(let ch, let complete):
                    // Save per channel, so a grab stopped halfway keeps what it read.
                    flush()
                    let name = ch.services.first?.displayName ?? ch.channelName
                    log("    \(name): \(complete ? "取得しました" : "途中まで取得しました (新しいデータが届かないか、時間切れ)")")
                case .skipped(let ch):
                    log("    \(ch.services.first?.displayName ?? ch.channelName): 取得済みのため省略")
                }
            }
            flush()
            if r.failure == nil, !r.cancelled, !r.allLocked {
                Preferences.setEPGLastGrab(Date(), for: job.profile.id)
                updated.append(job.profile.displayName)
                log(profile: job.profile.displayName, "完了")
            } else if !r.cancelled {
                let message = "\(job.profile.displayName): \(r.failure ?? "空きチューナーがないため、チャンネルを切り替えられませんでした")"
                failures.append(message)
                if let f = r.failure {
                    logger.error("\(job.profile.displayName, privacy: .private): \(f, privacy: .private)")
                } else {
                    logger.error("\(job.profile.displayName, privacy: .private): 空きチューナーがないため、チャンネルを切り替えられませんでした")
                }
                printError(message)
            }
        }
        // Wait for the guide files to be written, then share them with the other devices.
        AppModel.epgFileQueue.sync {}
        if !updated.isEmpty { AppModel.epgFileQueue.sync { CloudGuide.exportFiles() } }
        if session.isCancelled {
            return fail(.failed, "番組表の取得を中止しました")
        }
        let done = updated.isEmpty ? [] : ["\(updated.joined(separator: "、")) の番組表を更新しました"]
        let summary = (done + failures).joined(separator: "\n")
        logger.notice("終了: 更新 \(updated.count, privacy: .public) 件、失敗 \(failures.count, privacy: .public) 件: \(summary, privacy: .private)")
        return (failures.isEmpty ? .ok : .failed, summary)
    }

    private static func printError(_ s: String) {
        FileHandle.standardError.write(Data((s + "\n").utf8))
    }

    /// Exclusive lock so two updates (e.g. launchd and a manual run) don't share the tuners.
    private final class UpdateLock {
        private let fd: Int32

        init?() {
            let dir = URL.applicationSupportDirectory.appendingPathComponent("BonView/EPG")
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            fd = open(dir.appendingPathComponent(".update.lock").path, O_CREAT | O_RDWR, 0o644)
            guard fd >= 0 else { return nil }
            guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
                close(fd)
                return nil
            }
        }

        func release() {
            flock(fd, LOCK_UN)
            close(fd)
        }
    }
}
