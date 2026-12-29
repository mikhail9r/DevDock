#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

mkdir -p .build/release-app
binary="$PWD/.build/release-app/DevDock"
sdk="$(xcrun --sdk macosx --show-sdk-path)"
xcrun --sdk macosx swiftc -parse-as-library -swift-version 6 -O -whole-module-optimization \
    -sdk "$sdk" -target "$(uname -m)-apple-macosx14.0" -module-name DevDock \
    Sources/DevDock/*.swift -o "$binary"
otool -l "$binary" | awk '$1 == "sdk" && $2 >= 26 { modern = 1 } END { exit !modern }' || {
    echo "Для сборки DevDock необходим macOS SDK 26 или новее." >&2
    exit 1
}
app="$PWD/build/DevDock.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -m 755 "$binary" "$app/Contents/MacOS/DevDock"

plist="$app/Contents/Info.plist"
cat > "$plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>DevDock</string>
    <key>CFBundleIdentifier</key><string>app.devdock.mac</string>
    <key>CFBundleName</key><string>DevDock</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.1</string>
    <key>CFBundleVersion</key><string>3</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
    <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST

cp Resources/DevDockFolder.icns Resources/MenuMark.png "$app/Contents/Resources/"
plutil -insert CFBundleIconFile -string DevDockFolder.icns "$plist"

codesign --force --sign - "$app"
codesign --verify --strict "$app"
touch "$app"
printf '%s\n' "$app"
