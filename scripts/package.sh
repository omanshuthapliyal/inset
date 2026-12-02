#!/bin/bash
# Produce a distributable universal DMG in ./dist.
# After publishing it as a GitHub release, run scripts/update-tap.sh to update Homebrew.
#
#   scripts/package.sh
#
# Optional notarization (requires a paid Apple Developer account):
#   SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)"
#   NOTARY_PROFILE="inset"   # created once with:
#                            #   xcrun notarytool store-credentials inset --apple-id ... --team-id ...
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$(pwd)"
APP_NAME="Inset"
VERSION="$(tr -d '[:space:]' < VERSION)"
DIST="$ROOT/dist"
DMG="$DIST/$APP_NAME-$VERSION.dmg"
GITHUB_REPO="${GITHUB_REPO:-OWNER/inset}"

./build.sh --universal --no-install

echo "==> Creating DMG"
rm -rf "$DIST"
mkdir -p "$DIST/stage"
ditto "build/$APP_NAME.app" "$DIST/stage/$APP_NAME.app"
ln -s /Applications "$DIST/stage/Applications"
hdiutil create -quiet -volname "$APP_NAME $VERSION" -srcfolder "$DIST/stage" -ov -format UDZO -fs HFS+ "$DMG"
rm -rf "$DIST/stage"

if [[ -n "${SIGN_IDENTITY:-}" && "$SIGN_IDENTITY" != "-" ]]; then
  echo "==> Signing DMG"
  codesign --force --sign "$SIGN_IDENTITY" --timestamp "$DMG"
fi

if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  echo "==> Notarizing (this can take a few minutes)"
  xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$DMG"
  NOTARIZED=1
else
  NOTARIZED=0
fi

SHA="$(shasum -a 256 "$DMG" | cut -d' ' -f1)"

echo "==> Done"
echo "    $DMG ($(du -h "$DMG" | cut -f1), sha256 $SHA)"
[[ $NOTARIZED -eq 0 ]] && echo "    (not notarized: set SIGN_IDENTITY and NOTARY_PROFILE to notarize)"
exit 0
