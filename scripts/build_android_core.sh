#!/bin/bash
# Cross-compiles the platform-independent core (CoreSupport, BonDriver, TSCore, ChannelScan), bdpcat and
# the decoding layer (CFFmpeg + PlaybackCore, with the FFmpeg from scripts/build_ffmpeg_android.sh) for
# Android with the Swift SDK for Android, and with --test runs their test suites on a connected
# device or emulator (adb). The decode tests' streams are generated on the host with the ffmpeg CLI
# (by running those tests on macOS with BONVIEW_TS_DIR) and pushed; without ffmpeg they are skipped.
#
#   scripts/build_android_core.sh            # arm64-v8a, x86_64 and armeabi-v7a, release, into .build/android
#   scripts/build_android_core.sh --test     # also build the core tests and run them via adb
#   TEST_ABI=armeabi-v7a scripts/build_android_core.sh --test   # the 32-bit build (on a device that runs it)
#
# Needs (see https://www.swift.org/documentation/articles/swift-sdk-for-android-getting-started.html):
#   - the swift.org toolchain whose version matches the Swift SDK exactly (not Xcode's swift):
#     SWIFT_TOOLCHAIN (default ~/Library/Developer/Toolchains/swift-$SWIFT_VERSION-RELEASE.xctoolchain)
#   - the Swift SDK for Android: swift sdk install …/swift-$SWIFT_VERSION-RELEASE_android.artifactbundle.tar.gz
#   - the Android NDK r30: ANDROID_NDK_HOME (default: the newest $ANDROID_HOME/ndk/30.*)
# Environment: SWIFT_VERSION (6.4.3), ANDROID_API (28), ARCHS ("aarch64 x86_64 armv7"),
# TEST_ABI (default: the device's first ABI).
set -euo pipefail
cd "$(dirname "$0")/.."

SWIFT_VERSION=${SWIFT_VERSION:-6.4.3}
ANDROID_API=${ANDROID_API:-28}
ARCHS=${ARCHS:-"aarch64 x86_64 armv7"}
SWIFT_TOOLCHAIN=${SWIFT_TOOLCHAIN:-$HOME/Library/Developer/Toolchains/swift-$SWIFT_VERSION-RELEASE.xctoolchain}
SWIFT_SDK=${SWIFT_SDK:-swift-$SWIFT_VERSION-RELEASE_android}
RUN_TESTS=0
for arg in "$@"; do
    case "$arg" in
        --test) RUN_TESTS=1 ;;
        *) echo "usage: $0 [--test]" >&2; exit 2 ;;
    esac
done

SWIFT="$SWIFT_TOOLCHAIN/usr/bin/swift"
[ -x "$SWIFT" ] || { echo "No Swift toolchain at $SWIFT_TOOLCHAIN (install swift-$SWIFT_VERSION-RELEASE from swift.org)" >&2; exit 1; }
"$SWIFT" sdk list | grep -qx "$SWIFT_SDK" || { echo "Swift SDK $SWIFT_SDK is not installed (swift sdk install …)" >&2; exit 1; }
if [ -z "${ANDROID_NDK_HOME:-}" ]; then
    ANDROID_NDK_HOME=$(ls -d "${ANDROID_HOME:-$HOME/Library/Android/sdk}"/ndk/30.* 2>/dev/null | sort -V | tail -1 || true)
fi
[ -d "${ANDROID_NDK_HOME:-}" ] || { echo "Android NDK r30 not found: set ANDROID_NDK_HOME" >&2; exit 1; }
export ANDROID_NDK_HOME

abi_of() { case "$1" in aarch64) echo arm64-v8a ;; armv7) echo armeabi-v7a ;; x86_64) echo x86_64 ;; *) echo "unsupported arch: $1" >&2; exit 1 ;; esac; }
# The tests link the FFmpeg of the ABI they run on: build that one too.
if [ "$RUN_TESTS" = 1 ]; then
    abi=${TEST_ABI:-$(adb shell getprop ro.product.cpu.abi | tr -d '\r')}
    case "$abi" in
        arm64-v8a) arch=aarch64; ndk_triple=aarch64-linux-android ;;
        armeabi-v7a) arch=armv7; ndk_triple=arm-linux-androideabi ;;
        x86_64) arch=x86_64; ndk_triple=x86_64-linux-android ;;
        *) echo "Unsupported device ABI: $abi" >&2; exit 1 ;;
    esac
    # Many 64-bit devices no longer run 32-bit code: say so before building everything.
    supported=$(adb shell getprop ro.product.cpu.abilist | tr -d '\r')
    case ",$supported," in *",$abi,"*) ;; *) echo "The device does not run $abi (it runs: ${supported:-unknown; is one connected?})" >&2; exit 1 ;; esac
    test_arch=$arch
    case " $ARCHS " in *" $test_arch "*) ;; *) ARCHS="$ARCHS $test_arch" ;; esac
fi
ABIS="" ; for arch in $ARCHS; do ABIS="$ABIS $(abi_of "$arch")"; done
ABIS="${ABIS# }" ANDROID_API=$ANDROID_API scripts/build_ffmpeg_android.sh

for arch in $ARCHS; do
    echo "== $arch-unknown-linux-android$ANDROID_API"
    "$SWIFT" build -c release --swift-sdk "$SWIFT_SDK" --triple "$arch-unknown-linux-android$ANDROID_API" \
        --scratch-path .build/android --static-swift-stdlib --product bdpcat
    # Package.swift picks the FFmpeg libraries for the ABI from ANDROID_ABI.
    ANDROID_ABI=$(abi_of "$arch") "$SWIFT" build -c release --swift-sdk "$SWIFT_SDK" \
        --triple "$arch-unknown-linux-android$ANDROID_API" --scratch-path ".build/android-$arch" --target PlaybackCore
done

[ "$RUN_TESTS" = 1 ] || exit 0

# The package's test product also contains the Apple-only targets (MediaCore, the apps' modules),
# so the core tests are built in a small generated package that links the same sources.
arch=$test_arch
TESTS="CoreSupportTests BonDriverTests TSCoreTests ChannelScanTests PlaybackCoreTests"
ffmpeg_dir="$PWD/build/ffmpeg-android/$abi"
pkg=.build/android-tests
rm -rf "$pkg"; mkdir -p "$pkg/Sources" "$pkg/Tests"
for d in CoreSupport BonDriver TSCore ChannelScan CZlib CAAudio CFFmpeg PlaybackCore; do ln -s "../../../Sources/$d" "$pkg/Sources/$d"; done
for d in $TESTS; do ln -s "../../../Tests/$d" "$pkg/Tests/$d"; done
cat > "$pkg/Package.swift" <<EOF
// swift-tools-version:6.0
// Generated by scripts/build_android_core.sh: BonView's portable targets and their tests only.
import PackageDescription
let package = Package(name: "BonViewCoreTests", targets: [
    .systemLibrary(name: "CZlib", path: "Sources/CZlib"),
    .target(name: "CoreSupport"),
    .target(name: "BonDriver", dependencies: ["CoreSupport"]),
    .target(name: "TSCore", dependencies: ["CZlib", "CoreSupport"]),
    .target(name: "ChannelScan", dependencies: ["BonDriver", "TSCore", "CoreSupport"]),
    .target(name: "CFFmpeg", cSettings: [.unsafeFlags(["-I$ffmpeg_dir/include"])],
            linkerSettings: [.unsafeFlags(["-L$ffmpeg_dir/lib", "-lavcodec", "-lavutil", "-lavfilter", "-lswresample", "-lswscale"])]),
    .systemLibrary(name: "CAAudio", path: "Sources/CAAudio"),
    .target(name: "PlaybackCore", dependencies: ["CFFmpeg", "CoreSupport", "TSCore", "CAAudio"]),
    .testTarget(name: "CoreSupportTests", dependencies: ["CoreSupport"]),
    .testTarget(name: "BonDriverTests", dependencies: ["BonDriver"]),
    .testTarget(name: "TSCoreTests", dependencies: ["TSCore"]),
    .testTarget(name: "ChannelScanTests", dependencies: ["ChannelScan", "BonDriver", "TSCore"]),
    .testTarget(name: "PlaybackCoreTests", dependencies: ["PlaybackCore", "TSCore"]),
], swiftLanguageModes: [.v5])
EOF
# Swift Testing ships only as shared libraries in the SDK: no --static-swift-stdlib here.
(cd "$pkg" && "$SWIFT" build --build-tests --swift-sdk "$SWIFT_SDK" --triple "$arch-unknown-linux-android$ANDROID_API")

ndk_lib=$(ls -d "$ANDROID_NDK_HOME"/toolchains/llvm/prebuilt/*/sysroot/usr/lib/$ndk_triple | head -1)
# The Swift runtime's shared libraries (swift sdk install puts bundles here on macOS).
runtime="${SWIFT_SDKS_DIR:-$HOME/Library/org.swift.swiftpm/swift-sdks}/$SWIFT_SDK.artifactbundle/swift-android/swift-resources/usr/lib/swift-$arch/android"
[ -d "$runtime" ] || { echo "Swift runtime for $arch not found at $runtime (set SWIFT_SDKS_DIR)" >&2; exit 1; }
# Test streams for the decode tests, made by the same tests on macOS (Xcode's swift).
streams="$PWD/.build/android-test-streams"
mkdir -p "$streams"
if command -v ffmpeg >/dev/null || [ -n "${FFMPEG_CLI:-}" ]; then
    BONVIEW_TS_DIR="$streams" swift test --filter 'PlaybackCoreTests\.(DecodeTests|TSFilePlayerTests)' >/dev/null
fi
dir=/data/local/tmp/bonview-tests
adb shell "rm -rf $dir && mkdir -p $dir/ts" >/dev/null
adb push -q "$runtime"/*.so "$ndk_lib/libc++_shared.so" "$ffmpeg_dir"/lib/*.so "$dir/"
if ls "$streams"/*.ts >/dev/null 2>&1; then adb push -q "$streams"/*.ts "$dir/ts/"; fi
failed=0
for t in $TESTS; do
    adb push -q "$pkg/.build/debug/$t-test-runner" "$pkg/.build/debug/$t.so" "$dir/"
    echo "== $t ($abi)"
    adb shell "cd $dir && TMPDIR=$dir BONVIEW_TS_DIR=$dir/ts LD_LIBRARY_PATH=. ./$t-test-runner --testing-library swift-testing; echo exit=\$?" \
        | tee /dev/stderr | grep -q '^exit=0' || failed=1
done
exit $failed
