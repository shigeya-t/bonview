#!/bin/bash
# Builds the Android app's native libraries and collects them for the APK:
#   libBonViewJNI.so (android/native: the Swift core + JNI + GLES renderer, Swift runtime linked
#   statically), the FFmpeg libraries (scripts/build_ffmpeg_android.sh) and the NDK's libc++_shared.so.
#
#   scripts/build_android_native.sh [OUT_DIR]   # default android/app/build/jniLibs → OUT_DIR/<abi>/*.so
#
# Gradle runs this before packaging (task buildNative). Needs what scripts/build_android_core.sh
# needs: the swift.org toolchain matching the Swift SDK for Android, the SDK, and NDK r30.
# Environment: SWIFT_VERSION (6.4.3), ANDROID_API (28), ABIS ("arm64-v8a x86_64"; also armeabi-v7a for
# 32-bit devices), CONFIGURATION (release).
set -euo pipefail
cd "$(dirname "$0")/.."

OUT=${1:-android/app/build/jniLibs}
SWIFT_VERSION=${SWIFT_VERSION:-6.4.3}
ANDROID_API=${ANDROID_API:-28}
ABIS=${ABIS:-"arm64-v8a x86_64"}
CONFIGURATION=${CONFIGURATION:-release}
SWIFT_TOOLCHAIN=${SWIFT_TOOLCHAIN:-$HOME/Library/Developer/Toolchains/swift-$SWIFT_VERSION-RELEASE.xctoolchain}
SWIFT_SDK=${SWIFT_SDK:-swift-$SWIFT_VERSION-RELEASE_android}

SWIFT="$SWIFT_TOOLCHAIN/usr/bin/swift"
[ -x "$SWIFT" ] || { echo "No Swift toolchain at $SWIFT_TOOLCHAIN (install swift-$SWIFT_VERSION-RELEASE from swift.org)" >&2; exit 1; }
if [ -z "${ANDROID_NDK_HOME:-}" ]; then
    ANDROID_NDK_HOME=$(ls -d "${ANDROID_HOME:-$HOME/Library/Android/sdk}"/ndk/30.* 2>/dev/null | sort -V | tail -1 || true)
fi
[ -d "${ANDROID_NDK_HOME:-}" ] || { echo "Android NDK r30 not found: set ANDROID_NDK_HOME" >&2; exit 1; }
export ANDROID_NDK_HOME
prebuilt=$(ls -d "$ANDROID_NDK_HOME"/toolchains/llvm/prebuilt/* | head -1)
strip="$prebuilt/bin/llvm-strip"

ABIS="$ABIS" ANDROID_API=$ANDROID_API scripts/build_ffmpeg_android.sh

for abi in $ABIS; do
    case "$abi" in
        arm64-v8a) arch=aarch64; ndk_triple=aarch64-linux-android ;;
        armeabi-v7a) arch=armv7; ndk_triple=arm-linux-androideabi ;;
        x86_64) arch=x86_64; ndk_triple=x86_64-linux-android ;;
        *) echo "unsupported ABI: $abi" >&2; exit 1 ;;
    esac
    echo "== libBonViewJNI.so ($abi)"
    scratch=".build/android-native-$arch"
    ANDROID_ABI=$abi "$SWIFT" build -c "$CONFIGURATION" --package-path android/native \
        --swift-sdk "$SWIFT_SDK" --triple "$arch-unknown-linux-android$ANDROID_API" \
        --scratch-path "$scratch" --static-swift-stdlib --product BonViewJNI
    dest="$OUT/$abi"
    rm -rf "$dest"; mkdir -p "$dest"
    "$strip" --strip-unneeded -o "$dest/libBonViewJNI.so" "$scratch/$CONFIGURATION/libBonViewJNI.so"
    cp build/ffmpeg-android/$abi/lib/*.so "$dest/"
    "$strip" --strip-unneeded -o "$dest/libc++_shared.so" "$prebuilt/sysroot/usr/lib/$ndk_triple/libc++_shared.so"
done
echo "$OUT: $(ls "$OUT" | tr '\n' ' ')"
