#!/bin/bash
# Produce a distributable universal DMG plus a Homebrew cask (both in ./dist).
#
#   scripts/package.sh
#
# Optional notarization (requires a paid Apple Developer account):
#   SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)"
#   NOTARY_PROFILE="inset"   # created once with:
#                            #   xcrun notarytool store-credentials inset --apple-id ... --team-id ...
#   GITHUB_REPO="you/inset"  # used for the cask download URL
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

BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "build/$APP_NAME.app/Contents/Info.plist")"
CASK_FILE="$DIST/inset.rb"
SHA="$(shasum -a 256 "$DMG" | cut -d' ' -f1)"
echo "==> Writing Homebrew cask"
cat > "$CASK_FILE" <<CASK
cask "inset" do
  version "$VERSION"
  sha256 "$SHA"

  url "https://github.com/$GITHUB_REPO/releases/download/v#{version}/$APP_NAME-#{version}.dmg"
  name "$APP_NAME"
  desc "Tiny native floating YouTube player that stays above full-screen apps"
  homepage "https://github.com/$GITHUB_REPO"

  depends_on macos: ">= :ventura"

  app "$APP_NAME.app"
  binary "#{appdir}/$APP_NAME.app/Contents/MacOS/$APP_NAME", target: "inset"

  uninstall quit: "$BUNDLE_ID"

  zap trash: [
    "~/Library/Preferences/$BUNDLE_ID.plist",
    "~/Library/WebKit/$BUNDLE_ID",
    "~/Library/Caches/$BUNDLE_ID",
  ]
CASK
if [[ $NOTARIZED -eq 0 ]]; then
  cat >> "$CASK_FILE" <<'CASK'

  caveats <<~EOS
    This build is not notarized. If macOS blocks the first launch, run:
      xattr -dr com.apple.quarantine /Applications/Inset.app
  EOS
CASK
fi
echo "end" >> "$CASK_FILE"

echo "==> Done"
echo "    $DMG ($(du -h "$DMG" | cut -f1), sha256 $SHA)"
echo "    $CASK_FILE"
[[ $NOTARIZED -eq 0 ]] && echo "    (not notarized: set SIGN_IDENTITY and NOTARY_PROFILE to notarize)"
exit 0
