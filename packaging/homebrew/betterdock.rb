# Goes in github.com/Henriqueprodr/homebrew-tap/Casks/betterdock.rb
# After a release: set version and sha256 (from SHA256SUMS.txt on the release).
cask "betterdock" do
  version "0.1.0"
  sha256 :no_check # replace with the release zip's SHA-256

  url "https://github.com/Henriqueprodr/BetterDock/releases/download/v#{version}/BetterDock-#{version}.zip"
  name "BetterDock"
  desc "Mac dock with widgets, modes and window previews"
  homepage "https://github.com/Henriqueprodr/BetterDock"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on macos: ">= :sonoma"

  app "BetterDock.app"
  binary "#{appdir}/BetterDock.app/Contents/MacOS/BetterDock", target: "betterdock"

  # Ad-hoc signed, not notarized: strip quarantine so it opens without the Gatekeeper prompt.
  postflight do
    system_command "/usr/bin/xattr", args: ["-dr", "com.apple.quarantine", "#{appdir}/BetterDock.app"]
  end

  uninstall quit: "io.github.henriqueprodr.betterdock"

  zap trash: [
    "~/Library/Application Support/BetterDock",
    "~/Library/Preferences/io.github.henriqueprodr.betterdock.plist",
    "~/Library/Caches/io.github.henriqueprodr.betterdock",
    "~/Library/HTTPStorages/io.github.henriqueprodr.betterdock",
  ]
end
