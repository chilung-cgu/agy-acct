cask "agy-acct" do
  version "0.3.0"
  sha256 :no_check # Pin with ./scripts/update-cask.sh 0.3.0 after packaging

  url "https://github.com/chilung-cgu/agy-acct/releases/download/v#{version}/AgyAcct-v#{version}-macos-universal.zip"
  name "AgyAcct"
  desc "Multi-account switcher CLI and menu bar app for Antigravity"
  homepage "https://github.com/chilung-cgu/agy-acct"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on macos: ">= :sonoma"

  app "AgyAcct.app"
  binary "#{appdir}/AgyAcct.app/Contents/Resources/agy-acct"

  uninstall quit: "io.github.agy-acct.app"

  zap trash: [
    "~/Library/Preferences/io.github.agy-acct.app.plist",
    "~/.cache/agy-acct",
  ]

  caveats <<~EOS
    AgyAcct.app is ad-hoc signed without paid Apple Developer notarization.
    On first launch, macOS Gatekeeper may block the downloaded app unless you
    either install with `--no-quarantine`:
      brew install --cask --no-quarantine chilung-cgu/tap/agy-acct
    or clear the quarantine attribute once after installation:
      xattr -dr com.apple.quarantine "#{appdir}/AgyAcct.app"

    This cask installs BOTH the macOS Menu Bar App (`AgyAcct.app`) and the
    `agy-acct` CLI on your PATH. `brew uninstall --zap` removes cached quota
    and stats files plus app preferences, while leaving saved credentials in
    `~/.gemini/antigravity-cli/accounts/` and `~/.config/agy-acct/` untouched.
  EOS
end
