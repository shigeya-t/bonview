#!/bin/zsh
# Build the minimal LGPL FFmpeg that BonView bundles into BonView.app.
#   scripts/build_ffmpeg.sh            → build/ffmpeg/{include,lib}  (host architecture)
#   FORCE=1 scripts/build_ffmpeg.sh    rebuild even if build/ffmpeg exists
#
# The version and the component set (LGPL only, VideoToolbox) are in scripts/ffmpeg_common.sh, shared
# with the iOS and Android builds. Dylibs get `@rpath/…` install names; bundle.sh copies them to
# Contents/Frameworks.
# FFmpeg embeds its configure line in libavutil (avutil_configuration), so configure gets a neutral
# --prefix and the install is staged with DESTDIR and moved into build/ffmpeg: no local path ends up
# in the released dylibs.
set -euo pipefail
cd "$(dirname "$0")/.."

source scripts/ffmpeg_common.sh
MIN_MACOS=14.0

PREFIX="$PWD/build/ffmpeg"
CONFIG_PREFIX=/usr/local
STAGE="$PWD/$SRC_DIR/stage"

if [[ -f "$PREFIX/.version" && "$(<"$PREFIX/.version")" == "$FFMPEG_VERSION" && -z "${FORCE:-}" ]]; then
  echo "$PREFIX (FFmpeg $FFMPEG_VERSION, already built; FORCE=1 to rebuild)"
  exit 0
fi

ffmpeg_fetch_source

WORK="$SRC_DIR/ffmpeg-$FFMPEG_VERSION"
rm -rf "$WORK" "$PREFIX" "$STAGE"
tar xJf "$TARBALL" -C "$SRC_DIR"

ASM=()
[[ "$(uname -m)" == x86_64 ]] && ! command -v nasm >/dev/null && ASM=(--disable-x86asm)

(
  cd "$WORK"
  ./configure \
    --prefix="$CONFIG_PREFIX" \
    --install-name-dir='@rpath' \
    "${FFMPEG_CONFIGURE_OPTIONS[@]}" "${FFMPEG_VIDEOTOOLBOX_OPTIONS[@]}" \
    --extra-cflags="-mmacosx-version-min=$MIN_MACOS" \
    --extra-ldflags="-mmacosx-version-min=$MIN_MACOS" \
    "${ASM[@]}" \
    >../configure.log || { tail -30 ../configure.log ffbuild/config.log >&2; exit 1; }
  make -j"$(sysctl -n hw.ncpu)" >../make.log 2>&1 || { tail -40 ../make.log >&2; exit 1; }
  make install DESTDIR="$STAGE" >>../make.log 2>&1
)
mv "$STAGE$CONFIG_PREFIX" "$PREFIX"
rm -rf "$STAGE"

# License texts for the app bundle (LGPL: the user may replace these dylibs).
mkdir -p "$PREFIX/share/licenses"
cp "$WORK/COPYING.LGPLv2.1" "$WORK/LICENSE.md" "$PREFIX/share/licenses/"
echo "$FFMPEG_VERSION" > "$PREFIX/.version"
rm -rf "$WORK"
echo "$PREFIX (FFmpeg $FFMPEG_VERSION)"
