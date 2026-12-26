# Borderline: colored window borders for macOS.
set shell := ["bash", "-euo", "pipefail", "-c"]
set positional-arguments

[private]
default:
    @just --list --unsorted

# ── build ─────────────────────────────────────────────────────────────

# Debug build.
[group('build')]
build:
    swift build

# Release app bundle (Borderline.app, signed with local Apple Development/Developer ID when available).
[group('build')]
bundle config="release":
    scripts/bundle.sh "$1"

# Rebuild and launch Borderline.app.
[group('build')]
run: bundle
    pkill -x Borderline || true
    sleep 0.2
    open Borderline.app

# Install the development build to /Applications and restart it.
[group('build')]
install: bundle
    pkill -x Borderline || true
    ditto "Borderline.app" "/Applications/Borderline.app"
    open "/Applications/Borderline.app"

# Quit and remove /Applications/Borderline.app.
[group('build')]
uninstall:
    pkill -x Borderline || true
    if brew list --cask borderline >/dev/null 2>&1; then brew uninstall --cask borderline; fi
    rm -rf "/Applications/Borderline.app"

# Uninstall, then install a fresh development build.
[group('build')]
reinstall: uninstall install

# Regenerate assets/AppIcon.png from tools/icon.swift.
[group('build')]
icon variant="dashed-yellow":
    swiftc -O tools/icon.swift -o /tmp/borderline-icon-gen
    /tmp/borderline-icon-gen "$1" assets/AppIcon.png 1024
    rm -f /tmp/borderline-icon-gen

# ── test ──────────────────────────────────────────────────────────────

# High-speed figure-8 motion tracking visual smoke test (captures in smoke-output/).
[group('test')]
smoke-motion:
    scripts/visual_smoke_test.sh

# 3-Chrome-window cycling z-order & alignment smoke test (captures in smoke-output/).
[group('test')]
smoke-chrome:
    scripts/chrome_cycling_smoke_test.sh

# Run all visual smoke tests.
[group('test')]
smoke: smoke-chrome smoke-motion

# Format Sources with swift-format.
[group('test')]
fmt:
    swift format -i -r Sources

# Check formatting without changing files.
[group('test')]
lint:
    swift format lint -r Sources

# ── release ───────────────────────────────────────────────────────────

# Check the Developer ID identity and notary profile.
[group('release')]
release-status:
    security find-identity -v -p codesigning | grep "Developer ID Application" || echo "no Developer ID Application identity"
    xcrun notarytool history --keychain-profile "${APPLE_NOTARY_PROFILE:-$(plutil -extract notaryProfile raw -o - ~/.config/terminal/release.json)}" --output-format json | head -c 200; echo

# Universal app, signed, without notarization (dist/).
[group('release')]
package:
    scripts/release.sh --no-notarize

# Universal app, signed, notarized and stapled (dist/).
[group('release')]
release:
    scripts/release.sh

# Render packaging/borderline.rb with current VERSION and verify Ruby syntax.
[group('release')]
cask-check:
    @version=$(<VERSION); \
    sha=$(cut -d ' ' -f 1 dist/SHA256SUMS 2>/dev/null || echo "0000000000000000000000000000000000000000000000000000000000000000"); \
    sed -e "s/@VERSION@/$version/g" -e "s/@SHA256@/$sha/g" packaging/borderline.rb | ruby -c
