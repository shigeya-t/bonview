// swift-tools-version:6.0
// The Android app's native library (libBonViewJNI.so): the shared Swift core (BonDriver, TSCore,
// ChannelScan, PlaybackCore) behind a JNI interface, and the OpenGL ES video renderer. Built with
// the Swift SDK for Android by scripts/build_android_native.sh (which Gradle runs).
import PackageDescription

let package = Package(
    name: "BonViewAndroidNative",
    products: [
        .library(name: "BonViewJNI", type: .dynamic, targets: ["BonViewJNI"]),
    ],
    dependencies: [
        .package(name: "bonview", path: "../.."),
    ],
    targets: [
        // JNI registration and the GLES renderer (C), calling the Swift side through bonview_jni.h.
        .target(
            name: "CBonViewJNI",
            linkerSettings: [.linkedLibrary("GLESv3"), .linkedLibrary("log")]
        ),
        .target(
            name: "BonViewJNI",
            dependencies: [
                "CBonViewJNI",
                .product(name: "BonDriver", package: "bonview"),
                .product(name: "TSCore", package: "bonview"),
                .product(name: "ChannelScan", package: "bonview"),
                .product(name: "CoreSupport", package: "bonview"),
                .product(name: "PlaybackCore", package: "bonview"),
            ]
        ),
    ],
    swiftLanguageModes: [.v5]
)
