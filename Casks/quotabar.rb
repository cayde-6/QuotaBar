# Homebrew cask for QuotaBar, served straight from this repository as a tap:
#   brew tap cayde-6/quotabar https://github.com/cayde-6/QuotaBar
#   brew install --cask quotabar
#
# It always installs the newest release (the fixed-name QuotaBar.dmg asset), and the
# app keeps itself current through Sparkle afterwards, so the cask never needs a bump.
cask "quotabar" do
  version :latest
  sha256 :no_check

  url "https://github.com/cayde-6/QuotaBar/releases/latest/download/QuotaBar.dmg"
  name "QuotaBar"
  desc "Menu bar readout of remaining Codex and Claude Code quota"
  homepage "https://github.com/cayde-6/QuotaBar"

  auto_updates true
  depends_on macos: ">= :sonoma"

  app "QuotaBar.app"

  uninstall quit: "com.maximegorov.QuotaBar"

  zap trash: [
    "~/Library/Caches/com.maximegorov.QuotaBar",
    "~/Library/HTTPStorages/com.maximegorov.QuotaBar",
    "~/Library/Preferences/com.maximegorov.QuotaBar.plist",
  ]

  caveats <<~EOS
    QuotaBar is ad-hoc signed and not notarized by Apple. On first launch macOS
    may refuse to open it: open System Settings → Privacy & Security and click
    "Open Anyway" next to the QuotaBar warning. Later updates install in-app.
  EOS
end
