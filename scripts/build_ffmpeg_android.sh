#!/bin/zsh
# Build the minimal LGPL FFmpeg for the Android app as shared libraries.
#   scripts/build_ffmpeg_android.sh          → build/ffmpeg-android/<abi>/{include,lib/lib*.so}
#   FORCE=1 scripts/build_ffmpeg_android.sh  rebuild even if build/ffmpeg-android exists
#
# Same version and component set as scripts/build_ffmpeg.sh (the macOS build), minus VideoToolbox,
# for arm64-v8a (devices) and x86_64 (emulators on Intel hosts; arm64 emulators use arm64-v8a).
# The libraries stay shared (lib*.so in the APK) so they can be replaced, as the LGPL requires. Their
# SONAMEs are the plain lib*.so names: Android only loads libraries by the names they have in the APK.
# As on macOS, configure gets a neutral --prefix (its command line is embedded in libavutil) and the
# NDK compiler is found through PATH, so no local path ends up in the libraries.
# Environment: ANDROID_NDK_HOME (default: the newest $ANDROID_HOME/ndk/30.*), ANDROID_API (28),
# ABIS ("arm64-v8a x86_64").
set -euo pipefail
cd "$(dirname "$0")/.."

# Version and checksum come from the macOS script so the builds never drift apart.
FFMPEG_VERSION=$(sed -n 's/^FFMPEG_VERSION=//p' scripts/build_ffmpeg.sh)
FFMPEG_SHA256=$(sed -n 's/^FFMPEG_SHA256=//p' scripts/build_ffmpeg.sh)
ANDROID_API=${ANDROID_API:-28}
ABIS=(${=ABIS:-arm64-v8a x86_64})

SRC_DIR=build/ffmpeg-src
OUT="$PWD/build/ffmpeg-android"
TARBALL="$SRC_DIR/ffmpeg-$FFMPEG_VERSION.tar.xz"
STAMP="$FFMPEG_VERSION api$ANDROID_API ${ABIS[*]}"

if [[ -f "$OUT/.version" && "$(<"$OUT/.version")" == "$STAMP" && -z "${FORCE:-}" ]]; then
  echo "$OUT (FFmpeg $FFMPEG_VERSION for Android, already built; FORCE=1 to rebuild)"
  exit 0
fi

if [[ -z "${ANDROID_NDK_HOME:-}" ]]; then
  ANDROID_NDK_HOME=$(ls -d "${ANDROID_HOME:-$HOME/Library/Android/sdk}"/ndk/30.* 2>/dev/null | sort -V | tail -1 || true)
fi
[[ -d "${ANDROID_NDK_HOME:-}" ]] || { echo "Android NDK r30 not found: set ANDROID_NDK_HOME" >&2; exit 1; }
TOOLCHAIN=$(ls -d "$ANDROID_NDK_HOME"/toolchains/llvm/prebuilt/* | head -1)
export PATH="$TOOLCHAIN/bin:$PATH"

mkdir -p "$SRC_DIR"
if [[ ! -f "$TARBALL" ]]; then
  echo "Downloading FFmpeg $FFMPEG_VERSION…"
  curl -fL --progress-bar -o "$TARBALL.part" "https://ffmpeg.org/releases/ffmpeg-$FFMPEG_VERSION.tar.xz"
  mv "$TARBALL.part" "$TARBALL"
fi
echo "$FFMPEG_SHA256  $TARBALL" | shasum -a 256 -c - >/dev/null || { echo "checksum mismatch: $TARBALL" >&2; exit 1; }

rm -rf "$OUT"
mkdir -p "$OUT"

# build_abi <android abi>
build_abi() {
  local abi=$1 arch cpu triple
  local extra=()
  case $abi in
    arm64-v8a) arch=aarch64; triple=aarch64-linux-android ;;
    # No nasm needed: the x86_64 build only serves emulators.
    x86_64)    arch=x86_64;  triple=x86_64-linux-android; extra=(--disable-x86asm) ;;
    *) echo "unsupported ABI: $abi" >&2; exit 1 ;;
  esac
  local work="$SRC_DIR/android-$abi/ffmpeg-$FFMPEG_VERSION"
  local stage="$OUT/stage-$abi"
  rm -rf "$SRC_DIR/android-$abi"
  mkdir -p "$SRC_DIR/android-$abi"
  tar xJf "$TARBALL" -C "$SRC_DIR/android-$abi"
  echo "Building FFmpeg $FFMPEG_VERSION for $abi…"
  (
    cd "$work"
    ./configure \
      --prefix=/usr/local \
      --enable-cross-compile --target-os=android --arch=$arch \
      --cc="$triple$ANDROID_API-clang" --cxx="$triple$ANDROID_API-clang++" \
      --nm=llvm-nm --ar=llvm-ar --ranlib=llvm-ranlib --strip=llvm-strip \
      --enable-shared --disable-static --enable-pic \
      --disable-programs --disable-doc --disable-debug \
      --disable-autodetect --disable-network \
      --disable-avformat --disable-avdevice \
      --disable-everything \
      --enable-decoder=mpeg2video,h264,hevc,aac,aac_latm \
      --enable-parser=mpegvideo,h264,hevc,aac,aac_latm \
      --enable-filter=buffer,buffersink,bwdif,format,scale \
      --extra-ldflags="-Wl,-z,max-page-size=16384" \
      "${extra[@]}" \
      >../configure.log || { tail -30 ../configure.log ffbuild/config.log >&2; exit 1; }
    # Unversioned SONAMEs and file names (libavcodec.so, not libavcodec.so.62).
    sed -i '' \
      -e 's/^SLIBNAME_WITH_MAJOR=.*/SLIBNAME_WITH_MAJOR=$(SLIBNAME)/' \
      -e 's/^SLIBNAME_WITH_VERSION=.*/SLIBNAME_WITH_VERSION=$(SLIBNAME)/' \
      -e 's/^SLIB_INSTALL_NAME=.*/SLIB_INSTALL_NAME=$(SLIBNAME)/' \
      -e 's/^SLIB_INSTALL_LINKS=.*/SLIB_INSTALL_LINKS=/' \
      ffbuild/config.mak
    make -j"$(sysctl -n hw.ncpu)" >../make.log 2>&1 || { tail -40 ../make.log >&2; exit 1; }
    make install DESTDIR="$stage" >>../make.log 2>&1
  )
  rm -rf "$OUT/$abi"
  mv "$stage/usr/local" "$OUT/$abi"
  rm -rf "$stage" "$OUT/$abi/lib/pkgconfig" "$OUT/$abi/share" "$SRC_DIR/android-$abi"
  local libs=("$OUT/$abi"/lib/lib*.so(N))
  (( ${#libs} == 5 )) || { echo "expected 5 libraries in $OUT/$abi/lib, found ${#libs}" >&2; exit 1; }
  llvm-strip --strip-unneeded "${libs[@]}"
}

for abi in $ABIS; do build_abi $abi; done

# License texts, bundled into the app (shown on its licence screen).
mkdir -p "$OUT/FFmpeg"
tar xJf "$TARBALL" -C "$OUT/FFmpeg" --strip-components=1 \
  "ffmpeg-$FFMPEG_VERSION/COPYING.LGPLv2.1" "ffmpeg-$FFMPEG_VERSION/LICENSE.md"
echo "$STAMP" > "$OUT/.version"
echo "$OUT (FFmpeg $FFMPEG_VERSION for Android: ${ABIS[*]})"
