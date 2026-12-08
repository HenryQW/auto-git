# The cask for HenryQW/homebrew-tap. The release workflow fills in the version and the SHA-256 and commits it to the tap as
# Casks/auto-git.rb.
cask "auto-git" do
  version "@VERSION@"
  sha256 "@SHA256@"

  url "https://github.com/HenryQW/auto-git/releases/download/v#{version}/AutoGit.dmg"
  name "Auto Git"
  desc "Approves and merges GitHub pull requests on a timer"
  homepage "https://github.com/HenryQW/auto-git"

  # The app updates itself with Sparkle, so brew upgrade leaves it alone unless --greedy.
  auto_updates true
  # The runner builds for Apple silicon only.
  depends_on arch: :arm64
  depends_on macos: :sonoma

  app "Auto Git.app"

  # The app has no Developer ID, so macOS calls a quarantined copy damaged.
  postflight do
    system_command "/usr/bin/xattr", args: ["-dr", "com.apple.quarantine", "#{appdir}/Auto Git.app"]
  end

  # Only the files the app writes.
  zap trash: [
    "~/.config/auto-git",
    "~/Library/Application Support/Auto Git",
    "~/Library/Logs/auto-git.log",
    "~/Library/Preferences/com.henryqw.auto-git.plist",
  ]
end
