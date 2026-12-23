#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
SKILL_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
BIN_DIR="$SKILL_DIR/bin"
APP_DIR="$BIN_DIR/LivePhotoImporter.app"
MACOS_DIR="$APP_DIR/Contents/MacOS"

mkdir -p "$BIN_DIR" "$MACOS_DIR"

echo "[1/3] Compiling frames_to_live..."
swiftc -O "$SCRIPT_DIR/frames_to_live.swift" -o "$BIN_DIR/frames_to_live"

echo "[2/3] Compiling video_to_live..."
swiftc -O "$SCRIPT_DIR/video_to_live.swift" -o "$BIN_DIR/video_to_live"

echo "[3/3] Building & signing LivePhotoImporter.app (PhotoKit)..."
cat > "$APP_DIR/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key>
  <string>LivePhotoImporter</string>
  <key>CFBundleIdentifier</key>
  <string>com.joycejin.livepostcard.importer</string>
  <key>CFBundleName</key>
  <string>Live明信片导入助手</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>1.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSPhotoLibraryAddUsageDescription</key>
  <string>将生成的动态实况明信片（Live Photo）导入您的「照片」图库。</string>
  <key>NSPhotoLibraryUsageDescription</key>
  <string>将生成的动态实况明信片（Live Photo）导入您的「照片」图库。</string>
</dict>
</plist>
PLIST

swiftc -O "$SCRIPT_DIR/photo_importer.swift" -o "$MACOS_DIR/LivePhotoImporter"
codesign --force --deep --sign - "$APP_DIR"

echo "Done! Binaries ready in: $BIN_DIR"
