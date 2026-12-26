# Borderline

<img src="assets/AppIcon.png" width="128" alt="Borderline icon">

[![CI](https://github.com/HelgeSverre/borderline/actions/workflows/ci.yml/badge.svg)](https://github.com/HelgeSverre/borderline/actions/workflows/ci.yml)
[![Release](https://github.com/HelgeSverre/borderline/actions/workflows/release.yml/badge.svg)](https://github.com/HelgeSverre/borderline/actions/workflows/release.yml)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-0A84FF)
![Swift](https://img.shields.io/badge/Swift-6-F05138)
![MIT](https://img.shields.io/badge/license-MIT-30D158)

A lightweight macOS menu bar utility for adding crisp colored borders around any running window — great for telling apart multiple instances of the same app (e.g. Chrome profiles, terminals) or similar-looking apps (ChatGPT, Claude, Antigravity) at a glance.

[![Borderline cycling through three Chrome windows with distinct per-window borders](docs/demo.webp)](docs/demo.webp)

## Features

| Feature | How it works |
|---|---|
| **Per-app defaults** | Assign a persistent color to any app from the menu bar popover; every window of that app inherits it automatically. |
| **Per-window overrides** | Click a swatch on an individual window to give multiple instances of the same app distinct colors (or turn a single window's border off). |
| **Native z-ordering** | Overlays interleave at each target window's exact WindowServer layer (`NSWindow.order(.above, relativeTo:)`), so front windows naturally occlude background borders. Fully occluded windows hide their borders automatically. |
| **Zero-lag tracking** | Driven by a VSync `CVDisplayLink` + adaptive 500 Hz `SkyLight` motion-burst (`SLSGetWindowBounds` / `SLSMoveWindow`) with instant per-app `AXObserver` focus hooks — pixel-locked even during rapid dragging, with ~0% idle CPU. |
| **Auto edge-fit & restore** | Bordered windows touching a screen edge (or maximized) automatically shrink inward by the border width so all four sides sit flush on screen, and restore to their original bounds when the border is removed or Borderline quits. |
| **Mission Control aware** | Overlays are transient and automatically hide during Mission Control so they never detach into floating rectangles. |
| **No SIP disabled** | Works out of the box on standard macOS without disabling System Integrity Protection. |

## Install

### Homebrew

```sh
brew install --cask helgesverre/tap/borderline
```

Signed with Developer ID and notarized; requires macOS 14 (Sonoma) or later.

### From source

```sh
git clone https://github.com/HelgeSverre/borderline.git
cd borderline
just install
```

Or without `just`:

```sh
scripts/bundle.sh release
open Borderline.app
```

## Permissions

- **Accessibility** *(recommended)*: Needed to display individual window titles in the popover, react instantaneously when switching between windows of the same app (`AXObserver`), and auto-shrink/restore maximized windows to fit borders flush to screen edges.
  - Click **Grant Access** in the Borderline menu bar popover to open **System Settings → Privacy & Security → Accessibility** with a floating draggable Borderline icon pinned right beneath Settings.
- **Screen Recording**: *Not required.*

## Development

Requires Xcode / Swift 6 toolchain and [just](https://github.com/casey/just).

```sh
just                 # List all recipes
just build           # Debug build
just run             # Build release Borderline.app and launch
just install         # Install to /Applications and restart
just smoke-chrome    # 3-Chrome-window cycling z-order & alignment smoke test
just smoke-motion    # High-speed figure-8 motion tracking smoke test
```

## Releasing

Releases are built as universal (`arm64` + `x86_64`) binaries, signed with Developer ID + hardened runtime, notarized via `notarytool`, stapled, and published to GitHub Releases and `HelgeSverre/homebrew-tap` when pushing a `vX.Y.Z` tag matching `VERSION` and `release-notes/X.Y.Z.md`. See [docs/releasing.md](docs/releasing.md) for the full checklist and required secrets.

```sh
just release-status  # Verify Developer ID identity and notarytool profile
just package         # Local universal signed build without notarization (dist/)
just release         # Local universal signed + notarized + stapled build (dist/)
just cask-check      # Render and syntax-check packaging/borderline.rb
```

## License

[MIT](LICENSE)
