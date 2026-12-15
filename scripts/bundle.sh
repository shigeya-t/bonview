#!/bin/zsh
# Build BonView.app into ./build (ad-hoc signed by default, for local use).
#   scripts/bundle.sh                              → build/BonView.app (release)
#   CONFIG=debug scripts/bundle.sh
#   BUNDLE_ID=io.github.yourname.BonView scripts/bundle.sh
#   APP=/path/to/BonView.app scripts/bundle.sh        (another output location)
#   SIGN_IDENTITY="Developer ID Application: Name (TEAMID)" scripts/bundle.sh
#       sign for distribution: hardened runtime + secure timestamp (package_release.sh notarizes it)
#   HARDENED_RUNTIME=1 scripts/bundle.sh           ad-hoc, but with the hardened runtime flag
#   ICLOUD_TEAM=<team ID> scripts/bundle.sh        add the iCloud entitlements: key-value storage (settings sync)
#       and the iCloud Drive container iCloud.<bundle id> (programme guide and logo sharing);
#       the app then only launches once signed with a provisioning profile of that team: package_release.sh's
#       DEVELOPMENT_TEAM export does that, or give PROVISIONING_PROFILE=<Developer ID .provisionprofile>
#       together with SIGN_IDENTITY. Without ICLOUD_TEAM the app has no entitlements and settings stay local.
set -euo pipefail
cd "$(dirname "$0")/.."

SIGN_IDENTITY=${SIGN_IDENTITY:--}
if [[ "$SIGN_IDENTITY" == "-" ]]; then
  SIGN_ARGS=(--force --sign -)
  # For package_release.sh's cloud signing: Xcode's export re-signs but keeps these flags.
  [[ "${HARDENED_RUNTIME:-}" == 1 ]] && SIGN_ARGS+=(--options runtime)
else
  # No entitlements: the app is not sandboxed, makes outgoing connections only and needs no JIT.
  # Library validation passes because the bundled dylibs are signed with the same identity.
  SIGN_ARGS=(--force --sign "$SIGN_IDENTITY" --options runtime --timestamp)
fi
sign() { codesign "${SIGN_ARGS[@]}" "$1" >/dev/null 2>&1 || { codesign "${SIGN_ARGS[@]}" "$1"; exit 1; }; }

CONFIG=${CONFIG:-release}
# Build the bundled FFmpeg first unless another one was chosen with FFMPEG_PREFIX.
if [[ -z "${FFMPEG_PREFIX:-}" ]]; then
  scripts/build_ffmpeg.sh
  export FFMPEG_PREFIX="$PWD/build/ffmpeg"
fi
# Without a trailing slash: the rpath removed below must match the one the linker recorded.
export FFMPEG_PREFIX="${FFMPEG_PREFIX%/}"
# awk (not grep -v) exits 0 even when it filters everything, so pipefail reports only a failing build.
swift build -c "$CONFIG" --product BonView 2>&1 | awk '!/ld: warning/'
BIN="$(swift build -c "$CONFIG" --show-bin-path)/BonView"
[[ -x "$BIN" ]] || { echo "build failed" >&2; exit 1; }
# The programme guide MCP server (stdio) ships next to the app executable; it links no FFmpeg.
swift build -c "$CONFIG" --product bonview-mcp 2>&1 | awk '!/ld: warning/'
MCP_BIN="$(swift build -c "$CONFIG" --show-bin-path)/bonview-mcp"
[[ -x "$MCP_BIN" ]] || { echo "bonview-mcp build failed" >&2; exit 1; }

APP=${APP:-build/BonView.app}
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/BonView"
cp macOS/Resources/Info.plist "$APP/Contents/Info.plist"
[[ -f macOS/Resources/AppIcon.icns ]] && cp macOS/Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# Copy the @rpath FFmpeg dylibs the binary (and they themselves) load into Contents/Frameworks.
# A Homebrew FFmpeg has absolute install names; then nothing is copied and the app needs Homebrew.
rpath_libs() { otool -L "$1" | awk 'NR > 1 && $1 ~ /^@rpath\/lib(av|sw)/ { sub("@rpath/", "", $1); print $1 }'; }
typeset -U libs; libs=($(rpath_libs "$BIN"))
for (( i = 1; i <= ${#libs}; i++ )); do libs+=($(rpath_libs "$FFMPEG_PREFIX/lib/${libs[i]}")); done
LIC="$APP/Contents/Resources/Licenses"
mkdir -p "$LIC"
cp LICENSE "$LIC/BonView-LICENSE.txt"
cp Resources/Licenses/* "$LIC/"
if (( ${#libs} )); then
  mkdir -p "$APP/Contents/Frameworks" "$LIC/FFmpeg"
  for lib in $libs; do
    cp "$FFMPEG_PREFIX/lib/$lib" "$APP/Contents/Frameworks/$lib"
    sign "$APP/Contents/Frameworks/$lib"
  done
  # The LGPL requires the licence text with the bundled libraries: don't ship without it.
  lic=("$FFMPEG_PREFIX"/share/licenses/*(N))
  (( ${#lic} )) || { echo "error: no FFmpeg licence files in $FFMPEG_PREFIX/share/licenses" >&2; exit 1; }
  cp "${lic[@]}" "$LIC/FFmpeg/"
  FFV=$(cat "$FFMPEG_PREFIX/.version" 2>/dev/null || echo "")
  [[ -n "$FFV" ]] && echo "$FFV" > "$LIC/FFmpeg/VERSION"
  # Only load the bundled copies (and don't ship the build machine's path).
  if otool -l "$APP/Contents/MacOS/BonView" | grep -q "path $FFMPEG_PREFIX/lib "; then
    install_name_tool -delete_rpath "$FFMPEG_PREFIX/lib" "$APP/Contents/MacOS/BonView"
  fi
  FFMPEG_CREDITS="<h3>FFmpeg ${FFV}</h3>
<p>映像・音声のデコードに <a href=\"https://ffmpeg.org/\">FFmpeg</a> を LGPL 2.1 以降で使っています（GPL の部品は含みません）。<br>
Contents/Frameworks の dylib は差し替えられます。ビルド設定は scripts/build_ffmpeg.sh と scripts/ffmpeg_common.sh にあります。<br>
ソースは <a href=\"https://github.com/shigeya-t/bonview/releases\">BonView のリリース</a>に同梱しているほか、<a href=\"https://ffmpeg.org/releases/\">ffmpeg.org</a> から入手できます。</p>"
else
  echo "note: FFmpeg ($FFMPEG_PREFIX) is not @rpath-linked; the app uses it from that location" >&2
  FFMPEG_CREDITS="<h3>FFmpeg</h3>
<p>映像・音声のデコードに <a href=\"https://ffmpeg.org/\">FFmpeg</a> を使っています（このビルドには同梱していません）。</p>"
fi
# Signed before the bundle and without the app's entitlements (added to SIGN_ARGS below).
cp "$MCP_BIN" "$APP/Contents/MacOS/bonview-mcp"
sign "$APP/Contents/MacOS/bonview-mcp"
# Credits for the standard About panel (NSApplication reads Contents/Resources/Credits.html).
FFMPEG_CREDITS="$FFMPEG_CREDITS" python3 -c 'import os, sys; sys.stdout.write(open("macOS/Resources/Credits.html").read().replace("@FFMPEG@", os.environ["FFMPEG_CREDITS"]))' \
  > "$APP/Contents/Resources/Credits.html"
if [[ -n "${BUNDLE_ID:-}" ]]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $BUNDLE_ID" "$APP/Contents/Info.plist"
fi
# Launch agent for the periodic silent programme guide update (`BonView --update-epg --if-due`),
# registered from the settings with SMAppService (macOS/BonView/EPGUpdateAgent.swift). Named after
# the bundle ID so builds with another BUNDLE_ID don't share it.
BID=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist")
mkdir -p "$APP/Contents/Library/LaunchAgents"
cat > "$APP/Contents/Library/LaunchAgents/$BID.update-epg.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$BID.update-epg</string>
  <key>BundleProgram</key><string>Contents/MacOS/BonView</string>
  <key>ProgramArguments</key>
  <array>
    <string>BonView</string>
    <string>--update-epg</string>
    <string>--if-due</string>
    <string>--quiet</string>
  </array>
  <key>AssociatedBundleIdentifiers</key><array><string>$BID</string></array>
  <key>RunAtLoad</key><true/>
  <key>StartInterval</key><integer>3600</integer>
</dict>
</plist>
PLIST
if [[ -n "${ICLOUD_TEAM:-}" ]]; then
  # Same identifier as the iOS app ($(TeamIdentifierPrefix)<bundle id>), so they share one store.
  BUNDLE=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist")
  APP_ID="$ICLOUD_TEAM.$BUNDLE"
  ENTITLEMENTS="$(mktemp -t BonView.entitlements)"
  trap 'rm -f "$ENTITLEMENTS"' EXIT
  cat > "$ENTITLEMENTS" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>com.apple.application-identifier</key><string>$APP_ID</string>
  <key>com.apple.developer.team-identifier</key><string>$ICLOUD_TEAM</string>
  <key>com.apple.developer.ubiquity-kvstore-identifier</key><string>$APP_ID</string>
  <key>com.apple.developer.icloud-services</key><array><string>CloudDocuments</string></array>
  <key>com.apple.developer.icloud-container-identifiers</key><array><string>iCloud.$BUNDLE</string></array>
  <key>com.apple.developer.ubiquity-container-identifiers</key><array><string>iCloud.$BUNDLE</string></array>
</dict>
</plist>
PLIST
  [[ -n "${PROVISIONING_PROFILE:-}" ]] && cp "$PROVISIONING_PROFILE" "$APP/Contents/embedded.provisionprofile"
  SIGN_ARGS+=(--entitlements "$ENTITLEMENTS")
fi
# Nested code (Contents/Frameworks, bonview-mcp) is already signed; sign the bundle last.
sign "$APP"
codesign --verify --deep --strict "$APP"
echo "$APP"
