cask "inset" do
  version "1.1.3"
  sha256 "ea2ea18f9ed4f97c4dd4b120f3e716a4a43c9d2cdf56e67074b531b111c0129b"

  url "https://github.com/omanshuthapliyal/inset/releases/download/v#{version}/Inset-#{version}.dmg"
  name "Inset"
  desc "Floating YouTube player that stays above full-screen apps"
  homepage "https://github.com/omanshuthapliyal/inset"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on macos: :ventura

  app "Inset.app"
  binary "#{appdir}/Inset.app/Contents/MacOS/Inset", target: "inset"

  # Releases are ad-hoc signed, not notarized. Without this, Gatekeeper blocks the
  # first launch of an app downloaded by Homebrew.
  postflight_steps do
    run "/usr/bin/xattr", args: ["-dr", "com.apple.quarantine", "{{appdir}}/Inset.app"]
  end

  uninstall quit: "com.omanshuthapliyal.inset"

  zap trash: [
    "~/Library/Caches/com.omanshuthapliyal.inset",
    "~/Library/HTTPStorages/com.omanshuthapliyal.inset",
    "~/Library/HTTPStorages/com.omanshuthapliyal.inset.binarycookies",
    "~/Library/Logs/Inset-debug.log",
    "~/Library/Preferences/com.omanshuthapliyal.inset.plist",
    "~/Library/WebKit/com.omanshuthapliyal.inset",
  ]
end
