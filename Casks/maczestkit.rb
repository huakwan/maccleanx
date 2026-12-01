cask "maczestkit" do
  version "1.1.2"
  # Run ./scripts/build-dmg.sh --update-cask before publishing a release to pin the DMG sha256.
  sha256 "37240e61460f5563ccb19a304c641871efc6d40c4992f3b2e459777573c7414f"

  url "https://github.com/huakwan/maczestkit/releases/download/v#{version}/MacZestKit-#{version}.dmg"
  name "MacZestKit"
  desc "Native macOS utility for cleaning system junk and uninstalling applications"
  homepage "https://github.com/huakwan/maczestkit"

  depends_on macos: ">= :sonoma"

  app "MacZestKit.app"

  postflight do
    system_command "/usr/bin/xattr",
                   args: ["-dr", "com.apple.quarantine", "#{appdir}/MacZestKit.app"],
                   must_succeed: false
  end

  zap trash: [
    "~/Library/Preferences/com.huakwan.maczestkit.plist",
    "~/Library/Saved Application State/com.huakwan.maczestkit.savedState",
  ]

  caveats <<~EOS
    If macOS Gatekeeper blocks the first launch, run:
      xattr -cr /Applications/MacZestKit.app
    or open System Settings -> Privacy & Security -> Open Anyway.
  EOS
end
