#!/usr/bin/env bash
# Builds a universal Typewright.app and packages it into a DMG in dist/.
# Signed with Developer ID when TYPEWRIGHT_SIGN_IDENTITY is set, ad-hoc otherwise.
# Notarized when TYPEWRIGHT_NOTARY_APPLE_ID, TYPEWRIGHT_NOTARY_PASSWORD and TYPEWRIGHT_NOTARY_TEAM are set too,
# or locally with a `notarytool store-credentials` profile named in TYPEWRIGHT_NOTARY_PROFILE.
# Usage: build-macApp.sh <version> [build-number]
set -euo pipefail
version=$1
build=${2:-1}
root=$(cd "$(dirname "$0")/.." && pwd)
dd="$root/.build/release"

xcodebuild -project "$root/macApp/Typewright.xcodeproj" -scheme Typewright -configuration Release \
  -derivedDataPath "$dd" -destination 'generic/platform=macOS' \
  ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO \
  MARKETING_VERSION="$version" CURRENT_PROJECT_VERSION="$build" \
  CODE_SIGN_IDENTITY=- build

mkdir -p "$root/dist"
app="$dd/Build/Products/Release/Typewright.app"
zip="${RUNNER_TEMP:-$root/dist}/Typewright-$version.zip"
dmg="$root/dist/Typewright-$version-macos.dmg"
rm -f "$zip" "$dmg"
# Extensions are signed on their own first: they need their sandbox entitlements, which --deep would drop.
appex="$app/Contents/PlugIns/TypewrightQuickLook.appex"
appex_entitlements="$root/macApp/Resources/QuickLook.entitlements"

if [ -n "${TYPEWRIGHT_SIGN_IDENTITY:-}" ]; then
  # A dedicated keychain (TYPEWRIGHT_SIGN_KEYCHAIN) avoids the login keychain's access prompts.
  codesign --force --options runtime --timestamp --entitlements "$appex_entitlements" \
    ${TYPEWRIGHT_SIGN_KEYCHAIN:+--keychain "$TYPEWRIGHT_SIGN_KEYCHAIN"} --sign "$TYPEWRIGHT_SIGN_IDENTITY" "$appex"
  codesign --force --options runtime --timestamp \
    ${TYPEWRIGHT_SIGN_KEYCHAIN:+--keychain "$TYPEWRIGHT_SIGN_KEYCHAIN"} --sign "$TYPEWRIGHT_SIGN_IDENTITY" "$app"
  if [ -n "${TYPEWRIGHT_NOTARY_APPLE_ID:-}" ] || [ -n "${TYPEWRIGHT_NOTARY_PROFILE:-}" ]; then
    ditto -c -k --keepParent "$app" "$zip"
    if [ -n "${TYPEWRIGHT_NOTARY_PROFILE:-}" ]; then
      xcrun notarytool submit "$zip" --keychain-profile "$TYPEWRIGHT_NOTARY_PROFILE" --wait >&2
    else
      xcrun notarytool submit "$zip" --apple-id "$TYPEWRIGHT_NOTARY_APPLE_ID" --password "$TYPEWRIGHT_NOTARY_PASSWORD" \
        --team-id "$TYPEWRIGHT_NOTARY_TEAM" --wait >&2
    fi
    xcrun stapler staple "$app" >&2
    rm -f "$zip"
    spctl --assess --type execute --verbose "$app" >&2
  fi
  codesign --verify --strict --verbose=2 "$app" >&2
else
  echo "warning: ad-hoc signing; Gatekeeper blocks this build on other Macs" >&2
  codesign --force --sign - --options runtime --entitlements "$appex_entitlements" "$appex"
  codesign --force --sign - --options runtime "$app"
fi

hdiutil create -volname Typewright -srcfolder "$app" -ov -format UDZO "$dmg" >/dev/null
shasum -a 256 "$dmg" | cut -d' ' -f1
