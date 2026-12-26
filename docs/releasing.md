# Releases & Homebrew

The [Release workflow](../.github/workflows/release.yml) builds a universal (`arm64` + `x86_64`) app, signs it with the Developer ID certificate (hardened runtime), notarizes and staples it, and uploads `Borderline-X.Y.Z-universal.zip` plus `SHA256SUMS`. Pushing a version tag also publishes a GitHub Release and writes `Casks/borderline.rb` in [HelgeSverre/homebrew-tap](https://github.com/HelgeSverre/homebrew-tap) from [packaging/borderline.rb](../packaging/borderline.rb).

## Publish a version

1. Set `VERSION` (`X.Y.Z`) and write `release-notes/X.Y.Z.md`.
2. Commit to `main`, then tag that commit:

   ```sh
   git tag vX.Y.Z
   git push origin main vX.Y.Z
   ```

The tag must match `VERSION` and be an ancestor of `origin/main`. Rerunning a failed tag run resumes only when the checksums match; a changed build requires bumping `VERSION`. The Homebrew cask update refuses to downgrade.

Test signing and notarization in CI without publishing:

```sh
gh workflow run release.yml --ref main
```

## Local

```sh
just release-status  # Check Developer ID identity and notary profile
just package         # Universal signed ZIP in dist/ (no notarization)
just release         # Universal signed, notarized, stapled ZIP in dist/
just cask-check      # Render and syntax-check packaging/borderline.rb
just install         # Developer ID signed dev build → /Applications
```

Local signing uses the single `Developer ID Application` identity in Keychain (or `APPLE_APPLICATION_SIGNING_IDENTITY`) and the notary profile from `APPLE_NOTARY_PROFILE` or `notaryProfile` in `~/.config/terminal/release.json`.

## Repository secrets

| Repository secret | Value |
| --- | --- |
| `APPLE_APPLICATION_CERTIFICATE_BASE64` | Base64 Developer ID Application `.p12` export |
| `APPLE_APPLICATION_CERTIFICATE_PASSWORD` | `.p12` export password |
| `APPLE_APPLICATION_SIGNING_IDENTITY` | `Developer ID Application: ...` identity |
| `APPLE_NOTARY_KEY_BASE64` | Base64 App Store Connect notary API `.p8` key |
| `APPLE_NOTARY_KEY_ID` | Notary API key ID |
| `APPLE_NOTARY_ISSUER_ID` | Notary API issuer ID |
| `HOMEBREW_TAP_TOKEN` | Fine-grained PAT for `HelgeSverre/homebrew-tap` (Contents RW, Metadata R) |

## Homebrew install

Once the first tag (`v0.1.0`) is pushed and published:

```sh
brew install --cask helgesverre/tap/borderline
```
