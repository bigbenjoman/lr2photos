#!/bin/zsh
# Builds build/lr2photos.app. macOS only grants Photos access to a signed app bundle with a usage description.
# Signs with SIGN_IDENTITY if set, otherwise ad hoc (macOS may then ask for access again after each rebuild).
set -e
cd "${0:A:h}/.."
flags=(-c release); [[ $(xcode-select -p) == */CommandLineTools ]] && flags+=(--build-system native)
swift build $flags --product lr2photos
app=build/lr2photos.app; mkdir -p $app/Contents/MacOS
cp "$(swift build $flags --show-bin-path 2>/dev/null)/lr2photos" $app/Contents/MacOS/lr2photos
cat > $app/Contents/Info.plist <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.lr2photos.cli</string>
<key>CFBundleName</key><string>lr2photos</string>
<key>CFBundleExecutable</key><string>lr2photos</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
<key>NSPhotoLibraryUsageDescription</key><string>lr2photos adds your Lightroom photos to Apple Photos and checks them against the originals.</string>
</dict></plist>
P
codesign --force --sign "${SIGN_IDENTITY:--}" $app
echo "built $app"
