#!/bin/bash
# Builds NotchBlack.app next to this script.
# Needs Apple's command line tools: run `xcode-select --install` once if swiftc is missing.
set -euo pipefail
cd "$(dirname "$0")"

if ! command -v swiftc >/dev/null; then
    echo "swiftc not found. Run: xcode-select --install" >&2
    exit 1
fi

APP="NotchBlack.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"

swiftc -O Sources/*.swift -o "$APP/Contents/MacOS/NotchBlack"

# Make the app icon from docs/icon.png (1024x1024) using the macOS sips and iconutil tools.
mkdir -p "$APP/Contents/Resources"
ICONSET="$(mktemp -d)/AppIcon.iconset"
mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
    sips -z $size $size docs/icon.png --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
    sips -z $((size * 2)) $((size * 2)) docs/icon.png --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>local.notchblack</string>
    <key>CFBundleName</key><string>NotchBlack</string>
    <key>CFBundleExecutable</key><string>NotchBlack</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSUIElement</key><true/>
</dict>
</plist>
EOF

# A stable signing identity keeps the Accessibility grant across rebuilds; an ad-hoc
# signature changes with every build, and macOS then ignores the old grant.
# Set NOTCHBLACK_SIGN_IDENTITY to choose one; otherwise the first code-signing identity is used.
IDENTITY="${NOTCHBLACK_SIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' 'NF>1{print $2; exit}')}"
if [ -n "$IDENTITY" ]; then
    codesign --force --sign "$IDENTITY" "$APP"
    echo "Signed with: $IDENTITY"
else
    codesign --force --sign - "$APP"
    echo "Signed ad-hoc: grant Accessibility again after each rebuild (menu: Accessibility, click to fix)."
fi
echo "Built $APP"
