cask "maczestkit" do
  version "1.1.1"
  # Run ./scripts/build-dmg.sh --update-cask before publishing a release to pin the DMG sha256.
  sha256 "ebca82921a12b70e9b663e234cb638a5ef216348b29455fa7fa71a1b0f68e5c9"

  url "https://github.com/huakwan/maczestkit/releases/download/v#{version}/MacZestKit-#{version}.dmg"
  name "MacZestKit"
  desc "Native macOS utility for cleaning system junk and uninstalling applications"
  homepage "https://github.com/huakwan/maczestkit"

  depends_on macos: ">= :sonoma"

  app "MacZestKit.app"

  zap trash: [
    "~/Library/Preferences/com.huakwan.maczestkit.plist",
    "~/Library/Saved Application State/com.huakwan.maczestkit.savedState",
  ]

  caveats <<~EOS
    If you installed without --no-quarantine and macOS Gatekeeper blocks first launch, run:
      xattr -cr /Applications/MacZestKit.app
    or install/upgrade with:
      brew install --cask --no-quarantine huakwan/maczestkit/maczestkit
  EOS
end
