# AGENTS.md

Guidance for AI coding agents (and humans) working on this repository.

## What this is

BonView is a native viewer for Japanese digital TV (ISDB-T/S) on macOS, iOS / iPadOS and Android (phones, tablets,
Android TV). It connects over the LAN to a BonDriver server running on Windows/Linux — **BonDriverProxy(Ex)**
(BdpPacket protocol, port 1192) or **BonDriverTunnel** (xtne6f, port 1193) — and demuxes/decodes/presents the
MPEG-2 TS locally.

Its main advantage: the broadcast TS is played as received, with **no re-encoding (transcoding) anywhere**, so
connecting and changing channels are instant. Treat start-up and zapping time as a feature: don't add buffering
or waits to that path (the presenters start 0.4 s, `latency`, behind the first audio sample).

Scope decisions (keep them unless the maintainer says otherwise):

- **Client only.** No BonDriver server and no local tuner drivers in the apps.
- **No descrambling (ARIB STD-B25) in the apps.** The server does it. Only the HaijinW BonDriverProxyEx
  "please descramble" request bit is sent.
- Decoding is **FFmpeg**, with **VideoToolbox** for H.264 / HEVC on Apple platforms: a minimal LGPL FFmpeg built by
  `scripts/build_ffmpeg*.sh` and bundled as dynamic libraries (macOS: dylibs in `BonView.app/Contents/Frameworks`,
  iOS: frameworks, Android: `lib*.so`). Don't enable GPL/nonfree parts.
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
scripts/build_ffmpeg_android.sh # the same LGPL FFmpeg as shared lib*.so (unversioned SONAMEs) → build/ffmpeg-android/<abi>
scripts/build_android_native.sh # Android app native libs → android/app/build/jniLibs/<abi> (Gradle runs it)
                               # arm64-v8a, x86_64 and armeabi-v7a (32-bit Android TV boxes); fewer: ABIS="arm64-v8a"
                               # (Gradle: -Pabis=arm64-v8a). Another list or order rebuilds FFmpeg: keep the defaults of
                               # build.gradle.kts and the three build_*android*.sh scripts the same
(cd android && ./gradlew assembleDebug)  # Android app APK (JAVA_HOME = JDK 17+, ANDROID_HOME = SDK with platform 37)
scripts/build_android_core.sh  # core (BonDriver, TSCore, ChannelScan) + bdpcat + PlaybackCore for Android arm64/x86_64/armv7 (Swift SDK
                               # for Android, swift.org toolchain of the same version, NDK r30; builds the FFmpeg above);
                               # --test runs the core and decode tests on an adb device (decode streams made on the host)
swift scripts/make_icon.swift  # regenerate macOS/Resources/AppIcon.icns, Resources/AppIcon.png, the iOS app icon, the Android adaptive icon layers and the TV banner
scripts/mock_bdp_server.py --port 1192 --tunnel-port 1193 --origin PT-T a.ts b.ts   # fake server
swift run bdpcat -a 127.0.0.1 -d X --list | --scan | --space 0 --channel 0 -t 5 --info
swift run BonView --update-epg # silent programme guide update: no UI, grab, save, exit (--profile, --if-due, --quiet)
swift run bonview-mcp          # programme guide MCP server (stdio JSON-RPC); bundled as Contents/MacOS/bonview-mcp
```

With `FFMPEG_PREFIX` pointing at Homebrew, "ld: warning … built for newer macOS" linker warnings are expected.
When bumping FFmpeg, update `FFMPEG_VERSION`/`FFMPEG_SHA256` in `scripts/ffmpeg_common.sh` and the README.
That file also holds the configure options and the source download the macOS, iOS and Android builds share.

## Layout

| Path | Notes |
|---|---|
| `Sources/CoreSupport` | What the core needs from Foundation but Android's FoundationEssentials lacks: pthread `Lock` / `RecursiveLock` / `Condition` (`wait(until:)` with a wall-clock `Date`), `WorkerThread` (detached pthread, user-interactive QoS on Darwin, `isCurrent`, `sleep(seconds:)`), the monotonic clock (`Clock.swift`), `trimmingWhitespace()` (the same set as `CharacterSet.whitespaces`, U+200B included) and `hex(_:)`. Used on every platform, so the macOS tests cover it. |
| `Sources/BonDriver` | `BonDriver` protocol (IBonDriver1–3 in Swift, push-style `tsHandler`). `ProxyClient` + `ProxyProtocol` (BdpPacket: 8-byte header, big-endian body length, UTF-16LE wide strings; header byte 2 bit0 = B25 request). `TunnelClient` (little-endian 16-byte commands, `Crea`/`Conn` handshake, `GTsS` polling, reconnect with same sequence number). `Handlers.swift`: the clients' lock-protected handlers, `TSRouter` (the apps set `tsHandler` once to its `feed` and switch it between player and scanner) and `INIValues` (the `.ini` / `.conf` reader both configs use). `Socket.swift` is a small blocking BSD-socket wrapper; `Platform.swift` (`Sys`) holds the calls and socket options that differ between Darwin and Android (Bionic: `MSG_NOSIGNAL` instead of `SO_NOSIGPIPE`, `TCP_KEEPIDLE`). |
| `Sources/TSCore` | Packet splitter with resync, section assembler + CRC32, PAT/PMT/SDT/EIT p/f/TOT, PES, ARIB STD-B24 8-unit strings (kanji from `JISX0208Table.swift`, generated by `scripts/make_jisx0208_table.swift` from Apple's EUC-JP converter, which Android's Foundation lacks), `EPG.swift` (`EPGStore`: events per service, overlapping events replaced, extended items merged; `EITScheduleProgress`; thread-safe `EPGCollector` that skips sections already seen with the same CRC and also collects logos), `Logo.swift` (局ロゴ: SDT logo_transmission_descriptor → `LogoReference`, CDT (PID 0x29) → `CDTLogo`, `LogoPNG` adds the ARIB common fixed CLUT as PLTE/tRNS and refuses images over 256 px a side — also when read from a file —, `LogoStore`) and `LogoCarousel.swift` (BS/CS logos: DSM-CC carousel of the engineering service, PMT ES with component_tag 0x79 BS / 0x7A CS → DII / DDB → `LOGO-0n` / `CS_LOGO-0n` modules, compressed ones inflated with the system zlib (`Sources/CZlib`, size-capped); it only flows during download periods, so `LogoCarouselAssembler` keeps partial modules across retunes and `EPGGrabber` stays on a channel while a burst is arriving; 78-byte placeholder images are skipped; blocks are bounded in total, per module by the DII and in number of modules), captions (`Caption.swift`: data group/unit parsing, `CaptionScreen` layout engine → `CaptionFrame` glyphs in plane dots, CLUT, DRCS; a statement with TIME waits gives several `CaptionStep`s (text, then cleared a few seconds later); vertical writing / flashing not modelled), `TSDemuxer`, `ProgramCache` (present / following events per service while watching, for the channel list), `AACChannelMode` / `AudioComponent` (dual-mono detection, audio names from the EIT), `PCRPacer` (real-time pacing of a recorded TS), `TSFileIndex` (a recorded TS's duration and time ↔ offset from up to 64 sampled PCRs, PCR jumps included; a seek bisects by PCR), `ProgramGenre` (genre names), `EPGSearch` (programme search shared by all apps: every word in the title / text / extended items, full-width ASCII folded and case ignored — not NFKC, which Android lacks —, optional genre; `EPGStore.search` sorts by start, then the order of the services given) and `AribTime.broadcastDayStart(for:)` (the 番組表 day, 04:00 JST; plain arithmetic). Not thread-safe: drive from one queue. |
| `Sources/CFFmpeg` | C wrapper (`tvffmpeg.h`) so Swift never touches FFmpeg structs. On iOS it links the `build/ffmpeg-ios/lib*.xcframework` binary targets, which `Package.swift` declares only when they exist. Parser → decoder → (bwdif for interlaced video, Apple only) → NV12 `CVPixelBuffer` (Apple) / a reference to the I420 `AVFrame` (`TVFrame`, Android: owned by the callee, `tv_frame_release`; other formats go through sws); audio → swresample float stereo. On Android it links `build/ffmpeg-android/$ANDROID_ABI` (default arm64-v8a) normally. On Apple platforms the FFmpeg dylibs are **weak-linked** (`-weak-l…` in `Package.swift`); `tv_ffmpeg_missing_libraries()` / `FFmpegAvailability` report missing ones and `macOS/BonView/FFmpegMissingAlert` shows install steps and quits at launch. Never call into `tvffmpeg.h` before that check. |
| `Sources/PlaybackCore` | Decoding and the player pipeline, shared with Android (no Apple frameworks; FoundationEssentials on Android): `MediaDecoder` (Swift side of CFFmpeg; `DecodedPicture` = `CVPixelBuffer` / `VideoPicture`), `VideoFrame` (Android, I420 planes, matrix/range, display width from the SAR), `FieldSequencer` (Android: the renderer deinterlaces, so an interlaced frame becomes one `VideoPicture` per field, or its first field only at 29.97p, with the adjacent frames the filter needs; held until the next frame arrives), `DeinterlaceMode`, `DualMonoMode`, `PTSUnwrapper`. `MediaPipeline<Presenter: MediaPresenter>` (serial queue: demux → decode → presenter, PTS unwrapping, captions timed against `presenter.clockSeconds` through `CaptionQueue`, dual-mono detection, status; callbacks on `callbackQueue`, the main queue by default). `AudioClockPresenter` (Android's presenter): an `AudioOutput` (`AAudioOutput` via `Sources/CAAudio`, Android only; `SilentAudioOutput` when it can't start, and in tests) pulls stereo float from a ring buffer; the clock follows the output's timestamps; anchors with `latency` (0.4 s) of silence before the first sample, re-anchors on underrun, timeline jumps (> 1 s) and > `maxBuffered`; pads gaps / cuts overlaps over 30 ms; video-only runs on the monotonic clock; the renderer calls `pictureForDisplay(ahead:)` every refresh. `AndroidPlayer` = `MediaPipeline<AudioClockPresenter<VideoPicture>>`. `TSFilePlayer` (all apps' player of a recorded `TSFile`): a reader thread feeds the pipeline about 1 s ahead; pause holds the presenter's clock (`setPaused`; after 60 s `park()` lets go of the audio output); a seek while paused, dragging the seek bar and 早送り / 早戻し (×10 / ×30 / ×60, silent) show single key frames (`MediaPipeline.restart(still: true)` + `feedStill`, `presentStill`) and playing starts anew from the position; at the end it stays open, paused, and play starts over, while a file that can't be sought in (a pipe, no PCR) ends with `onFinished`. `onProgress` is only a signal: read `current`. `MediaCore` re-exports the module (`Exports.swift`). |
| `Sources/MediaCore` | `TSPlayer` (= `MediaPipeline<AVPresenter>`), `AVPresenter` (`AVSampleBufferRenderSynchronizer`, anchors on first audio PTS − 0.4 s, re-anchors on underrun / > 2.5 s buffered; `currentFrame()` via `FrameHistory` for screenshots), `FrameSnapshot` (pixel buffer → display-size `CGImage`, PNG/JPEG). The app composites captions with `ImageRenderer` in `macOS/BonView/Screenshot.swift`. |
| `Sources/ChannelScan` | `EPGGrabber`: walks scanned channels on its own `BonDriver`, feeding an `EPGCollector`, moving on when every visible service's basic schedule is complete (`EITScheduleProgress`: all segments of tables 0x50–0x57 / 0x60–0x67 up to last_table_id, except those of the first table before the current 3-hour segment by the stream's TOT/TDT time: BS/CS don't send them), on stall (20 s without a new section) or after 180 s; channels whose services are already complete are skipped (BS/CS carry the network's schedule on every TS). `ChannelScanner`: tunes each channel, waits for PAT + SDT names + NIT (or gives up after ~1.5 s without PAT and without signal). `ChannelEntry` (one channel list entry; `entries(of:order:)` = viewable services in the user's order, `channels(of:)` = the physical channels a grab visits; used by the apps, the MCP server and Android). `SettingsFile`: the settings file (「設定を書き出す…」, JSON, format `BonViewSettings` version 1) all the apps share; reading is lenient (malformed values dropped, sizes capped) and keeps the settings here that an Android file lacks (Wake on LAN). `ScannedChannel.threeDigitNumber` (remote key × 10 + (SID & 7) + 1; BS/CS: SID) and `duplicateNameServiceIDs` (sub-channels auto-hidden on first scan). |
| `macOS/BonView` | macOS SwiftUI app (SwiftPM target `BonView`; `macOS/Resources` holds its `Info.plist` — version and build number —, `AppIcon.icns` and `Credits.html`). `Shared` inside it is a symlink to `/Shared`. Shared code: `ProgramGuide.swift` (background EPG grab on a second connection with `channelLock = 0`, then on other profiles' BonDrivers for bands the current one lacks (`EPGGrabPlan.otherBands`, `ScannedChannel.band`; their data is merged into their own EPG files; after one of them fails, automatic grabs leave the other profiles alone until the next connection — `epgOtherGrabFailed` —, as on Android), passive `EPGCollector` on the viewing stream, tuner-sharing guard, JSON persistence) and `ProgramGuideView` (番組表 window, broadcast day 04:00–28:00 JST; a search field (`EPGSearch`, applied 250 ms after typing stops) shows `GuideSearchResults` — every tuning space, from now on, by broadcast day — instead of the grid, and the ジャンル menu dims other genres in the grid and narrows the results). `AppModel` (@Observable, main-thread state; all BonDriver calls on `driverQueue`), `ServerProfile`/`Preferences` (UserDefaults), views. `SilentEPGUpdate` (`--update-epg`): checked in `BonViewMain` before SwiftUI/NSApplication start (no window, no Dock icon, no FFmpeg); reuses `AppModel.epgGrabJobs` / `runEPGGrab` / `mergeIntoEPGFile`, refuses while the app is running (tuner contention) and takes `EPG/.update.lock`. Guide files are shared between processes: every read-merge-write holds `EPG/.write.lock` (`withEPGFileLock`); the app remembers each file's mtime (`epgFileDates`), and when another process wrote it, `saveEPG` merges only `epgUnsaved` (updates since the last save) into the file instead of replacing it, and `epgTick` reloads it once a minute. `FileDrop`: a TS dropped on the main window plays (`AppModel.openFile`); other files are refused while still being dragged, judged from the drag pasteboard. `EPGUpdateAgent` registers `Contents/Library/LaunchAgents/<bundle id>.update-epg.plist` (written by `bundle.sh`: `--update-epg --if-due --quiet`, RunAtLoad, hourly) with `SMAppService` from the settings toggle; each recorded run is stored in `epgUpdateLastRun` (local, not synced; runs skipped because the app is open or nothing is due are not recorded) and shown in the settings. While it runs, `SilentEPGUpdate.Progress` (`EPG/.update-progress.json`: pid, BonDriver, channel i/n; removed at exit, ignored when the pid is gone) lets the settings show progress (polled every 2 s), and each step goes to the unified log (category `update-epg`; server names and error texts, which may hold an address, are logged `.private`, as anything personal should be in every log). |
| `Shared/` | App code shared by the macOS and iOS apps: `AppModel` (window sizing / full screen / screenshot folder are `#if os(macOS)`; `tune` while not connected — file open, stopped, failed — stores the channel as the last one and connects, as Android's `PlayerModel.connectTo`), `ServerProfile`/`Preferences`, `ProgramGuide(View)`, `CaptionPlaneView`, `CaptionOverlay`, `EventFormat`, `InfoPanel` (also `StationLinkMenu`), `PlayerViews` (views both apps' players use: `CaptionLayers`, `PlayerStateOverlay`, `ProgramInfoPanel`, `AudioSelectionSections`, `ServiceRow`, `ScannedChannelRow`, `AppModel.defaultScanSpaces`), `ProfileEditor`, `SettingsBackup` (export / import of the settings file: `AppModel.exportSettings` / `importSettings`, `ExportSettingsButton`, the confirmation; new per-server keys or display settings go here, in `SettingsFile` and in Android's `SettingsBackup.kt`), `TSFileSource` (`TSFile(url:)` and `AppModel`'s file commands: pause, seek, skip, scan), `FileControls` (`FileControlBar` with the seek bar, `FileScanBadge`), `StationLogo` (logo collection from the viewing stream and grabs, `Logos.json` shared with `--update-epg`, `StationLogo` view). Keep AppKit out of these files (or behind `#if os(macOS)`). |
| `iOS/` | iOS / iPadOS app. `project.yml` (XcodeGen; target `BonViewiOS`, product BonView, iOS 17, arm64 only) compiles `iOS/BonView/*` + `Shared/` against the package products. `PlayerScreen` (portrait: picture + `ControlBar` + `PanelView`; iPhone landscape: full screen with auto-hiding controls; iPad landscape: side panel), `SettingsScreen`, `ChannelScanScreen`. Keeps playing audio in the background (`UIBackgroundModes` audio, video decoding paused via `TSPlayer.setVideoEnabled`; `NowPlaying` handles the audio session, Control Center info and remote commands — pause disconnects, next/previous track change channel); with that setting off it disconnects and reconnects on return. `PictureInPicture` puts the display layer in a PiP window (live UI, starts automatically on leaving the app while playing; captions are SwiftUI overlays and are not shown there; the iPhone Simulator reports PiP unsupported, use the iPad one). `Ads` (iOS only, AdMob): Google Mobile Ads + UMP via SwiftPM in `project.yml`; each launch runs the UMP consent update/form, then App Tracking Transparency, then starts the SDK; `AdBanner` (inline adaptive, as in Langria: the ad picks its height, usually 50 pt, capped at 90 pt; the anchored adaptive sizes stretched it to about 60 pt, the large one to about 125 pt) sits at the bottom of the portrait layout and of the iPad side panel, never in full screen, and takes no space until an ad has arrived; Settings shows 広告のプライバシー設定 when UMP requires it. IDs come from `iOS/AdMob.xcconfig` (Google's test IDs) or the git-ignored `iOS/AdMob.local.xcconfig`; Debug builds always use the test banner unit. The macOS app has no ads. The generated `.xcodeproj` is not checked in. |
| `android/` | Android / Android TV app: Kotlin + Jetpack Compose over the Swift core through JNI. See [Android app](#android-app-android). |
| `Sources/SettingsSync` | `SettingsSync`: mirrors selected keys between UserDefaults and `NSUbiquitousKeyValueStore` (first-run / account-change merge where iCloud wins except keys with a merge function; local writes mirrored only when different; remote changes and removals applied). Store-agnostic (`KeyValueStore`), tested with in-memory stores. The app side is `Shared/CloudSettings.swift` (which keys, server-list union, notification handling) and `AppModel.applyCloudChanges`. |
| `Sources/DeviceShare` | `DeviceFolders`: files shared through an iCloud Drive folder (the ubiquity container), one subfolder per device (`Devices/<device ID>/`, LZFSE-compressed, `NSFileCoordinator`), so devices never write the same file; asks iCloud to download other devices' files that are not local yet; removes devices silent for 60 days; other devices' files are read only up to 64 MiB compressed / 256 MiB decompressed, and symbolic links are skipped. Tested with a temp directory. The app side is `Shared/CloudGuide.swift`: exports `EPG/<profile>.json` and `Logos.json` when changed (hourly, after a grab, at quit / going to the background on iOS; `--update-epg` after updating), imports others' copies every 10 min or when an `NSMetadataQuery` sees changes — guide data with `EPGStore.mergeShared` (per service, the schedule reaching further ahead wins), logos only where missing — so merging what came back settles. Each device also shares its own `epgLastGrab` times as `LastGrab.json`, imported into `epgSharedLastGrab.<uuid>`. On with iCloud settings sync and `iCloudShareGuide`. |
| `Sources/AppUpdate` | macOS app updates. `UpdateManifest` (`BonView-update.json`, attached to each release by `package_release.sh` and read from `releases/latest/download/`; compared by build number = `CFBundleVersion`; refused unless every URL is https — http only to localhost, for testing — and each download has a SHA-256 and a size up to 512 MiB), `UpdateCheck` (manifest + release notes from the GitHub API), `CodeSignature` (the running app's Developer ID team; an update must be signed with the same team's Developer ID, have the same bundle ID and be notarized), `UpdateInstaller` (download with progress, stopped past the manifest's size, redirects kept on https, SHA-256, `ditto -x` into an item-replacement folder on the app's volume, then at quit an atomic `renamex_np(RENAME_SWAP)` of the bundles, done by the app itself so App Management sees a same-team self-update, and a detached `/bin/sh` that waits for the pid and `open`s the new app). The app side is `macOS/BonView/AppUpdater.swift` (daily check 20 s after launch / hourly timer, update window, settings tab アップデート, menu アップデートを確認…). Builds that are not Developer ID signed never check automatically and can't install. |
| `Sources/bdpcat` | CLI client. |
| `Sources/GuideMCP`, `Sources/bonview-mcp` | Read-only MCP server (stdio, line-delimited JSON-RPC, tools only; no SDK dependency; lines over 1 MiB are skipped by `LineReader` and answered with an error, batches hold at most 64 messages) over what the app saved. `GuideLibrary` reads the app's UserDefaults domain (`profiles` — names only, never addresses —, `currentProfile`, `scan.`/`channelOrder.`/`hiddenChannels.<uuid>`, `epgLastGrab.<uuid>`; inside the bundle that domain is `.standard`) and the EPG JSON files (re-read when their mtime changes). `GuideTools`: `list_servers`, `list_channels`, `whats_on`, `get_schedule` (broadcast day 04:00–28:00 JST), `search_programs` (NFKC/case-insensitive AND), `get_program`; times are ISO 8601 JST. `bundle.sh` signs it separately, without the app's entitlements. If persisted keys or the EPG file format change, update it too. |
| `Tests/*` | Swift Testing. `MockProxyServer`/`MockTunnelServer` speak the real protocols in-process; `DecodeTests`/`ChannelScanTests` generate TS with the ffmpeg CLI and skip when it is missing. |
| `scripts/` | `bundle.sh` (writes the `--update-epg` launch agent plist; ad-hoc signs unless `SIGN_IDENTITY` is set, then hardened runtime + timestamp, no entitlements; copies the `@rpath` FFmpeg dylibs into Contents/Frameworks, drops the build-tree rpath, writes `Contents/Resources/Credits.html` (About panel) from `macOS/Resources/Credits.html` and copies `LICENSE` + `Resources/Licenses/` into `Contents/Resources/Licenses`), `build_ffmpeg.sh` (+ `ffmpeg_common.sh`: version, source and LGPL component set shared with the iOS / Android builds), `package_release.sh` (LGPL: the FFmpeg source ships with every binary release; also writes the update manifest `BonView-update.json` for Developer ID builds — attach it to every release, also when refreshing one in place), `make_icon.swift`, `mock_bdp_server.py`, `make_demo_ts.py` (test-pattern TS with ARIB SDT/EIT/TOT, optionally captions, a schedule, a broadcaster logo (SDT descriptor + CDT) and several named audio streams (`--audio NAME`: component tags in the PMT, audio component descriptors in the EIT); used for README screenshots). |
| `docs/privacy.md`, `docs/support.md`, `docs/testflight-review.md`, `docs/app-store-review.md`, `docs/play-store-review.md` | Privacy policy and support page (both linked from App Store Connect and Play Console), the TestFlight Beta App Review checklist / review notes, the Google Play submission notes (store listing, app content declarations — app access, content rating, foreground service, data safety from the AdMob SDK's disclosure —, closed testing, screenshots on the emulator) and the App Store submission notes (product page text, age rating, content rights, how the screenshots are taken: demo streams + `mock_bdp_server.py`, Debug-only launch argument `-BonViewScreenshots YES` hides the consent / ATT prompts and the test banner). If the app starts sending data anywhere or uses another required-reason API, update them and `iOS/BonView/PrivacyInfo.xcprivacy` (on Android, also the Play Console data safety form). The Android app is left out of backups and device transfers (`android:allowBackup="false"` + `res/xml/data_extraction_rules.xml` excluding everything, for Android 12+), as the policy says; change both together. `docs/privacy.md` covers the Android app too. |
| `docs/images/` | README screenshots. Only use generated demo streams — never real broadcast footage. |

## Android app (`android/`)

Gradle, Kotlin + Jetpack Compose; package / applicationId `io.github.shigeya_t.bonview`, minSdk 28, targetSdk 37;
AGP / Kotlin / Compose versions as in Langria. `./gradlew assembleDebug` runs `scripts/build_android_native.sh` first
(task `buildNative`; `-Pabis=arm64-v8a` builds one ABI) and packages `app/build/jniLibs/<abi>`. The emulator reaches the
host (mock server) at 10.0.2.2.

### Native side (`android/native`)

A separate SwiftPM package depending on this one by path. `libBonViewJNI.so` = `CBonViewJNI` (C) + `BonViewJNI` (Swift,
`#if os(Android)`).

- `jni.c`: `JNI_OnLoad` registers `NativeCore`'s methods by name, so keep `jni.c` and `NativeCore.kt` in step.
- `gl.c`: the GLES 3 I420 renderer and motion-adaptive deinterlacer: planes uploaded once per frame, a pass that makes
  only the missing lines of the field, the display shader interleaves them.
- `Session` = BonDriver connection + `AndroidPlayer`. The handle Kotlin holds is a number in a table (`Exports.swift`),
  never a pointer, so a late call after `destroy` (GL thread, media button) finds nothing. Kotlin polls the state as JSON
  every 100 ms (audio stream and 二重音声 labels are made there, as in the Apple apps). Text crosses as UTF-8 byte arrays
  because JNI's modified UTF-8 breaks non-BMP characters. The TS goes through a `TSRouter` to the player + a passive
  `EPGCollector`, or to the scanner.
- `Scan.swift`: `ChannelScanner` on the viewing connection; `EPGGrabber` on a second one with `channelLock = 0` and the
  same tuner-sharing guard as the Apple apps, then other profiles' BonDrivers for the bands the current one lacks
  (`EPGGrabPlan.otherBands`). Kotlin sends the other profiles' servers, scans, order and hidden entries with
  `startEpgGrab`; `GrabRun` carries a cancel across them; their data goes to their own files via `GuideStore.mergeGrab` /
  `flushGrab`; the state's `grab.done` lists the profiles walked completely, `grab.warning` another one's failure.
- `StationLinks.swift`: `NativeCore.stationLinks` gives a service's homepage (`StationHomepage`) and web search URLs for
  the channel list's long-press menu (hide, homepage, search), as the Apple apps' `StationLinkMenu`.
- `ServerConfigFile.swift`: `NativeCore.parseServerConfig` reads a `.ini` / `.conf` the user picked (`ProxyConfig` /
  `TunnelConfig.parse`; Kotlin decodes the bytes as UTF-8 or Shift_JIS, at most 256 KiB) into a server.
- `Guide.swift`: `GuideStore`, the guide in `files/EPG/<profile id>.json` in the same `EPGStore` format, saved every
  5 min / after a grab / on disconnect, queried by Kotlin with JSON (`search` / `genre` filter with `EPGSearch`).
- `FilePlayback.swift`: `NativeCore.playFile` plays a recorded TS the user picked (「TSファイルを再生…」 in the server menu,
  on the messages shown while nothing plays, in the TV menu and in the settings; `ui/TsFilePicker.kt`,
  `PlayerModel.playFile`: the content URI's descriptor is detached and handed over, the session closes it) with
  `TSFilePlayer`, as the Apple apps do, straight into the player (not the passive EPG collector). The state's connection
  is `file` (`Connection.FILE`, `fileName`, `file` = position / duration / paused / scan speed) — treated as playing for
  background audio, PiP and the media session, but no channel step, tuning or guide grab: picking a channel connects to
  the server with it as the last channel (`PlayerModel.connectTo`, also when stopped or failed) —, also at the end; only a file that can't be sought in goes back to
  `idle` there, with the last picture kept. `NativeCore.fileControl` takes a `FileCommand` (Kotlin's enum has the same
  order). Where live TV disconnects (media pause, headphones unplugged, another app's sound, leaving without background
  playback), a file pauses. UI: `ui/FileControls.kt`; on a TV ◀ / ▶ skip, the media keys work and the menu has the rest.
- `Media.swift`: `CaptionPayload` (caption + superimpose planes as JSON on request when the state's `captionVersion`
  grows; colours ARGB, DRCS as base64 alpha) and `LogoFile` (`files/Logos.json`, `LogoStore` form, all servers, PNG per
  service on request).

### Settings file (`SettingsBackup.kt`)

- 「設定を書き出す…」 writes it with `CreateDocument`; 「設定ファイルから読み込む…」 takes it as well as `.ini` / `.conf`.
  Format `BonViewSettings` version 1, at most 8 MiB: the servers, each one's `Settings.profileData` (scan, order, hidden,
  known, last channels) and the display settings, not the guide. Keep it in step when per-server keys are added.
- Importing adds the servers, replaces those with the same ID (compared ignoring case) and their channel lists after a
  confirmation, and keeps the others.
- The Apple apps write and read the same format (`ChannelScan`'s `SettingsFile`): servers in their `ServerProfile`
  Codable form (`kind` proxy / tunnel, `config` / `tunnel`) plus `data`, UserDefaults key names and raw values,
  `lastChannel` as `<space>-<ch>` (`Preferences.lastChannel` refuses three parts). Change both together, with
  `Tests/ChannelScanTests/SettingsFileTests.swift`, which reads an Android sample.

### Kotlin app

- `PlayerModel` (ViewModel): servers and per-server data in SharedPreferences — `lastChannel.`, `lastServices.` (JSON
  object "<space>-<ch>" → SID, as on Apple), `scan.` (the Swift `ScannedChannel` JSON), `channelOrder.`,
  `hiddenChannels.`, `knownChannels.`, `epgLastGrab.<id>`, `epgAutoGrab`, `showCaptions`, `captionStyle`,
  `backgroundPlayback`, `volume`, `deinterlaceMode` (as on Apple: `off` / `frameRate` / `fieldRate`, set through
  `NativeCore.setDeinterlace`). It connects on start; on leaving the app it disconnects, or with background playback keeps
  the sound and stops decoding video (`setVideoEnabled`). Auto grab every 6 h per BonDriver, checked once a minute; after
  another profile's BonDriver failed, auto grabs leave the others alone until the next connection.
- Android 17 blocks LAN access unless the user grants `ACCESS_LOCAL_NETWORK` (Nearby devices): `MainActivity` asks before
  connecting.
- `Channels.kt`: scanned channels, entries `<space>-<ch>-<sid>`, 3-digit numbers, sub-channels hidden on first scan, guide
  events. `Captions.kt`: caption planes, DRCS bitmaps.
- Screens that need only part of the session state read it with `PlayerModel.stateOf` (`ui/StateOf.kt`): the whole state
  changes about twice a second while playing.
- `VideoSurface`: `GLSurfaceView` calling `NativeCore.glDraw` every frame, paused on stop rather than pause so a PiP
  window keeps drawing.
- `PlayerScreen`: picture + `CaptionLayer` (Canvas: glyphs as broadcast or the simple bottom style) + programme +
  `PlayerPanel` tabs (scanned channel list — the BonDriver's list before a scan —, programme, audio/dual mono/captions,
  info), `StationLogo`. In portrait, `ServerBar` switches servers (`PlayerModel.switchServer`), disconnects / reconnects
  and opens the settings, as on iOS. Tablets (smallest width ≥ 600 dp) in landscape: picture + programme on the left,
  `ServerBar` + `PlayerPanel` + banner in a side panel (≤ 420 dp), as on an iPad.
- Full screen: phone landscape, a button on the picture (a tap shows it and a 停止 button for 3 s; stop =
  `stopPlayback(byUser = true)`) or a swipe up (left / right swipes step through the channel list). The last two lock
  landscape through `ui/OrientationLock` (as on iOS: leaving with the button, back or a swipe down locks portrait until
  the phone is held upright, then the sensor decides again; a tablet just releases the lock). The chosen full screen and
  the lock live in `App`, so the guide and settings opened from it stay landscape and going back returns to full screen.
  A tap shows for 3 s (longer while buttons are used) the channel, programme, next programme and an exit button at the top
  and `FullScreenControls` at the bottom (channel up / down, stop / play, mute, captions, PiP, guide, settings, as iOS's
  `ControlBar`).
- `GuideScreen`: 番組表 grid (a `LazyRow` of channel columns, each a header over its events, all sharing one vertical
  scroll), broadcast day 04:00 JST (tap the date for a day menu), detail sheet (logo, selectable text), search in the app
  bar (results of every tuning space through `PlayerModel.searchGuide`) and a genre menu that dims other genres, as on
  Apple.
- `ScanScreen`: 「前回 N 件」 per tuning space, spaces never scanned selected by default, TSID per channel found.
- `ChannelEditScreen`: a long press drags a row within its tuning space (the list scrolls near the edges;
  `PlayerModel.moveTo(save = false)` while dragging, `saveOrder` at the end), ⋮ moves to the top / one place / the bottom.
- `SettingsScreen` / `ServerEditor`: connect timeout, plus send / receive for Tunnel, 1–120 s; the Kotlin server JSON must
  carry them (`TunnelConfig` decodes missing ones as 5 s since Android sent none before).
- `ui/LicensesScreen` shows the texts in `assets/licenses` (Apache 2.0 checked in; `LICENSE`, `Resources/Licenses/*` and
  FFmpeg's, from `build/ffmpeg-android/FFmpeg`, copied by the Gradle task `licenseAssets`).

### Background playback and picture in picture

- `Playback.kt`: `MediaControls` (platform `MediaSession` — live TV: pause / stop disconnect, play connects, next /
  previous step through the channel list —, audio focus: permanent loss stops, transient loss mutes; becoming noisy
  stops), `PlaybackService` (foreground service, type mediaPlayback, MediaStyle notification; started in `onPause` because
  a foreground service can only be started while the activity is visible, stopped in `onResume`; a stop before it came up
  waits for its obligatory `startForeground`), `MediaActionReceiver` (notification / PiP buttons).
- Picture in picture (`MainActivity`): automatic on leaving while playing with background playback on
  (`setAutoEnterEnabled`, `onUserLeaveHint` before Android 12), a button in the top bar, `RemoteAction`s previous / stop
  or play / next. `App` shows only the picture and captions in the window (`rememberSaveableStateHolder` keeps the
  screens' state); closing the window (stopped in PiP with the screen on) disconnects.

### Android TV

- The manifest also makes it a TV app (`LEANBACK_LAUNCHER`, `android:banner` = `drawable-*/tv_banner.png` from
  `make_icon.swift`, touchscreen not required). No ads (no consent either), no PiP and no background playback there:
  leaving the app disconnects.
- On a TV (`Context.isTelevision`, `LocalTv` in composables; `ui/Tv.kt`) the UI is for a remote control and always dark:
  `TvPlayerScreen` instead of `PlayerScreen` (always full screen; ▲▼ / CH± step through the channel list, ◀ channel list,
  ▶ programme, OK the menu at the bottom, back closes a panel, then leaves the app; the panel offers the channel scan
  until there is a scan; `TvMessageBox` for no server / permission / stopped / failed). The other screens are shared with
  the phone.
- For shared screens: give the first control `Modifier.initialFocus()`; one focus stop per row (`toggleable` /
  `selectable` on the row, `onCheckedChange = null` on its switch) and buttons beside a clickable row, never inside it
  (the D-pad can't reach them); don't replace a focused composable by another (the focus is lost), change its content;
  text fields through `FormField` (read-only until OK, or the keyboard opens when the focus passes); long text through
  `tvScroll`; back is handled by `tvBack`, as Compose would use the key to move the focus.
- The guide grid is one focus stop with a `GuideCursor`; back from it goes to the app bar. The file pickers are hidden
  (`rememberCanPickFiles`) when nothing handles `ACTION_OPEN_DOCUMENT`, as on most TVs.
- Try it on an `android-tv` system image with `adb shell input dpad keyevent DPAD_DOWN`.

### Ads (`Ads.kt`, AdMob, as on iOS)

- `Ads.gatherConsent` runs from `onStart` until ads may be requested (UMP info update → form if required →
  `MobileAds.initialize` off the main thread; no ATT on Android). Settings shows 広告のプライバシー設定 when UMP requires it.
- `BannerAd` (anchored adaptive as in Langria, about 50–60 dp — the inline adaptive size took 90 dp on a phone —, no space
  until an ad arrives) sits at the bottom of the portrait player and of the tablet side panel only, never in full screen
  or PiP.
- IDs: Google's test IDs in `app/build.gradle.kts`; release builds take `admob.appId` / `admob.bannerUnitId` from the
  git-ignored `android/local.properties` (see `local.properties.example`, which also holds the signing keys); debug builds
  always use the test IDs. A debug build started with `--ez BonViewScreenshots true` shows no consent form or banner
  (remembered; `false` to undo).
- The ads SDK's old WorkManager and Fragment are overridden in the dependencies (R8 / lint).

## Things that have bitten us

- **Android 17 (targetSdk 37) blocks the local network** without the runtime permission `ACCESS_LOCAL_NETWORK`:
  a TCP connect to the server just times out. The app declares and requests it before connecting.
- **Android emulator UI timings are dominated by the ad banner's WebView.** Every frame of the window redraws
  it (`WebViewFunctor::drawGl`): about 100 ms with `-gpu host`, 1–3 s on an AVD without a GPU
  (`hw.gpu.enabled=no` → SwiftShader / lavapipe), where stopping playback looked like a main-thread freeze
  and raised ANRs (`NativeCore.disconnect` itself returns in under 1 ms). Measure UI performance with
  `emulator -gpu host` and the banner hidden (`--ez BonViewScreenshots true`): frames are then about 17 ms.
- **The core must build for Android, without the full Foundation.** `CoreSupport`, `BonDriver`, `TSCore` and
  `ChannelScan` (and `PlaybackCore`) are cross-compiled with the Swift SDK for Android (`scripts/build_android_core.sh --test`), and there
  they import only `FoundationEssentials` (+ `Dispatch`): the full Foundation brings ICU, about 40 MB per ABI in an
  APK. Each file starts with `#if canImport(Darwin) import Foundation #else import FoundationEssentials #endif`.
  Not available there: `NSLock` / `NSCondition` / `NSRecursiveLock` / `Thread` (use `CoreSupport`'s `Lock`,
  `Condition`, `RecursiveLock`, `WorkerThread`), `trimmingCharacters` (`trimmingWhitespace()`), `String(format:)`
  (interpolation, `.hex(n)`), `NSString` paths, `IndexSet`, `CharacterSet`, NFKC, EUC-JP/Shift_JIS converters, zone
  data for `TimeZone(identifier:)`. Libc is not re-exported (`#if canImport(Android) import Android`), IPPROTO_*
  constants come in as `Int`. Apple-only frameworks never go in these targets. The macOS build still uses Foundation,
  so only the Android build catches a slip.
- **`Int` is 32 bits on armeabi-v7a**, and Swift traps on overflow: `Int(someUInt32)` of a received length,
  `i + length` near 2^31, byte counters (2 GB is about 17 minutes of a terrestrial channel) and seconds since 1970
  from 2038 (a stream's MJD can say so) all crash there and only there. Compare a received length before converting
  it, and use `Int64` for running totals and times. The macOS tests can't catch a slip, and emulators on Apple
  silicon don't run 32-bit code: run `TEST_ABI=armeabi-v7a scripts/build_android_core.sh --test` on a device that does.
- **Android deinterlaces on the GPU because bwdif is too slow for 1080i on 32-bit ARM**: FFmpeg has NEON code for it on
  AArch64 only. On four Cortex-A55-class cores at 1.8 GHz (Snapdragon 765G), MPEG-2 1440×1080i at 15 Mbps decodes at
  6.0× real time, but with bwdif at 0.52× (59.94p). In the app at 59.94p, the shader in `gl.c` took the CPU load from 229 %
  to 83 % of a core (32-bit) and from 137 % to 73 % (64-bit), the same as without deinterlacing, for about 3 ms of an
  Adreno 620 per picture. Its quality was compared with bwdif by PSNR against 59.94p originals (static, panning,
  scrolling text): do that again when changing the filter, and look at still one-line details, which are the first to
  suffer. It is our own code: don't port bwdif / yadif ((L)GPL) into the MIT-licensed app.
- **Kotlin polls the native state every 100 ms, so it can miss short-lived states.** With a server that answers at
  once, switching servers goes connected → idle → connecting → connected between two polls. Whatever must happen once
  per connection (tuning to the last channel, resetting the auto grab flags) compares the state's `connectionID`
  (`PlayerModel.stateChanged`), not `connection` alone.
- **`AudioClockPresenter`: never stop an `AudioOutput` while holding the presenter's lock.** Stopping waits for
  the output's render call, which takes that lock. Outputs are swapped under the lock and stopped after it; an old
  output's late render calls are ignored by `outputID`.
- **Swift exclusivity:** `self.scan?.x = self.scan?.y` on an `@Observable` property aborts at runtime.
  Copy to a local, mutate, assign back.
- **SwiftUI `keyboardShortcut` mixes up an arrow key with and without ⇧ (macOS).** With both registered, which of the
  two buttons runs for either key changes from launch to launch, so one test run proves nothing. `ArrowKeys` in
  `macOS/BonView/ContentView.swift` takes ← / → from an `NSEvent` monitor instead.
- **The EPG grab uses a second server connection.** With one tuner (or equal channel-lock priorities)
  BonDriverProxyEx may move the viewer's tuner; `checkTunerSharing` cancels the grab and retunes when the
  viewing stream's EIT p/f TSID turns into the channel being grabbed.
- **Copy-on-write in assembler dictionaries:** `var asm = dict[pid]; asm.push(…); dict[pid] = asm` keeps two
  references to the buffer, so every append copies the whole PES/section. Use `dict.removeValue(forKey:)`, mutate,
  and put it back (`TSDemuxer`, `EPGCollector`).
- **Captions and TS are untrusted input.** Caption CSI parameters are clamped to the plane, cells are at least
  one dot and RPC 0 is bounded by the line width; `PESAssembler` drops PES over `maxSize`. Tables keyed by what
  the stream sends are capped too (DRCS pixels, p/f and H-EIT services, EIT sections seen, schedule progress,
  pending extended items, `EPGCollector.feed`'s queue, the audio conversion buffer): keep that for new ones.
- **`tsHandler` is read on the driver's receive thread.** Don't reassign it while streaming; `AppModel`
  routes through `TSRouter` (in BonDriver, lock-protected) to switch between player and scanner.
- **AAC PES contain several frames; only the first gets a PTS.** `tvffmpeg.c` continues the timeline
  for frames without PTS (`nextAudioPts`). Dropping them causes choppy audio.
- **Error counters start after the first PAT** following a reset, so retune garbage isn't counted.
  The "scrambled" banner uses the selected service's PIDs over the last second only.
- **Captions are timed against the presenter's `clockSeconds`**, checked after every input chunk in `MediaPipeline`;
  nothing is shown while the presenter is not anchored. Caption statements start with the caption G-set
  defaults (G3 = macro), not the SI defaults, and re-initialise the writing format (SWF from the
  management data) while keeping glyphs until CS. One statement may write text, wait (TIME) and clear it:
  applying it in one go would never show the text, so queue `CaptionDecoder.steps`, not its final `frame`. Colours resolve against the palette at designation time.
  Superimpose (component_tag 0x38–0x3F) uses a second `CaptionDecoder` and is drawn regardless of the caption toggle.
  `Shared/CaptionPlaneView` renders frames (Canvas); `scripts/make_demo_ts.py --captions` exercises it.
- **A caption ES in the PMT doesn't mean the programme has captions.** Broadcasters keep it there all day. Whether to
  show 「字幕」 is `StreamSelection.hasCaptions(in:receiving:)`: [字] in the present event's title or text, or caption
  text received in the last 30 s (`PlayerStatus.isReceivingCaptions`), never `selection.caption != nil` alone.
- **Persisted settings** use UserDefaults keys `profiles`, `currentProfile`, `lastChannel.<uuid>`,
  `lastServices.<uuid>` (dictionary "<space>-<ch>" → SID; older `lastService.<uuid>.<space>-<ch>` keys are still read), `scan.<uuid>`, `showCaptions`, `captionStyle`, `screenshotFolder` / `screenshotFormat` / `screenshotIncludesCaptions`, `channelOrder.<uuid>` / `hiddenChannels.<uuid>` / `knownChannels.<uuid>`
  (entry IDs `<space>-<ch>-<sid>`; ordering logic in `ChannelListOrder`), `epgAutoGrab`, `backgroundPlayback` (iOS, Android), `iCloudSync` / `iCloudSyncInitialized` / `deletedProfiles` (local only; servers deleted here, left out of iCloud merges), `iCloudShareGuide` / `iCloudDeviceID` / `iCloudExportedFiles` / `iCloudExportedLastGrab` (local: guide and logo sharing through iCloud Drive), `epgLastGrab.<uuid>`, `epgSharedLastGrab.<uuid>` (local: newest last grab another device shared; the guide's 最終取得 and the MCP `last_full_grab` show the newer of the two), `epgUpdateLastRun` (macOS, local: last `--update-epg` result), `hardwareDecoding`, `showPanel` (macOS), `deinterlaceMode` (`DeinterlaceMode` raw value; falls back to the older `deinterlace` bool), `autoCheckForUpdates` / `updateLastCheck` / `updateSkippedBuild` (macOS, local; `updateManifestURL` overrides Info.plist's `BonViewUpdateManifestURL` for testing).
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
  `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` in `iOS/project.yml` (keep them equal). The Android app
  reads its `versionName` / `versionCode` from that Info.plist (`android/app/build.gradle.kts`), so it
  needs no edit; the build number must stay a whole number that only grows (Google Play's versionCode).

- Swift 6 toolchain, `swiftLanguageModes: [.v5]`, macOS 14 deployment target.
- Prefer small, focused changes; add/adjust tests next to the code you change (protocol changes →
  mock server tests; TS/PSI → `TSCoreTests`; decode/timing → `DecodeTests` in `PlaybackCoreTests`).
- Run `swift test` before handing work back; for UI changes also run `scripts/bundle.sh` and try the
  app against `mock_bdp_server.py`. Changes under `Shared/` must also build for iOS
  (`scripts/build_ios.sh`); the iOS Simulator reaches the mock server at 127.0.0.1. Changes to the core modules
  (`CoreSupport`, `BonDriver`, `TSCore`, `ChannelScan`, `PlaybackCore`, `CFFmpeg`) or under `android/` must also build
  for Android (`(cd android && ./gradlew assembleDebug)`).
- User-visible changes: update `README.md` (Japanese) with them, and `docs/support.md` / `docs/privacy.md` when they are
  affected. Keep the "no re-encoding, instant connection and channel change" point at the top of the README and the
  support page.

## Privacy / repository hygiene

- Never commit real AdMob IDs (they go in the git-ignored `iOS/AdMob.local.xcconfig` and `android/local.properties`).
- Never commit real server addresses, MAC addresses, `.ini`/`.conf` files, recorded `.ts` files, crash
  reports or personal paths. Use documentation addresses (`192.168.0.x`, `127.0.0.1`) and placeholders.
- `.gitignore` already excludes these; check `git status` before committing.
- New third-party code or data in the binary → add its notice to `Resources/Licenses/` and `macOS/Resources/Credits.html` (the iOS licence screen is `iOS/BonView/SettingsScreen.swift`, the Android one `android/app/src/main/java/io/github/shigeya_t/bonview/ui/LicensesScreen.kt`).
