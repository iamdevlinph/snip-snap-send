---
name: snip-snap-send-release
description: Prepare a version bump and user-facing release notes, verify a candidate, publish an authorized macOS release, or retry an unpublished Snip Snap Send build. Use for release requests in iamdevlinph/snip-snap-send.
---

# Release Snip Snap Send

Work from the repository root. Keep preparation local unless the user authorizes pushing or publishing. When publication is requested, follow the release through verification.

## Prepare

1. Fetch the full history of `origin/main` and the tags. Check the latest GitHub release, its commit, and any pending or failed runs of `.github/workflows/release.yml`. Investigate an unpublished tag before choosing another version.
2. Review all changes since the last release, including staged and unstaged work. Use `major` for breaking behavior, `minor` for compatible new features, or `patch` for fixes. Pick the highest applicable level. For documentation, tests or formatting alone, run `python3 .agents/skills/snip-snap-send-release/bump.py none`, leave both release files unchanged and use `[skip ci]`.
3. Keep the first release at `0.1.0` using the existing notes. For later releases, write concise Markdown bullets describing what changed for users, one `- ` bullet per line. Use a temporary file outside the checkout. Replace the example level and path below.

   ```sh
   python3 .agents/skills/snip-snap-send-release/bump.py patch --notes-file /tmp/snip-snap-send-notes.md
   ```

   A bullets-only file preserves the title and installation instructions. Alternatively, edit `RELEASE_NOTES.md` directly and omit `--notes-file`. The helper updates the version and optional notes locally. Repeating the same bump retains the unpublished version. It leaves staging, commits, tags and publication to the release process.

4. Review the release files and update any affected README instructions. Run these checks.

   ```sh
   python3 .agents/skills/snip-snap-send-release/test_release.py
   python3 .agents/skills/snip-snap-send-release/bump.py --check
   for file in Support/build.sh launch.command package.command; do bash -n "$file" || exit 1; done
   git diff --check
   git diff --cached --check
   ```

   On macOS run `swift test` and `bash package.command`. If working on another platform, disclose the missing native checks and use the release job for them. Verify that the packaged app uses `ph.devlin.SnipSnapSend`, supports Apple silicon and Intel, and opens after a Finder copy and eject when manual testing is available.

## Publish

Push ordinary commits with `[skip ci]` separately. Recheck the remote branch before the release. Submit one final commit to `main` with the version and notes, using `Release vX.Y.Z` without a skip marker. The release workflow creates the tag. Avoid independent tag pushes and duplicate runs.

Monitor the single macOS job. It uses the built-in GitHub token, tests the app, verifies both packages and uploads them directly to GitHub Releases. No Sparkle feed, external signing secrets, Actions artifacts or caches are needed. Explain that the app uses an ad hoc signature and lacks Apple notarization.

Check that the published tag points to the tested commit, the body matches `RELEASE_NOTES.md`, and the workflow downloaded and compared both assets byte for byte. Link `SnipSnapSend-X.Y.Z.dmg` first, followed by the release and optional `SnipSnapSend-X.Y.Z.zip`. Confirm the three sample images on the screenshots branch match the current app. While the repository is private, mention that access is required. Report the commit and checks.

## Refresh screenshots only

For a requested screenshot update outside a release, keep the version and tag untouched. Use the exact subject `Refresh sample screenshots` without a skip marker on main. The separate preview job runs just the bundled examples. Review all three images on the screenshots branch before updating the product page.

## Retry an unpublished build

Check the failure logs, release, draft, tag and active runs. Keep the same version while correcting a failed candidate. Once checks pass and there is no active run or existing release, use exactly one route.

- Push the fix with `[skip ci]`, then dispatch `release.yml` once on `main`.
- If dispatch is unavailable, push the final correction to `main` with the exact message `Retry release vX.Y.Z`, substituting the current version and omitting the skip marker.

If a tag already points at the tested commit, dispatch on that unchanged commit. Investigate a draft or mismatched tag before retrying. Never move a tag or overwrite a published release. Verify the result using the same checks as a new release.
