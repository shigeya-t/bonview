# AGENTS.md

Guidance for AI coding agents (and humans) working on this repository.

## What this is

BonView is a native macOS viewer for Japanese digital TV (ISDB-T/S). It connects over the LAN to a
BonDriver server running on Windows/Linux — **BonDriverProxy(Ex)** (BdpPacket protocol, port 1192) or
**BonDriverTunnel** (xtne6f, port 1193) — and demuxes/decodes/presents the MPEG-2 TS locally.

Scope decisions (keep them unless the maintainer says otherwise):

- **Client only.** No BonDriver server and no local tuner drivers on macOS.
- **No descrambling (ARIB STD-B25) on the Mac.** The server does it. Only the HaijinW BonDriverProxyEx
  "please descramble" request bit is sent.
- Decoding is **FFmpeg + VideoToolbox**: a minimal LGPL FFmpeg built by `scripts/build_ffmpeg.sh` and
  bundled as dylibs in `BonView.app/Contents/Frameworks`. Don't enable GPL/nonfree parts.
- User-facing strings are **Japanese**. Code comments and identifiers are **English**.
- Don't use the name "TVTest" in the product, UI or identifiers.

## Commands

```bash
scripts/build_ffmpeg.sh        # bundled LGPL FFmpeg → build/ffmpeg (once; bundle.sh runs it too)
swift build                    # all targets (FFmpeg from build/ffmpeg; override with FFMPEG_PREFIX)
swift test                     # unit + integration tests; decode/scan tests need the ffmpeg CLI (FFMPEG_CLI=…)
scripts/bundle.sh              # build/BonView.app (release, ad-hoc signed, FFmpeg in Contents/Frameworks)
scripts/package_release.sh     # build/release/: app zip + FFmpeg source tarball + notes (attach all to the release)
                               # Developer ID: keychain cert, or DEVELOPMENT_TEAM=… (Xcode cloud signing via a
                               # synthesized .xcarchive + -exportArchive); notarizes with NOTARY_PROFILE=…; else ad-hoc
scripts/build_ios.sh           # iOS app: FFmpeg XCFrameworks (build_ffmpeg_ios.sh) → XcodeGen → Simulator build
                               # GENERATE_ONLY=1 stops after iOS/BonView-iOS.xcodeproj; DESTINATION=device for iphoneos
swift scripts/make_icon.swift  # regenerate macOS/Resources/AppIcon.icns, Resources/AppIcon.png and the iOS app icon
scripts/mock_bdp_server.py --port 1192 --tunnel-port 1193 --origin PT-T a.ts b.ts   # fake server
swift run bdpcat -a 127.0.0.1 -d X --list | --scan | --space 0 --channel 0 -t 5 --info
swift run BonView --update-epg # silent programme guide update: no UI, grab, save, exit (--profile, --if-due, --quiet)
swift run bonview-mcp          # programme guide MCP server (stdio JSON-RPC); bundled as Contents/MacOS/bonview-mcp
```

With `FFMPEG_PREFIX` pointing at Homebrew, "ld: warning … built for newer macOS" linker warnings are expected.
When bumping FFmpeg, update `FFMPEG_VERSION`/`FFMPEG_SHA256` in `build_ffmpeg.sh` and the README
(`build_ffmpeg_ios.sh` reads them from there).

## Layout

| Path | Notes |
|---|---|
| `Sources/BonDriver` | `BonDriver` protocol (IBonDriver1–3 in Swift, push-style `tsHandler`). `ProxyClient` + `ProxyProtocol` (BdpPacket: 8-byte header, big-endian body length, UTF-16LE wide strings; header byte 2 bit0 = B25 request). `TunnelClient` (little-endian 16-byte commands, `Crea`/`Conn` handshake, `GTsS` polling, reconnect with same sequence number). `Socket.swift` is a small blocking BSD-socket wrapper. |
| `Sources/TSCore` | Packet splitter with resync, section assembler + CRC32, PAT/PMT/SDT/EIT p/f/TOT, PES, ARIB STD-B24 8-unit strings, `EPG.swift` (`EPGStore`: events per service, overlapping events replaced, extended items merged; `EITScheduleProgress`; thread-safe `EPGCollector` that skips sections already seen with the same CRC and also collects logos), `Logo.swift` (局ロゴ: SDT logo_transmission_descriptor → `LogoReference`, CDT (PID 0x29) → `CDTLogo`, `LogoPNG` adds the ARIB common fixed CLUT as PLTE/tRNS, `LogoStore`) and `LogoCarousel.swift` (BS/CS logos: DSM-CC carousel of the engineering service, PMT ES with component_tag 0x79 BS / 0x7A CS → DII / DDB → `LOGO-0n` / `CS_LOGO-0n` modules; it only flows during download periods, so `LogoCarouselAssembler` keeps partial modules across retunes and `EPGGrabber` stays on a channel while a burst is arriving; 78-byte placeholder images are skipped), captions (`Caption.swift`: data group/unit parsing, `CaptionScreen` layout engine → `CaptionFrame` glyphs in plane dots, CLUT, DRCS; vertical writing / flashing / TIME not modelled), `TSDemuxer`. Not thread-safe: drive from one queue. |
| `Sources/CFFmpeg` | C wrapper (`tvffmpeg.h`) so Swift never touches FFmpeg structs. On iOS it links the `build/ffmpeg-ios/lib*.xcframework` binary targets, which `Package.swift` declares only when they exist. Parser → decoder → (bwdif for MPEG-2) → NV12 `CVPixelBuffer`; audio → swresample float stereo. The FFmpeg dylibs are **weak-linked** (`-weak-l…` in `Package.swift`); `tv_ffmpeg_missing_libraries()` / `FFmpegAvailability` report missing ones and `macOS/BonView/FFmpegMissingAlert` shows install steps and quits at launch. Never call into `tvffmpeg.h` before that check. |
| `Sources/MediaCore` | `TSPlayer` (serial queue pipeline, PTS unwrapping, status), `AVPresenter` (`AVSampleBufferRenderSynchronizer`, anchors on first audio PTS − 0.4 s, re-anchors on underrun / > 2.5 s buffered; `currentFrame()` via `FrameHistory` for screenshots), `FrameSnapshot` (pixel buffer → display-size `CGImage`, PNG/JPEG). The app composites captions with `ImageRenderer` in `macOS/BonView/Screenshot.swift`. |
| `Sources/ChannelScan` | `EPGGrabber`: walks scanned channels on its own `BonDriver`, feeding an `EPGCollector`, moving on when every visible service's basic schedule is complete (`EITScheduleProgress`: all segments of tables 0x50–0x57 / 0x60–0x67 up to last_table_id, except those of the first table before the current 3-hour segment by the stream's TOT/TDT time: BS/CS don't send them), on stall (20 s without a new section) or after 180 s; channels whose services are already complete are skipped (BS/CS carry the network's schedule on every TS). `ChannelScanner`: tunes each channel, waits for PAT + SDT names + NIT (or gives up after ~1.5 s without PAT and without signal). `ScannedChannel.threeDigitNumber` (remote key × 10 + (SID & 7) + 1; BS/CS: SID) and `duplicateNameServiceIDs` (sub-channels auto-hidden on first scan). |
| `macOS/BonView` | macOS SwiftUI app (SwiftPM target `BonView`; `macOS/Resources` holds its `Info.plist` — version and build number —, `AppIcon.icns` and `Credits.html`). `Shared` inside it is a symlink to `/Shared`. Shared code: `ProgramGuide.swift` (background EPG grab on a second connection with `channelLock = 0`, then on other profiles' BonDrivers for bands the current one lacks (`EPGGrabPlan.otherBands`, `ScannedChannel.band`; their data is merged into their own EPG files), passive `EPGCollector` on the viewing stream, tuner-sharing guard, JSON persistence) and `ProgramGuideView` (番組表 window, broadcast day 04:00–28:00 JST). `AppModel` (@Observable, main-thread state; all BonDriver calls on `driverQueue`), `ServerProfile`/`Preferences` (UserDefaults), views. `SilentEPGUpdate` (`--update-epg`): checked in `BonViewMain` before SwiftUI/NSApplication start (no window, no Dock icon, no FFmpeg); reuses `AppModel.epgGrabJobs` / `runEPGGrab` / `mergeIntoEPGFile`, refuses while the app is running (tuner contention) and takes `EPG/.update.lock`. Guide files are shared between processes: every read-merge-write holds `EPG/.write.lock` (`withEPGFileLock`); the app remembers each file's mtime (`epgFileDates`), and when another process wrote it, `saveEPG` merges only `epgUnsaved` (updates since the last save) into the file instead of replacing it, and `epgTick` reloads it once a minute. `EPGUpdateAgent` registers `Contents/Library/LaunchAgents/<bundle id>.update-epg.plist` (written by `bundle.sh`: `--update-epg --if-due --quiet`, RunAtLoad, hourly) with `SMAppService` from the settings toggle; each recorded run is stored in `epgUpdateLastRun` (local, not synced; runs skipped because the app is open or nothing is due are not recorded) and shown in the settings. While it runs, `SilentEPGUpdate.Progress` (`EPG/.update-progress.json`: pid, BonDriver, channel i/n; removed at exit, ignored when the pid is gone) lets the settings show progress (polled every 2 s), and each step goes to the unified log (category `update-epg`). |
| `Shared/` | App code shared by the macOS and iOS apps: `AppModel` (window sizing / full screen / screenshot folder are `#if os(macOS)`), `ServerProfile`/`Preferences`, `ProgramGuide(View)`, `CaptionPlaneView`, `CaptionOverlay`, `EventFormat`, `InfoPanel`, `ProfileEditor`, `TSFileSource`, `StationLogo` (logo collection from the viewing stream and grabs, `Logos.json` shared with `--update-epg`, `StationLogo` view). Keep AppKit out of these files (or behind `#if os(macOS)`). |
| `iOS/` | iOS / iPadOS app. `project.yml` (XcodeGen; target `BonViewiOS`, product BonView, iOS 17, arm64 only) compiles `iOS/BonView/*` + `Shared/` against the package products. `PlayerScreen` (portrait: picture + `ControlBar` + `PanelView`; iPhone landscape: full screen with auto-hiding controls; iPad landscape: side panel), `SettingsScreen`, `ChannelScanScreen`. Keeps playing audio in the background (`UIBackgroundModes` audio, video decoding paused via `TSPlayer.setVideoEnabled`; `NowPlaying` handles the audio session, Control Center info and remote commands — pause disconnects, next/previous track change channel); with that setting off it disconnects and reconnects on return. `PictureInPicture` puts the display layer in a PiP window (live UI, starts automatically on leaving the app while playing; captions are SwiftUI overlays and are not shown there; the iPhone Simulator reports PiP unsupported, use the iPad one). `Ads` (iOS only, AdMob): Google Mobile Ads + UMP via SwiftPM in `project.yml`; each launch runs the UMP consent update/form, then App Tracking Transparency, then starts the SDK; `AdBanner` (inline adaptive, as in Langria: the ad picks its height, usually 50 pt, capped at 90 pt; the anchored adaptive sizes stretched it to about 60 pt, the large one to about 125 pt) sits at the bottom of the portrait layout and of the iPad side panel, never in full screen, and takes no space until an ad has arrived; Settings shows 広告のプライバシー設定 when UMP requires it. IDs come from `iOS/AdMob.xcconfig` (Google's test IDs) or the git-ignored `iOS/AdMob.local.xcconfig`; Debug builds always use the test banner unit. The macOS app has no ads. The generated `.xcodeproj` is not checked in. |
| `Sources/SettingsSync` | `SettingsSync`: mirrors selected keys between UserDefaults and `NSUbiquitousKeyValueStore` (first-run / account-change merge where iCloud wins except keys with a merge function; local writes mirrored only when different; remote changes and removals applied). Store-agnostic (`KeyValueStore`), tested with in-memory stores. The app side is `Shared/CloudSettings.swift` (which keys, server-list union, notification handling) and `AppModel.applyCloudChanges`. |
| `Sources/DeviceShare` | `DeviceFolders`: files shared through an iCloud Drive folder (the ubiquity container), one subfolder per device (`Devices/<device ID>/`, LZFSE-compressed, `NSFileCoordinator`), so devices never write the same file; asks iCloud to download other devices' files that are not local yet; removes devices silent for 60 days. Tested with a temp directory. The app side is `Shared/CloudGuide.swift`: exports `EPG/<profile>.json` and `Logos.json` when changed (hourly, after a grab, at quit / going to the background on iOS; `--update-epg` after updating), imports others' copies every 10 min or when an `NSMetadataQuery` sees changes — guide data with `EPGStore.mergeShared` (per service, the schedule reaching further ahead wins), logos only where missing — so merging what came back settles. Each device also shares its own `epgLastGrab` times as `LastGrab.json`, imported into `epgSharedLastGrab.<uuid>`. On with iCloud settings sync and `iCloudShareGuide`. |
| `Sources/AppUpdate` | macOS app updates. `UpdateManifest` (`BonView-update.json`, attached to each release by `package_release.sh` and read from `releases/latest/download/`; compared by build number = `CFBundleVersion`), `UpdateCheck` (manifest + release notes from the GitHub API), `CodeSignature` (the running app's Developer ID team; an update must be signed with the same team's Developer ID, have the same bundle ID and be notarized), `UpdateInstaller` (download with progress, SHA-256, `ditto -x` into an item-replacement folder on the app's volume, then at quit an atomic `renamex_np(RENAME_SWAP)` of the bundles, done by the app itself so App Management sees a same-team self-update, and a detached `/bin/sh` that waits for the pid and `open`s the new app). The app side is `macOS/BonView/AppUpdater.swift` (daily check 20 s after launch / hourly timer, update window, settings tab アップデート, menu アップデートを確認…). Builds that are not Developer ID signed never check automatically and can't install. |
| `Sources/bdpcat` | CLI client. |
| `Sources/GuideMCP`, `Sources/bonview-mcp` | Read-only MCP server (stdio, line-delimited JSON-RPC, tools only; no SDK dependency) over what the app saved. `GuideLibrary` reads the app's UserDefaults domain (`profiles` — names only, never addresses —, `currentProfile`, `scan.`/`channelOrder.`/`hiddenChannels.<uuid>`, `epgLastGrab.<uuid>`; inside the bundle that domain is `.standard`) and the EPG JSON files (re-read when their mtime changes). `GuideTools`: `list_servers`, `list_channels`, `whats_on`, `get_schedule` (broadcast day 04:00–28:00 JST), `search_programs` (NFKC/case-insensitive AND), `get_program`; times are ISO 8601 JST. `bundle.sh` signs it separately, without the app's entitlements. If persisted keys or the EPG file format change, update it too. |
| `Tests/*` | Swift Testing. `MockProxyServer`/`MockTunnelServer` speak the real protocols in-process; `DecodeTests`/`ChannelScanTests` generate TS with the ffmpeg CLI and skip when it is missing. |
| `scripts/` | `bundle.sh` (writes the `--update-epg` launch agent plist; ad-hoc signs unless `SIGN_IDENTITY` is set, then hardened runtime + timestamp, no entitlements; copies the `@rpath` FFmpeg dylibs into Contents/Frameworks, drops the build-tree rpath, writes `Contents/Resources/Credits.html` (About panel) from `macOS/Resources/Credits.html` and copies `LICENSE` + `Resources/Licenses/` into `Contents/Resources/Licenses`), `build_ffmpeg.sh`, `package_release.sh` (LGPL: the FFmpeg source ships with every binary release; also writes the update manifest `BonView-update.json` for Developer ID builds — attach it to every release, also when refreshing one in place), `make_icon.swift`, `mock_bdp_server.py`, `make_demo_ts.py` (test-pattern TS with ARIB SDT/EIT/TOT, used for README screenshots). |
| `docs/privacy.md`, `docs/support.md`, `docs/testflight-review.md`, `docs/app-store-review.md` | Privacy policy and support page (both linked from App Store Connect), the TestFlight Beta App Review checklist / review notes, and the App Store submission notes (product page text, age rating, content rights, how the screenshots are taken: demo streams + `mock_bdp_server.py`, Debug-only launch argument `-BonViewScreenshots YES` hides the consent / ATT prompts and the test banner). If the app starts sending data anywhere or uses another required-reason API, update them and `iOS/BonView/PrivacyInfo.xcprivacy`. |
| `docs/images/` | README screenshots. Only use generated demo streams — never real broadcast footage. |

## Things that have bitten us

- **Swift exclusivity:** `self.scan?.x = self.scan?.y` on an `@Observable` property aborts at runtime.
  Copy to a local, mutate, assign back.
- **The EPG grab uses a second server connection.** With one tuner (or equal channel-lock priorities)
  BonDriverProxyEx may move the viewer's tuner; `checkTunerSharing` cancels the grab and retunes when the
  viewing stream's EIT p/f TSID turns into the channel being grabbed.
- **Copy-on-write in assembler dictionaries:** `var asm = dict[pid]; asm.push(…); dict[pid] = asm` keeps two
  references to the buffer, so every append copies the whole PES/section. Use `dict.removeValue(forKey:)`, mutate,
  and put it back (`TSDemuxer`, `EPGCollector`).
- **Captions and TS are untrusted input.** Caption CSI parameters are clamped to the plane, cells are at least
  one dot and RPC 0 is bounded by the line width; `PESAssembler` drops PES over `maxSize`.
- **`tsHandler` is read on the driver's receive thread.** Don't reassign it while streaming; `AppModel`
  routes through `TSRouter` (lock-protected) to switch between player and scanner.
- **AAC PES contain several frames; only the first gets a PTS.** `tvffmpeg.c` continues the timeline
  for frames without PTS (`nextAudioPts`). Dropping them causes choppy audio.
- **Error counters start after the first PAT** following a reset, so retune garbage isn't counted.
  The "scrambled" banner uses the selected service's PIDs over the last second only.
- **Captions are timed against `AVPresenter.clockSeconds`**, checked after every input chunk in `TSPlayer`;
  nothing is shown while the presenter is not anchored. Caption statements start with the caption G-set
  defaults (G3 = macro), not the SI defaults, and re-initialise the writing format (SWF from the
  management data) while keeping glyphs until CS. Colours resolve against the palette at designation time.
  Superimpose (component_tag 0x38–0x3F) uses a second `CaptionDecoder` and is drawn regardless of the caption toggle.
  `Shared/CaptionPlaneView` renders frames (Canvas); `scripts/make_demo_ts.py --captions` exercises it.
- **Persisted settings** use UserDefaults keys `profiles`, `currentProfile`, `lastChannel.<uuid>`,
  `lastServices.<uuid>` (dictionary "<space>-<ch>" → SID; older `lastService.<uuid>.<space>-<ch>` keys are still read), `scan.<uuid>`, `showCaptions`, `captionStyle`, `screenshotFolder` / `screenshotFormat` / `screenshotIncludesCaptions`, `channelOrder.<uuid>` / `hiddenChannels.<uuid>` / `knownChannels.<uuid>`
  (entry IDs `<space>-<ch>-<sid>`; ordering logic in `ChannelListOrder`), `epgAutoGrab`, `backgroundPlayback` (iOS), `iCloudSync` / `iCloudSyncInitialized` / `deletedProfiles` (local only; servers deleted here, left out of iCloud merges), `iCloudShareGuide` / `iCloudDeviceID` / `iCloudExportedFiles` / `iCloudExportedLastGrab` (local: guide and logo sharing through iCloud Drive), `epgLastGrab.<uuid>`, `epgSharedLastGrab.<uuid>` (local: newest last grab another device shared; the guide's 最終取得 and the MCP `last_full_grab` show the newer of the two), `epgUpdateLastRun` (macOS, local: last `--update-epg` result), `deinterlaceMode` (`DeinterlaceMode` raw value; falls back to the older `deinterlace` bool), `autoCheckForUpdates` / `updateLastCheck` / `updateSkippedBuild` (macOS, local; `updateManifestURL` overrides Info.plist's `BonViewUpdateManifestURL` for testing).
  Broadcaster logos: `~/Library/Application Support/BonView/Logos.json` (`LogoStore`, all profiles; read-merge-write under `EPG/.write.lock`).
  Programme guide data is not in UserDefaults: `~/Library/Application Support/BonView/EPG/<uuid>.json` (`EPGStore` Codable, tagged with `ARIBString.decoderRevision`; bump it when decoded text changes so stale files are dropped and re-grabbed). `ProxyConfig`/`ServerProfile` decode old data with
  `decodeIfPresent` defaults — keep that when adding fields.
- **iCloud settings sync:** write synced settings with `Preferences.set` (never `UserDefaults.standard.set`
  directly) so they reach iCloud; the synced key list is `CloudSettings.isSynced`. Keep values small (KVS:
  1 MB total, 1024 keys) — guide data never goes there (it is shared through the iCloud Drive container,
  `CloudGuide`). The entitlements (key-value store, container `iCloud.<bundle id>`) are only added when a team
  is known (`ICLOUD_TEAM` in bundle.sh, the iOS `.entitlements`): an ad-hoc Mac build with them would not launch.
- **Anything that changes `AppModel.epg` or `broadcastTime` re-renders the whole 番組表 grid and channel list**
  (Japanese line breaking is expensive). Guide data goes through `queueEPG` / `publishEPG` (merged at most every
  10 s); views that only need the minute use `programClock`, not `broadcastTime`.
- Wire-format details are documented at the top of `ProxyProtocol.swift` and `TunnelClient.swift`;
  update those comments together with the code.

## Conventions

- Version bumps: `CFBundleShortVersionString` / `CFBundleVersion` in `macOS/Resources/Info.plist` and
  `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` in `iOS/project.yml` (keep them equal).

- Swift 6 toolchain, `swiftLanguageModes: [.v5]`, macOS 14 deployment target.
- Prefer small, focused changes; add/adjust tests next to the code you change (protocol changes →
  mock server tests; TS/PSI → `TSCoreTests`; decode/timing → `DecodeTests`).
- Run `swift test` before handing work back; for UI changes also run `scripts/bundle.sh` and try the
  app against `mock_bdp_server.py`. Changes under `Shared/` must also build for iOS
  (`scripts/build_ios.sh`); the iOS Simulator reaches the mock server at 127.0.0.1.

## Privacy / repository hygiene

- Never commit real AdMob IDs (they go in the git-ignored `iOS/AdMob.local.xcconfig`).
- Never commit real server addresses, MAC addresses, `.ini`/`.conf` files, recorded `.ts` files, crash
  reports or personal paths. Use documentation addresses (`192.168.0.x`, `127.0.0.1`) and placeholders.
- `.gitignore` already excludes these; check `git status` before committing.
- New third-party code or data in the binary → add its notice to `Resources/Licenses/` and `macOS/Resources/Credits.html` (the iOS licence screen is `iOS/BonView/SettingsScreen.swift`).
