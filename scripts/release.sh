#!/bin/bash
# scripts/release.sh <version> : build a release zip + Homebrew cask (nothing is uploaded).
set -euo pipefail
VERSION="${1:?usage: scripts/release.sh 0.1.0}"
OWNER="${GHOSTWIRE_OWNER:-Nabwinsaud}"
cd "$(dirname "$0")/.."

sed -i '' "s|<key>CFBundleShortVersionString</key><string>[^<]*</string>|<key>CFBundleShortVersionString</key><string>$VERSION</string>|" scripts/build-app.sh
swift run ghostwire-selftest
scripts/build-app.sh release

mkdir -p dist
ZIP="dist/Ghostwire-$VERSION.zip"
rm -f "$ZIP"
ditto -c -k --keepParent build/Ghostwire.app "$ZIP"   # ditto keeps the code signature intact
SHA=$(shasum -a 256 "$ZIP" | cut -d' ' -f1)

mkdir -p dist/tap/Casks
cat > dist/tap/Casks/ghostwire.rb <<CASK
cask "ghostwire" do
  version "$VERSION"
  sha256 "$SHA"

  url "https://github.com/$OWNER/ghostwire/releases/download/v#{version}/Ghostwire-#{version}.zip"
  name "Ghostwire"
  desc "Local HTTPS intercepting proxy for web security testing"
  homepage "https://github.com/$OWNER/ghostwire"

  depends_on macos: ">= :sonoma"

  app "Ghostwire.app"

  caveats <<~EOS
    Ghostwire is not notarized yet. On first launch macOS will block it:
    open System Settings > Privacy & Security and click "Open Anyway".
  EOS

  zap trash: [
    "~/Library/Application Support/Ghostwire",
    "~/Library/Preferences/app.ghostwire.plist",
  ]
end
CASK
echo "Release ready: $ZIP  sha256 $SHA"
