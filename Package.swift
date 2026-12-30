// swift-tools-version:6.0
import Foundation
import PackageDescription

// FFmpeg: the minimal LGPL build from `scripts/build_ffmpeg.sh` (build/ffmpeg), bundled into the
// app by bundle.sh. Override with FFMPEG_PREFIX (e.g. `$(brew --prefix ffmpeg)`) to use another build.
let ffmpegPrefix = Context.environment["FFMPEG_PREFIX"] ?? "\(Context.packageDirectory)/build/ffmpeg"

// iOS: the same FFmpeg as dynamic-framework XCFrameworks from `scripts/build_ffmpeg_ios.sh`
// (build/ffmpeg-ios). They are only declared when present, so macOS builds don't need them.
let ffmpegLibraries = ["avcodec", "avutil", "avfilter", "swresample", "swscale"]
let iosFFmpegDir = "build/ffmpeg-ios"
let iosFFmpegTargets: [Target] = ffmpegLibraries.compactMap { lib in
    let path = "\(iosFFmpegDir)/lib\(lib).xcframework"
    guard FileManager.default.fileExists(atPath: "\(Context.packageDirectory)/\(path)") else { return nil }
    return .binaryTarget(name: "lib\(lib)", path: path)
}

// Android: the same FFmpeg from `scripts/build_ffmpeg_android.sh` (build/ffmpeg-android/<abi>), linked
// normally (the libraries ship in the APK). ANDROID_ABI picks the libraries (arm64-v8a, armeabi-v7a or x86_64); the
// headers are the same for all.
let androidABI = Context.environment["ANDROID_ABI"] ?? "arm64-v8a"
let androidFFmpeg = "\(Context.packageDirectory)/build/ffmpeg-android/\(androidABI)"

let package = Package(
    name: "BonView",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .executable(name: "BonView", targets: ["BonView"]),
        .executable(name: "bdpcat", targets: ["bdpcat"]),
        .executable(name: "bonview-mcp", targets: ["bonview-mcp"]),
        .library(name: "BonDriver", targets: ["BonDriver"]),
        .library(name: "TSCore", targets: ["TSCore"]),
        .library(name: "MediaCore", targets: ["MediaCore"]),
        .library(name: "ChannelScan", targets: ["ChannelScan"]),
        .library(name: "CoreSupport", targets: ["CoreSupport"]),
        .library(name: "PlaybackCore", targets: ["PlaybackCore"]),
        .library(name: "SettingsSync", targets: ["SettingsSync"]),
        .library(name: "DeviceShare", targets: ["DeviceShare"]),
    ],
    targets: [
        // Thin C layer over libavcodec/libavfilter/libswresample so Swift never touches FFmpeg structs.
        // The FFmpeg dylibs are weak-linked so the app still launches without them and can tell the
        // user to install FFmpeg (`tv_ffmpeg_missing_libraries`) instead of dyld aborting.
        .target(
            name: "CFFmpeg",
            dependencies: iosFFmpegTargets.map { .target(name: $0.name, condition: .when(platforms: [.iOS])) },
            cSettings: [.unsafeFlags(["-I\(ffmpegPrefix)/include"], .when(platforms: [.macOS])),
                        .unsafeFlags(["-I\(androidFFmpeg)/include"], .when(platforms: [.android]))],
            linkerSettings: [
                // rpath: Contents/Frameworks inside BonView.app, the prefix for `swift run` / `swift test`.
                .unsafeFlags(["-L\(ffmpegPrefix)/lib",
                              "-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks",
                              "-Xlinker", "-rpath", "-Xlinker", "\(ffmpegPrefix)/lib"]
                    + ffmpegLibraries.flatMap { ["-Xlinker", "-weak-l\($0)"] },
                    .when(platforms: [.macOS])),
                .unsafeFlags(["-L\(androidFFmpeg)/lib"] + ffmpegLibraries.map { "-l\($0)" }, .when(platforms: [.android])),
                .linkedFramework("CoreVideo", .when(platforms: [.macOS, .iOS])),
                .linkedFramework("CoreFoundation", .when(platforms: [.macOS, .iOS])),
            ]
        ),
        // Locks, threads and string helpers for the core modules, which use FoundationEssentials on
        // Android (no NSLock / Thread there).
        .target(name: "CoreSupport"),
        // IBonDriver abstraction + BonDriver_Proxy client (BonDriverProxy protocol compatible).
        .target(name: "BonDriver", dependencies: ["CoreSupport"]),
        // The system zlib (macOS/iOS SDK, Android NDK): inflates compressed DSM-CC logo modules.
        .systemLibrary(name: "CZlib", path: "Sources/CZlib"),
        // MPEG-2 TS demux, PSI/SI tables and ARIB STD-B24 strings.
        .target(name: "TSCore", dependencies: ["CZlib", "CoreSupport"]),
        // Decoding and the player pipeline, shared with Android: the Swift side of CFFmpeg (pictures are
        // CVPixelBuffers on Apple platforms, I420 VideoFrames on Android), MediaPipeline (TS → demux →
        // decode → a MediaPresenter) and AudioClockPresenter (Android's presenter).
        // AAudio, the audio output of the Android player.
        .systemLibrary(name: "CAAudio", path: "Sources/CAAudio"),
        .target(name: "PlaybackCore", dependencies: [
            "CFFmpeg", "CoreSupport", "TSCore", .target(name: "CAAudio", condition: .when(platforms: [.android])),
        ]),
        // Apple playback: TSPlayer (MediaPipeline + AVPresenter, AVSampleBufferRenderSynchronizer).
        .target(name: "MediaCore", dependencies: ["CFFmpeg", "PlaybackCore", "TSCore"]),
        // Channel scan (tune every channel, collect TSID/services from PAT/PMT/SDT).
        .target(name: "ChannelScan", dependencies: ["BonDriver", "TSCore", "CoreSupport"]),
        // Mirrors selected settings between UserDefaults and iCloud (NSUbiquitousKeyValueStore).
        .target(name: "SettingsSync"),
        // Guide and logo files shared between devices through an iCloud Drive folder (one subfolder per device).
        .target(name: "DeviceShare"),
        // macOS app updates: the release manifest, download, code signature checks and the bundle swap.
        .target(name: "AppUpdate"),
        // macOS app. macOS/BonView/Shared is a symlink to Shared/, the app code the iOS app
        // (iOS/project.yml) compiles too.
        .executableTarget(name: "BonView", dependencies: ["BonDriver", "TSCore", "MediaCore", "ChannelScan", "SettingsSync",
                                                         "DeviceShare", "AppUpdate"],
                          path: "macOS/BonView"),
        .executableTarget(name: "bdpcat", dependencies: ["BonDriver", "TSCore", "ChannelScan"]),
        // Read-only MCP server (stdio) over the programme guide and channel list the app saved.
        .target(name: "GuideMCP", dependencies: ["TSCore", "ChannelScan"]),
        .executableTarget(name: "bonview-mcp", dependencies: ["GuideMCP"]),
        .testTarget(name: "CoreSupportTests", dependencies: ["CoreSupport"]),
        .testTarget(name: "BonDriverTests", dependencies: ["BonDriver"]),
        .testTarget(name: "TSCoreTests", dependencies: ["TSCore"]),
        .testTarget(name: "PlaybackCoreTests", dependencies: ["PlaybackCore", "TSCore"]),
        .testTarget(name: "MediaCoreTests", dependencies: ["MediaCore", "TSCore"]),
        .testTarget(name: "ChannelScanTests", dependencies: ["ChannelScan", "BonDriver", "TSCore"]),
        .testTarget(name: "SettingsSyncTests", dependencies: ["SettingsSync"]),
        .testTarget(name: "DeviceShareTests", dependencies: ["DeviceShare"]),
        .testTarget(name: "AppUpdateTests", dependencies: ["AppUpdate"]),
        .testTarget(name: "GuideMCPTests", dependencies: ["GuideMCP", "TSCore", "ChannelScan"]),
    ] + iosFFmpegTargets,
    swiftLanguageModes: [.v5]
)
