#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="${VERSION:-1.3.1}"
BUILD_NUMBER="${BUILD_NUMBER:-20261212}"
SIGN_IDENTITY="${DEVELOPER_ID_IDENTITY:--}"
OUT_DIR="${ROOT_DIR}/build"
APP_BUNDLE="${OUT_DIR}/RulvoMac.app"

echo "==> Building RulvoMac & rulvo-mcp release binaries with SwiftPM..."
cd "${ROOT_DIR}"
swift build -c release --arch arm64

BIN_DIR="${ROOT_DIR}/.build/arm64-apple-macosx/release"
if [[ ! -f "${BIN_DIR}/RulvoMac" ]]; then
  BIN_DIR="$(swift build -c release --show-bin-path)"
fi

echo "==> Assembling ${APP_BUNDLE}..."
rm -rf "${APP_BUNDLE}"
mkdir -p "${APP_BUNDLE}/Contents/MacOS" "${APP_BUNDLE}/Contents/Resources" "${APP_BUNDLE}/Contents/Helpers"
cp "${BIN_DIR}/RulvoMac" "${APP_BUNDLE}/Contents/MacOS/RulvoMac"
chmod +x "${APP_BUNDLE}/Contents/MacOS/RulvoMac"
if [[ -f "${BIN_DIR}/rulvo-mcp" ]]; then
  cp "${BIN_DIR}/rulvo-mcp" "${APP_BUNDLE}/Contents/Helpers/rulvo-mcp"
  chmod +x "${APP_BUNDLE}/Contents/Helpers/rulvo-mcp"
fi

if [[ -f "${ROOT_DIR}/Resources/RulvoMac.icns" ]]; then
  cp "${ROOT_DIR}/Resources/RulvoMac.icns" "${APP_BUNDLE}/Contents/Resources/RulvoMac.icns"
fi

cat > "${APP_BUNDLE}/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>zh-Hans</string>
    <key>CFBundleDisplayName</key><string>格律应用屏蔽</string>
    <key>CFBundleExecutable</key><string>RulvoMac</string>
    <key>CFBundleIconFile</key><string>RulvoMac</string>
    <key>CFBundleIdentifier</key><string>com.hengshuimode.simulator.mac</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleName</key><string>RulvoMac</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>${VERSION}</string>
    <key>CFBundleVersion</key><string>${BUILD_NUMBER}</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSUIElement</key><true/>
    <key>NSAppleEventsUsageDescription</key><string>格律应用屏蔽需要控制受支持的浏览器，以便在严格专注时段自动关闭黑名单网站的标签页。</string>
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeRole</key><string>Editor</string>
            <key>CFBundleURLName</key><string>com.hengshuimode.simulator.mac.restrictions</string>
            <key>CFBundleURLSchemes</key><array><string>rulvo-mac-restrictions</string></array>
        </dict>
    </array>
</dict>
</plist>
PLIST

echo "==> Signing app bundle (identity: ${SIGN_IDENTITY})..."
if [[ "${SIGN_IDENTITY}" == "-" ]]; then
  codesign --force --deep --sign - "${APP_BUNDLE}"
else
  codesign --force --deep --options runtime --timestamp \
    --entitlements "${ROOT_DIR}/Resources/RulvoMac.entitlements" \
    --sign "${SIGN_IDENTITY}" \
    "${APP_BUNDLE}"
fi

echo "==> Built: ${APP_BUNDLE}"
