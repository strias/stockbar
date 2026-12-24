# Releasing VeoStocks

A release is all of these steps, not only the GitHub release. Do them in this order.

1. **Version.** Set `CFBundleShortVersionString` (for example 1.3.0) and increase `CFBundleVersion` by 1 in `Info.plist`.
2. **Check.** Run `make check-live`. It must print `self-check ok` and no `differs` or `NO DATA`. Run `swiftc -O veostocks.swift -o /tmp/sb` and look for warnings.
3. **Art and screenshots.** If the icon or the dmg window changed, run `swift art/draw.swift <folder>` and rebuild `art/AppIcon.icns` and `art/dmg-background.tiff` (see `art/draw.swift`). Copy the icon to `docs/icon.png` and the site.
   **Screenshots.** If the look changed, draw new ones from a neutral config (no personal tickers):
   - `docs/screenshot.png`: `VEOSTOCKS_CONFIG=<neutral.yaml> VeoStocks.app/Contents/MacOS/VeoStocks --snapshot docs/screenshot.png 1y`
   - `docs/menubar.png` (README and web page): the real menu bar with the panel open, demo data only. Start a copy of the app with a different bundle id, so that it does not change your preferences, with `--panel AAPL`.
   - `docs/settings.png`: start with `--settings AAPL`, then capture the window.
4. **README.** Describe every new feature and every changed behavior. Update the example config if the file format changed.
5. **Build.** Run `make dist`. It signs with the Developer ID Application certificate, sends the dmg to Apple for notarization, waits (a few minutes), and staples the ticket to the dmg and the app. It stops if the certificate or the `stockbar` notary profile (it keeps the old name) is missing. One-time setup: create the certificate in Xcode (Settings → Accounts → Manage Certificates → + → Developer ID Application), then run `xcrun notarytool store-credentials stockbar --team-id <team>` with an app-specific password from account.apple.com. If macOS asks for your login password at each signature, the key does not list `codesign` in its partition list. Run this once (`-l` is the name of the private key in Keychain Access): `security set-key-partition-list -S apple-tool:,apple: -l "Imported Private Key" ~/Library/Keychains/login.keychain-db`. Keep the screen unlocked: on a locked Mac, `notarytool` cannot read the profile and says `No Keychain password item found`. Check `lipo -archs dist/VeoStocks.app/Contents/MacOS/VeoStocks` (x86_64 arm64) and the version in `dist/VeoStocks.app/Contents/Info.plist`. Do not run the Intel part with Rosetta.
6. **Commit and tag.** Commit on `main`, push, and check `git merge-base --is-ancestor HEAD origin/main`. Then tag `vX.Y.Z` and push the tag.
7. **GitHub release.** `gh release create vX.Y.Z dist/veostocks.dmg dist/veostocks-macos.zip dist/SHA256SUMS`. The notes list what is new, how to install or update, and the SHA-256 of both files.
8. **Verify the release.** Download the three files from the release and run `shasum -a 256 -c SHA256SUMS`. Both files must say OK.
9. **Web page.** Update santiagotrias.com/veostocks (its own repo, `site/veostocks/`): the version and size line, the features, the screenshots, and any install or update note. Deploy it, open the live page to check the version, and commit the site repo.
10. **Homebrew.** In `strias/homebrew-tap`, set `version` and the `sha256` of `veostocks.dmg` (from `SHA256SUMS`) in `Casks/veostocks.rb`, and push.
11. **Local app.** Restart the app from the new build, so the running app is the released version.
