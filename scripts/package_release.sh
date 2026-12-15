#!/bin/zsh
# Package a release into build/release/ (nothing is uploaded):
#   BonView-<version>-macOS-<arch>.zip   the app, with the bundled LGPL FFmpeg
#   ffmpeg-<ffmpeg version>.tar.xz       the unmodified FFmpeg source of those dylibs (LGPL §6)
#   FFmpeg-SOURCE.txt                    where the source and the build settings are
#   SHA256SUMS.txt
#   BonView-update.json                  what the app's update check reads (macOS/BonView/AppUpdater.swift):
#                                        version, build, the zip's URL / SHA-256 / size; only for notarized
#                                        builds (the app installs nothing else). Its name and the repository
#                                        come from BonViewUpdateManifestURL in macOS/Resources/Info.plist.
# Attach every file in build/release/ to the GitHub release; the command is printed at the end.
#
# Signing and notarization (so Gatekeeper opens the downloaded app without warnings), first match wins:
#   SIGN_IDENTITY=…       sign locally with this codesign identity
#   (keychain)            the first "Developer ID Application" identity in the keychain
#   DEVELOPMENT_TEAM=…    Xcode's cloud-managed Developer ID certificate of that team: the app is wrapped
#                         in an .xcarchive and exported with `xcodebuild -exportArchive -allowProvisioningUpdates`
#                         (an Xcode account with the Admin or Account Holder role; no local certificate needed)
#   otherwise             ad-hoc, with a warning (Gatekeeper then blocks the downloaded app)
#   iCloud settings sync and guide sharing: with DEVELOPMENT_TEAM the app gets the iCloud key-value storage and
#     iCloud Drive container entitlements and the export fetches a Developer ID provisioning profile (the App ID
#     needs the iCloud capability and the iCloud.<bundle id> container, which Xcode sets up when it signs the
#     iOS app). With SIGN_IDENTITY / the keychain, give ICLOUD_TEAM=<team ID> and
#     PROVISIONING_PROFILE=<Developer ID profile with iCloud>. ICLOUD=0 builds without it.
#   Notary credentials, required with Developer ID (NOTARIZE=0 skips notarization):
#     NOTARY_PROFILE=name                         from `xcrun notarytool store-credentials name …`
#     NOTARY_KEY=AuthKey_X.p8 NOTARY_KEY_ID=X NOTARY_ISSUER=uuid   App Store Connect API key (CI)
set -euo pipefail
cd "$(dirname "$0")/.."

[[ -z "${FFMPEG_PREFIX:-}" ]] || { echo "unset FFMPEG_PREFIX: releases must bundle scripts/build_ffmpeg.sh's FFmpeg" >&2; exit 1; }
[[ -z "$(git status --porcelain)" ]] || echo "warning: the working tree has uncommitted changes" >&2

if [[ -z "${SIGN_IDENTITY:-}" ]]; then
  SIGN_IDENTITY=$(security find-identity -v -p codesigning \
    | sed -n 's/^ *[0-9]*) [0-9A-F]* "\(Developer ID Application: .*\)"$/\1/p' | head -1)
  SIGN_IDENTITY=${SIGN_IDENTITY:--}
fi
CLOUD_TEAM=""
[[ "$SIGN_IDENTITY" == "-" ]] && CLOUD_TEAM=${DEVELOPMENT_TEAM:-}
NOTARY_ARGS=()
if [[ "$SIGN_IDENTITY" == "-" && -z "$CLOUD_TEAM" ]]; then
  echo "warning: no Developer ID identity; the app is ad-hoc signed and Gatekeeper will block it after download" >&2
elif [[ "${NOTARIZE:-1}" == 0 ]]; then
  echo "warning: NOTARIZE=0; the app is signed but not notarized" >&2
elif [[ -n "${NOTARY_PROFILE:-}" ]]; then
  NOTARY_ARGS=(--keychain-profile "$NOTARY_PROFILE")
elif [[ -n "${NOTARY_KEY:-}" && -n "${NOTARY_KEY_ID:-}" && -n "${NOTARY_ISSUER:-}" ]]; then
  NOTARY_ARGS=(--key "$NOTARY_KEY" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER")
else
  echo "set NOTARY_PROFILE (or NOTARY_KEY / NOTARY_KEY_ID / NOTARY_ISSUER) to notarize, or NOTARIZE=0 to skip" >&2
  exit 1
fi
export SIGN_IDENTITY

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" macOS/Resources/Info.plist)
ARCH=$(uname -m)
COMMIT=$(git rev-parse --short HEAD)
OUT=build/release
rm -rf "$OUT"
mkdir -p "$OUT"

if [[ "${ICLOUD:-1}" == 0 ]]; then
  unset ICLOUD_TEAM PROVISIONING_PROFILE
elif [[ -n "$CLOUD_TEAM" ]]; then
  export ICLOUD_TEAM=$CLOUD_TEAM
elif [[ -z "${ICLOUD_TEAM:-}" || -z "${PROVISIONING_PROFILE:-}" ]]; then
  unset ICLOUD_TEAM PROVISIONING_PROFILE
  echo "warning: no iCloud entitlement (set ICLOUD_TEAM and PROVISIONING_PROFILE); settings sync is off in this build" >&2
fi
if [[ -n "${ICLOUD_TEAM:-}" ]]; then export ICLOUD_TEAM PROVISIONING_PROFILE=${PROVISIONING_PROFILE:-}; fi

# bundle.sh output goes to a log, shown when it fails.
bundle() {
  local log=build/bundle.log
  if ! scripts/bundle.sh >"$log" 2>&1; then
    cat "$log" >&2
    echo "bundle.sh failed (log: $log)" >&2
    exit 1
  fi
}

if [[ -z "$CLOUD_TEAM" ]]; then
  APP="$OUT/BonView.app" bundle
else
  # The export re-signs but keeps the code signature flags, so the archived app needs the hardened
  # runtime already.
  ARCHIVE="$OUT/BonView.xcarchive"
  mkdir -p "$ARCHIVE/Products/Applications"
  HARDENED_RUNTIME=1 APP="$ARCHIVE/Products/Applications/BonView.app" bundle
  # From the built app: BUNDLE_ID may have changed the identifier there.
  plist() { /usr/libexec/PlistBuddy -c "Print :$1" "$ARCHIVE/Products/Applications/BonView.app/Contents/Info.plist"; }
  cat > "$ARCHIVE/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>ApplicationProperties</key>
  <dict>
    <key>ApplicationPath</key><string>Applications/BonView.app</string>
    <key>Architectures</key><array><string>$ARCH</string></array>
    <key>CFBundleIdentifier</key><string>$(plist CFBundleIdentifier)</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$(plist CFBundleVersion)</string>
    <key>Team</key><string>$CLOUD_TEAM</string>
  </dict>
  <key>ArchiveVersion</key><integer>2</integer>
  <key>CreationDate</key><date>$(date -u +%Y-%m-%dT%H:%M:%SZ)</date>
  <key>Name</key><string>BonView</string>
  <key>SchemeName</key><string>BonView</string>
</dict>
</plist>
PLIST
  cat > "$OUT/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>developer-id</string>
  <key>signingStyle</key><string>automatic</string>
  <key>teamID</key><string>$CLOUD_TEAM</string>
</dict>
</plist>
PLIST
  echo "Signing with the cloud-managed Developer ID certificate of team $CLOUD_TEAM…"
  xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportPath "$OUT/export" \
    -exportOptionsPlist "$OUT/ExportOptions.plist" -allowProvisioningUpdates > build/export.log 2>&1 \
    || { tail -20 build/export.log >&2; echo "export failed (full log: build/export.log)" >&2; exit 1; }
  mv "$OUT/export/BonView.app" "$OUT/BonView.app"
  rm -rf "$ARCHIVE" "$OUT/export" "$OUT/ExportOptions.plist"
  SIGN_IDENTITY=$(codesign -dvv "$OUT/BonView.app" 2>&1 | sed -n 's/^Authority=\(Developer ID Application: .*\)$/\1/p')
  [[ -n "$SIGN_IDENTITY" ]] || { echo "the exported app is not signed with Developer ID" >&2; exit 1; }
  [[ "$(codesign -dv "$OUT/BonView.app" 2>&1)" == *"flags="*"runtime"* ]] \
    || { echo "the exported app lacks the hardened runtime" >&2; exit 1; }
fi
codesign --verify --deep --strict "$OUT/BonView.app"
if [[ -n "${ICLOUD_TEAM:-}" ]]; then
  codesign -d --entitlements - "$OUT/BonView.app" 2>/dev/null | grep -q ubiquity-kvstore-identifier \
    || { echo "the signed app lacks the iCloud key-value storage entitlement" >&2; exit 1; }
  codesign -d --entitlements - "$OUT/BonView.app" 2>/dev/null | grep -q ubiquity-container-identifiers \
    || { echo "the signed app lacks the iCloud Drive container entitlement" >&2; exit 1; }
  [[ -f "$OUT/BonView.app/Contents/embedded.provisionprofile" ]] \
    || { echo "the app has the iCloud entitlement but no provisioning profile (it would not launch)" >&2; exit 1; }
fi
FFV=$(<build/ffmpeg/.version)
[[ -d "$OUT/BonView.app/Contents/Frameworks" ]] || { echo "FFmpeg was not bundled" >&2; exit 1; }
# Checked before notarizing: the release must not go out without the LGPL source.
FFMPEG_SRC="build/ffmpeg-src/ffmpeg-$FFV.tar.xz"
[[ -f "$FFMPEG_SRC" ]] || { echo "missing $FFMPEG_SRC (run scripts/build_ffmpeg.sh)" >&2; exit 1; }

ZIP="BonView-$VERSION-macOS-$ARCH.zip"
if (( ${#NOTARY_ARGS} )); then
  echo "Notarizing (this usually takes a few minutes)…"
  ditto -c -k --keepParent "$OUT/BonView.app" "$OUT/notarize.zip"
  RESULT=$(xcrun notarytool submit "$OUT/notarize.zip" "${NOTARY_ARGS[@]}" --wait --output-format json)
  rm -f "$OUT/notarize.zip"
  STATUS=$(python3 -c 'import json, sys; print(json.load(sys.stdin).get("status", ""))' <<<"$RESULT")
  if [[ "$STATUS" != Accepted ]]; then
    echo "notarization failed: $RESULT" >&2
    SUBMISSION=$(python3 -c 'import json, sys; print(json.load(sys.stdin).get("id", ""))' <<<"$RESULT")
    [[ -n "$SUBMISSION" ]] && xcrun notarytool log "$SUBMISSION" "${NOTARY_ARGS[@]}" >&2
    exit 1
  fi
  xcrun stapler staple "$OUT/BonView.app"
  spctl --assess --type execute -v "$OUT/BonView.app"
fi
ditto -c -k --keepParent "$OUT/BonView.app" "$OUT/$ZIP"
rm -rf "$OUT/BonView.app"
cp "$FFMPEG_SRC" "$OUT/"

cat > "$OUT/FFmpeg-SOURCE.txt" <<EOF
BonView $VERSION (commit $COMMIT) bundles FFmpeg $FFV as dynamic libraries in
BonView.app/Contents/Frameworks, used under the GNU Lesser General Public License 2.1 or later.

- Source: ffmpeg-$FFV.tar.xz in this release (unmodified; also at https://ffmpeg.org/releases/).
- Build settings: scripts/build_ffmpeg.sh and scripts/ffmpeg_common.sh in the BonView source at
  this release's tag
  (https://github.com/shigeya-t/bonview).
- The libraries may be replaced with your own build of the same major versions; re-sign the app
  afterwards (codesign --force --deep --sign - BonView.app); the app is then no longer notarized.
- License text: BonView.app/Contents/Resources/Licenses/FFmpeg/COPYING.LGPLv2.1
EOF

(cd "$OUT" && shasum -a 256 "$ZIP" "ffmpeg-$FFV.tar.xz" FFmpeg-SOURCE.txt > SHA256SUMS.txt)

# Update manifest, served as https://github.com/<repo>/releases/latest/download/<name>: the app compares
# `build` with its own CFBundleVersion, downloads the zip and checks the hash, signature and notarization.
UPDATE_URL=$(/usr/libexec/PlistBuddy -c "Print :BonViewUpdateManifestURL" macOS/Resources/Info.plist)
if (( ${#NOTARY_ARGS} )) && [[ "$UPDATE_URL" == https://github.com/*/releases/latest/download/* ]]; then
  REPO=${${UPDATE_URL#https://github.com/}%%/releases/*}
  BUILD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" macOS/Resources/Info.plist)
  MIN_OS=$(/usr/libexec/PlistBuddy -c "Print :LSMinimumSystemVersion" macOS/Resources/Info.plist)
  VERSION=$VERSION BUILD=$BUILD MIN_OS=$MIN_OS REPO=$REPO ARCH=$ARCH ZIP=$ZIP \
    SHA=$(shasum -a 256 "$OUT/$ZIP" | cut -d' ' -f1) SIZE=$(stat -f %z "$OUT/$ZIP") \
    python3 -c '
import json, os
e = os.environ
tag = "v" + e["VERSION"]
repo = "https://github.com/" + e["REPO"]
print(json.dumps({
    "version": e["VERSION"], "build": int(e["BUILD"]), "minimumSystemVersion": e["MIN_OS"],
    "releaseURL": f"{repo}/releases/tag/{tag}",
    "notesURL": "https://api.github.com/repos/" + e["REPO"] + "/releases/tags/" + tag,
    "downloads": [{"arch": e["ARCH"], "url": f"{repo}/releases/download/{tag}/" + e["ZIP"],
                   "sha256": e["SHA"], "size": int(e["SIZE"])}],
}, indent=2, ensure_ascii=False))' > "$OUT/${UPDATE_URL##*/}"
else
  echo "note: no update manifest (not notarized, or BonViewUpdateManifestURL is not a GitHub latest-release URL)" >&2
fi
ls -l "$OUT"
echo
if [[ "$SIGN_IDENTITY" == "-" ]]; then echo "Signature: ad-hoc (not for distribution)"
elif (( ${#NOTARY_ARGS} )); then echo "Signature: $SIGN_IDENTITY, notarized and stapled"
else echo "Signature: $SIGN_IDENTITY (not notarized)"; fi
echo
echo "To publish (after tagging v$VERSION):"
echo "  gh release create v$VERSION $OUT/* --title \"BonView $VERSION\""
