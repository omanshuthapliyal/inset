#!/bin/bash
# Point the Homebrew cask (Casks/inset.rb in this repo, which doubles as the tap) at a published release.
#
#   scripts/update-tap.sh [version] [--push]
#
# Downloads the release DMG from GitHub (the checksum must match the file users
# will download, which differs from a local build), writes Casks/inset.rb,
# checks it with `brew style`, and commits. --push also pushes.
#
# Env: TAP_DIR      repo holding Casks/ (default: this repo)
#      GITHUB_REPO  owner/repo of the app (default: omanshuthapliyal/inset)
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$(pwd)"
VERSION="$(tr -d '[:space:]' < VERSION)"
PUSH=0
for arg in "$@"; do
  case "$arg" in
    --push) PUSH=1 ;;
    v*|[0-9]*) VERSION="${arg#v}" ;;
    *) echo "unknown option: $arg" >&2; exit 64 ;;
  esac
done

GITHUB_REPO="${GITHUB_REPO:-omanshuthapliyal/inset}"
TAP_DIR="${TAP_DIR:-$ROOT}"
APP_NAME="Inset"
BUNDLE_ID="$(sed -n 's/^BUNDLE_ID="\([^"]*\)".*/\1/p' build.sh)"
URL="https://github.com/$GITHUB_REPO/releases/download/v$VERSION/$APP_NAME-$VERSION.dmg"

[[ -d "$TAP_DIR/.git" ]] || { echo "tap checkout not found at $TAP_DIR (set TAP_DIR)" >&2; exit 1; }
[[ -n "$BUNDLE_ID" ]] || { echo "could not read BUNDLE_ID from build.sh" >&2; exit 1; }

echo "==> Downloading $URL"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
curl -fsSL -o "$TMP/app.dmg" "$URL"
SHA="$(shasum -a 256 "$TMP/app.dmg" | cut -d' ' -f1)"
echo "    sha256 $SHA"

mkdir -p "$TAP_DIR/Casks"
cat > "$TAP_DIR/Casks/inset.rb" <<CASK
cask "inset" do
  version "$VERSION"
  sha256 "$SHA"

  url "https://github.com/$GITHUB_REPO/releases/download/v#{version}/$APP_NAME-#{version}.dmg"
  name "$APP_NAME"
  desc "Floating YouTube player that stays above full-screen apps"
  homepage "https://github.com/$GITHUB_REPO"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on macos: :ventura

  app "$APP_NAME.app"
  binary "#{appdir}/$APP_NAME.app/Contents/MacOS/$APP_NAME", target: "inset"

  # Releases are ad-hoc signed, not notarized. Without this, Gatekeeper blocks the
  # first launch of an app downloaded by Homebrew.
  postflight_steps do
    run "/usr/bin/xattr", args: ["-dr", "com.apple.quarantine", "{{appdir}}/$APP_NAME.app"]
  end

  uninstall quit: "$BUNDLE_ID"

  zap trash: [
    "~/Library/Caches/$BUNDLE_ID",
    "~/Library/HTTPStorages/$BUNDLE_ID",
    "~/Library/HTTPStorages/$BUNDLE_ID.binarycookies",
    "~/Library/Logs/$APP_NAME-debug.log",
    "~/Library/Preferences/$BUNDLE_ID.plist",
    "~/Library/WebKit/$BUNDLE_ID",
  ]
end
CASK

if command -v brew >/dev/null; then
  echo "==> brew style"
  brew style "$TAP_DIR/Casks/inset.rb" || echo "    warning: brew style failed or is unavailable; check the cask with: brew audit --cask omanshuthapliyal/inset/inset"
fi

cd "$TAP_DIR"
git add Casks/inset.rb
if git diff --cached --quiet; then
  echo "==> Cask already at $VERSION, nothing to commit"
else
  git commit -q -m "Homebrew cask: inset $VERSION"
  echo "==> Committed inset $VERSION in $TAP_DIR"
fi
if [[ $PUSH -eq 1 ]]; then
  git push origin HEAD
else
  echo "    push with: git -C \"$TAP_DIR\" push"
fi
