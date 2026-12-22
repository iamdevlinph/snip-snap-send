# Snip Snap Send

- Keep the app native to Swift, SwiftUI and AppKit. Process captures locally. Use generated samples for tests, documentation and demos.
- Keep all nine capture actions available from the menu bar. Register only configured shortcuts globally and use the local recorder only while editing a binding. Closing the editor hides it and preserves tabs and shortcuts.
- Bring the editor forward for each new screenshot in a new active tab. Keep edits and undo history independent. Excluding a source from Combine leaves its tab intact. Put the result in its own tab.
- Keep the pointer off by default and exclude it from Pick Color. Support capture delays of 0–30 seconds with optional reset after a successful screenshot, enabled by default.
- Follow the [release instructions](.agents/skills/snip-snap-send-release/SKILL.md) for version bumps, publication and retries. Use `[skip ci]` on ordinary commits and push them separately. Include the updated `VERSION` and `RELEASE_NOTES.md` in the final commit on `main` with the exact subject `Release vX.Y.Z` and no skip marker.
- Follow [sync-product-page](.agents/skills/sync-product-page/SKILL.md) on UI changes and after every release. Keep Copy Color configurable only within the picker. For a requested refresh of screenshots alone, use the exact subject `Refresh sample screenshots` without a skip marker. Verify Editor.png, Combine.png, Result.png and Hotkeys.png on the screenshots branch.
- Use one macOS release job. Publish the verified DMG, signed ZIP and signed appcast directly to GitHub Releases. Avoid Actions artifacts and caches. Keep the Sparkle private key in the maintainer’s Keychain and GitHub Actions secret. Never request, print or commit key values.
