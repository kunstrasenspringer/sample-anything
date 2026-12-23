#!/bin/zsh
# Builds "build/Sample Anything.app". Pass --install to copy it to /Applications.
set -euo pipefail
cd "${0:A:h}"

swift build -c release
APP="build/Sample Anything.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/SampleAnything" "$APP/Contents/MacOS/"
cp Info.plist "$APP/Contents/"
cp AppIcon.icns "$APP/Contents/Resources/"
codesign --force --sign "${SIGN_IDENTITY:--}" "$APP"
echo "Built $APP"

if [[ "${1:-}" == "--install" ]]; then
    ditto "$APP" "/Applications/Sample Anything.app"
    echo "Installed to /Applications"
fi
