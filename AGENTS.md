# Snip Snap Send

- Keep the macOS app native to Swift, SwiftUI and AppKit. Process captures locally. Use generated samples for tests, documentation and demos.
- Each capture creates a new active tab. Preserve independent edits and undo history. Excluding a tab from Combine must keep the tab open, and the result belongs in a new tab.
- Use the [Snip Snap Send release instructions](.agents/skills/snip-snap-send-release/SKILL.md) for version bumps, publication and retries.
- Add `[skip ci]` to ordinary commits and push them separately. Include `VERSION` and updated `RELEASE_NOTES.md` in the final release commit on `main` with subject `Release vX.Y.Z` without the skip marker.
- For a requested refresh of the sample screenshots alone, use the exact subject `Refresh sample screenshots` without a skip marker. This schedules a preview build with no release.
- Use one macOS job per release attempt. Upload the verified DMG and ZIP directly to GitHub Releases. Avoid Actions artifacts, caches and extra signing credentials.
