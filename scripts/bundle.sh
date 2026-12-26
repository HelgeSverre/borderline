#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="Borderline"
APP_BUNDLE="${ROOT_DIR}/${APP_NAME}.app"
VERSION="$(cat "${ROOT_DIR}/VERSION" 2>/dev/null || echo "0.1.0")"
BUILD="$(git -C "${ROOT_DIR}" rev-list --count HEAD 2>/dev/null || echo 1)"
MODE="${1:-release}"

cd "${ROOT_DIR}"
rm -rf "${APP_BUNDLE}"
mkdir -p "${APP_BUNDLE}/Contents/MacOS" "${APP_BUNDLE}/Contents/Resources"

if [[ -f "${ROOT_DIR}/assets/AppIcon.png" ]]; then
    ICONSET="$(mktemp -d)/AppIcon.iconset"
    mkdir -p "${ICONSET}"
    for size in 16 32 128 256 512; do
        sips -z "${size}" "${size}" "${ROOT_DIR}/assets/AppIcon.png" --out "${ICONSET}/icon_${size}x${size}.png" >/dev/null
        sips -z "$((size * 2))" "$((size * 2))" "${ROOT_DIR}/assets/AppIcon.png" --out "${ICONSET}/icon_${size}x${size}@2x.png" >/dev/null
    done
    iconutil -c icns "${ICONSET}" -o "${APP_BUNDLE}/Contents/Resources/AppIcon.icns"
    rm -rf "$(dirname "${ICONSET}")"
fi

if [[ "${MODE}" == "--universal" ]]; then
    echo "Building ${APP_NAME} ${VERSION} (build ${BUILD}, universal release)..."
    swift build -c release --arch arm64
    swift build -c release --arch x86_64
    ARM_BIN="$(swift build -c release --arch arm64 --show-bin-path)/${APP_NAME}"
    X64_BIN="$(swift build -c release --arch x86_64 --show-bin-path)/${APP_NAME}"
    lipo -create -output "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}" "${ARM_BIN}" "${X64_BIN}"
else
    echo "Building ${APP_NAME} ${VERSION} (build ${BUILD}, ${MODE})..."
    swift build -c "${MODE}"
    BIN_PATH="$(swift build -c "${MODE}" --show-bin-path)/${APP_NAME}"
    cp "${BIN_PATH}" "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
fi

cat > "${APP_BUNDLE}/Contents/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>Borderline</string>
    <key>CFBundleExecutable</key>
    <string>Borderline</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.borderline.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Borderline</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleSupportedPlatforms</key>
    <array>
        <string>MacOSX</string>
    </array>
    <key>CFBundleVersion</key>
    <string>${BUILD}</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.utilities</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSHumanReadableCopyright</key>
    <string>Copyright © 2026 Helge Sverre.</string>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
</dict>
</plist>
EOF

if [[ "${MODE}" != "--universal" ]]; then
    DEV_ID="$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(Developer ID Application: .*\)"/\1/p' | head -1)"
    APPLE_DEV="$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(Apple Development: .*\)"/\1/p' | head -1)"
    SIGN_IDENTITY="${BORDERLINE_SIGN_IDENTITY:-${DEV_ID:-${APPLE_DEV:--}}}"
    if [[ "${SIGN_IDENTITY}" != "-" ]]; then
        codesign --force --deep --options runtime --sign "${SIGN_IDENTITY}" --identifier com.borderline.app "${APP_BUNDLE}"
    else
        codesign --force --deep --sign - "${APP_BUNDLE}"
    fi
fi

echo "Bundled: ${APP_BUNDLE} (${VERSION}, build ${BUILD})"
