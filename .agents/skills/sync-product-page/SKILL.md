---
name: sync-product-page
description: Keep Snip Snap Send’s product page and screenshots aligned with the native app. Use on UI changes, changes to shortcuts or installation, screenshot refreshes, and after every release.
---

# Sync Snip Snap Send with projects.devlin.ph

1. Review the user-visible changes. Check that the bundled sample flow in `PreviewCapture.swift` exercises the current editor, Combine sheet, result and Settings window (`Hotkeys.png`). Extend the scenes and their checks when the site needs a new screen. Keep previews limited to sample tabs and isolated defaults.
2. Follow the [release guide](../snip-snap-send-release/SKILL.md). Use the existing macOS render step. For UI work awaiting release, check the changed views locally and stage the site changes for the same release. Never spend a second build on screenshots that the release job already captured.
3. Pin the successful run's `screenshots` branch commit. Read `Product.json` plus its four PNGs from that same revision. Inspect the images for clipping, wrong tabs, stale labels or personal data. Verify the manifest's app commit matches the tested SHA. Use the packaged release for a published update, or the explicit screenshot refresh when requested. If the render failed or the branch advanced to another build, keep the last verified previews and report the discrepancy.
4. Work in a clean checkout of `iamdevlinph/projects.devlin.ph`. Run the helper from the app root, substituting the screenshot directory, site checkout and tested app commit. It checks the whole set before writing, and exports only the public image metadata and default shortcuts.

   ```sh
   python3 .agents/skills/sync-product-page/sync.py "$SCREENSHOTS" "$SITE" "$APP_SHA"
   python3 .agents/skills/sync-product-page/sync.py "$SCREENSHOTS" "$SITE" "$APP_SHA" --check
   ```

5. Review `src/pages/apps/snip-snap-send.astro`, the Apps listing and README. Match captions, alt text, menu names, copy behavior, installer names and availability to the tested app. Preserve the retro layout and the preview-only state while the GitHub release is private. Keep the site self-contained and use the generated shortcuts data. Never copy keys, private links or captured desktops.
6. Run the site's lint and build. Check narrow and desktop widths, all gallery tabs, full-size views, keyboard navigation and release-link visibility. Commit only changed assets, data and related page edits together. Follow the user's publication scope. Verify the deployed page against the new images and shortcuts and report any pending deployment separately from the app release.
