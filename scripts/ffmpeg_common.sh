# Sourced by scripts/build_ffmpeg.sh (macOS), build_ffmpeg_ios.sh and build_ffmpeg_android.sh from
# the repository root: what the three FFmpeg builds share, so they never drift apart.
#
# The component set is what Sources/CFFmpeg/tvffmpeg.c uses: the MPEG-2 / H.264 / HEVC / AAC (ADTS,
# LATM) decoders and parsers, the buffer / buffersink / bwdif / format / scale filters, swresample and
# swscale (+ VideoToolbox on Apple platforms). No GPL or nonfree parts are enabled, so the libraries
# stay LGPL 2.1+. --disable-autodetect keeps configure from picking up libraries installed on the
# build machine (Homebrew), so the result depends only on the system.
# When bumping the version, update the SHA-256 and the version in the README.

FFMPEG_VERSION=9.0.2
FFMPEG_SHA256=8c3850283eb25fa026482078a04051e0be17347b09ef81a0849bec15a96e002e

SRC_DIR=build/ffmpeg-src
TARBALL="$SRC_DIR/ffmpeg-$FFMPEG_VERSION.tar.xz"

FFMPEG_CONFIGURE_OPTIONS=(
  --enable-shared --disable-static
  --disable-programs --disable-doc --disable-debug
  --disable-autodetect --disable-network
  --disable-avformat --disable-avdevice
  --disable-everything
  --enable-decoder=mpeg2video,h264,hevc,aac,aac_latm
  --enable-parser=mpegvideo,h264,hevc,aac,aac_latm
  --enable-filter=buffer,buffersink,bwdif,format,scale
)
# Apple platforms: hardware decoding of H.264 / HEVC.
FFMPEG_VIDEOTOOLBOX_OPTIONS=(--enable-videotoolbox --enable-hwaccel=h264_videotoolbox,hevc_videotoolbox)

# Downloads the source tarball from ffmpeg.org once and checks its SHA-256.
ffmpeg_fetch_source() {
  mkdir -p "$SRC_DIR"
  if [[ ! -f "$TARBALL" ]]; then
    echo "Downloading FFmpeg $FFMPEG_VERSION…"
    curl -fL --progress-bar -o "$TARBALL.part" "https://ffmpeg.org/releases/ffmpeg-$FFMPEG_VERSION.tar.xz"
    mv "$TARBALL.part" "$TARBALL"
  fi
  echo "$FFMPEG_SHA256  $TARBALL" | shasum -a 256 -c - >/dev/null || { echo "checksum mismatch: $TARBALL" >&2; exit 1; }
}
