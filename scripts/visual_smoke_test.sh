#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
OUT_DIR="${ROOT_DIR}/smoke-output"
TARGET_APP="/tmp/BorderlineSmokeTarget.app"
BUNDLE_ID="com.borderline.smoketarget"

mkdir -p "${OUT_DIR}"
rm -f "${OUT_DIR}"/*.png

echo "1. Rebuilding Borderline.app..."
pkill -x Borderline 2>/dev/null || true
"${ROOT_DIR}/scripts/bundle.sh" release

echo "2. Building temporary SmokeTarget.app..."
rm -rf "${TARGET_APP}"
mkdir -p "${TARGET_APP}/Contents/MacOS"
swiftc -O "${ROOT_DIR}/tools/SmokeTarget.swift" -o "${TARGET_APP}/Contents/MacOS/SmokeTarget"
cat > "${TARGET_APP}/Contents/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>SmokeTarget</string>
    <key>CFBundleIdentifier</key>
    <string>com.borderline.smoketarget</string>
    <key>CFBundleName</key>
    <string>SmokeTarget</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
EOF

# Save existing appColors so we can restore cleanly after the smoke test.
BACKUP_PLIST="/tmp/borderline-appcolors-backup.plist"
rm -f "${BACKUP_PLIST}"
defaults export com.borderline.app "${BACKUP_PLIST}" 2>/dev/null || true

cleanup() {
    pkill -x SmokeTarget 2>/dev/null || true
    pkill -x Borderline 2>/dev/null || true
    if [[ -f "${BACKUP_PLIST}" ]]; then
        defaults import com.borderline.app "${BACKUP_PLIST}" 2>/dev/null || true
        rm -f "${BACKUP_PLIST}"
    else
        defaults delete com.borderline.app borderline.appColors 2>/dev/null || true
    fi
    rm -rf "${TARGET_APP}"
    sleep 0.3
    open "${ROOT_DIR}/Borderline.app"
}
trap cleanup EXIT

echo "3. Assigning bright green border to ${BUNDLE_ID} and launching Borderline.app..."
defaults write com.borderline.app borderline.isEnabled -bool true
defaults write com.borderline.app borderline.borderWidth -float 3.0
defaults write com.borderline.app borderline.appColors -dict-add "${BUNDLE_ID}" green
open "${ROOT_DIR}/Borderline.app"
sleep 0.8

echo "4. Running figure-8 motion smoke test (captures in ${OUT_DIR})..."
"${TARGET_APP}/Contents/MacOS/SmokeTarget" "${OUT_DIR}"
sleep 0.5

echo "5. Screenshots captured:"
ls -lh "${OUT_DIR}"/*.png
