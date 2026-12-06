#!/bin/bash
# Builds, signs and (optionally) launches Murmur / HoldToDictate.
#
#   ./build.sh          build + sign
#   ./build.sh run      build + sign + relaunch
#
# SIGNING: macOS ties your Accessibility / Microphone / Speech permissions to the
# app's code signature. An "ad-hoc" signature changes on EVERY build, so macOS
# silently forgets the permission and text stops being inserted. We sign with a
# stable identity instead so you only grant permissions once.
#   - Put a certificate hash/name in .sign-identity, or export SIGN_IDENTITY, or
#   - we auto-pick the first "Apple Development" certificate in your keychain.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="HoldToDictate"
APP_BUNDLE="${SCRIPT_DIR}/${APP_NAME}.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"
CACHE=/tmp/holdtodictate-module-cache

echo "Building ${APP_NAME}.app..."
rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}" "${CACHE}"

# Every Swift file in Sources/ (so a new file can never be forgotten again).
SOURCES=()
while IFS= read -r f; do SOURCES+=("$f"); done < <(find "${SCRIPT_DIR}/Sources" -name '*.swift' | sort)

CLANG_MODULE_CACHE_PATH="${CACHE}" swiftc \
  -module-cache-path "${CACHE}" \
  -swift-version 5 \
  -O \
  "${SOURCES[@]}" \
  -framework AppKit \
  -framework SwiftUI \
  -framework Combine \
  -framework AVFoundation \
  -framework Speech \
  -framework Carbon \
  -framework CoreGraphics \
  -framework ApplicationServices \
  -o "${MACOS_DIR}/${APP_NAME}"

cat > "${CONTENTS_DIR}/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>HoldToDictate</string>
    <key>CFBundleIdentifier</key>
    <string>com.local.HoldToDictate</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Murmur</string>
    <key>CFBundleDisplayName</key>
    <string>Murmur</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.1</string>
    <key>CFBundleVersion</key>
    <string>2</string>
    <key>LSMinimumSystemVersion</key>
    <string>26.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSMicrophoneUsageDescription</key>
    <string>Murmur listens through your microphone only while you hold or tap your dictation key.</string>
    <key>NSSpeechRecognitionUsageDescription</key>
    <string>Murmur uses Apple Speech Recognition to turn what you say into text.</string>
</dict>
</plist>
EOF

# ---- pick a signing identity -------------------------------------------------
IDENTITY="${SIGN_IDENTITY:-}"
if [ -z "${IDENTITY}" ] && [ -f "${SCRIPT_DIR}/.sign-identity" ]; then
  IDENTITY="$(tr -d '[:space:]' < "${SCRIPT_DIR}/.sign-identity")"
fi
if [ -z "${IDENTITY}" ]; then
  IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk '/Apple Development/ {print $2; exit}')"
fi

if [ -n "${IDENTITY}" ]; then
  codesign --force --deep --sign "${IDENTITY}" "${APP_BUNDLE}"
  echo "Signed with stable identity ${IDENTITY} (permissions will survive rebuilds)."
else
  codesign --force --deep --sign - "${APP_BUNDLE}"
  echo "WARNING: no signing certificate found — using ad-hoc signature."
  echo "         macOS will forget Accessibility permission after every rebuild."
fi

echo "Built: ${APP_BUNDLE}"

if [ "${1:-}" = "run" ]; then
  pkill -x "${APP_NAME}" 2>/dev/null || true
  sleep 0.4
  open "${APP_BUNDLE}"
  echo "Launched."
fi
