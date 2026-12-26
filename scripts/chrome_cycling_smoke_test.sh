#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
OUT_DIR="${ROOT_DIR}/smoke-output"
BIN="/tmp/borderline-chrome-cycle-smoke"

mkdir -p "${OUT_DIR}"
rm -f "${OUT_DIR}"/chrome-*.png

echo "1. Rebuilding Borderline.app..."
pkill -x Borderline 2>/dev/null || true
"${ROOT_DIR}/scripts/bundle.sh" release

echo "2. Compiling ChromeCycleSmoke..."
swiftc -O "${ROOT_DIR}/tools/ChromeCycleSmoke.swift" -o "${BIN}"

# Save user defaults so borderWidth/isEnabled are restored afterwards.
BACKUP_PLIST="/tmp/borderline-chrome-smoke-backup.plist"
rm -f "${BACKUP_PLIST}"
defaults export com.borderline.app "${BACKUP_PLIST}" 2>/dev/null || true

cleanup() {
    rm -f "${BIN}"
    pkill -x Borderline 2>/dev/null || true
    if [[ -f "${BACKUP_PLIST}" ]]; then
        defaults import com.borderline.app "${BACKUP_PLIST}" 2>/dev/null || true
        rm -f "${BACKUP_PLIST}"
    fi
    sleep 0.3
    open "${ROOT_DIR}/Borderline.app"
}
trap cleanup EXIT

echo "3. Launching Borderline.app (3px border for clear visibility)..."
defaults write com.borderline.app borderline.isEnabled -bool true
defaults write com.borderline.app borderline.borderWidth -float 3.0
open "${ROOT_DIR}/Borderline.app"
sleep 0.8

echo "4. Running 3-Chrome-window cycling smoke test..."
"${BIN}" "${OUT_DIR}"

echo "5. Screenshots captured:"
ls -lh "${OUT_DIR}"/chrome-*.png
