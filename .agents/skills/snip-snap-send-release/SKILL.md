---
name: snip-snap-send-release
description: Prepare a version bump and user-facing release notes, verify a candidate and Sparkle updates, publish an authorized macOS release, or retry an unpublished Snip Snap Send build. Use for release requests in iamdevlinph/snip-snap-send.
---

# Release Snip Snap Send

Work from the repository root. Keep preparation local unless the user authorizes pushing or publishing. When publication is requested, follow the release through verification.

## Update signing

In the repository’s **Settings → Environments**, create `macos-release`, restrict deployments to the `main` branch and add these environment secrets. Check names only with `gh secret list --env macos-release --json name`.

| Secret | Value |
| --- | --- |
| `APPLE_CERTIFICATE_BASE64` | Base64 of the password-protected Developer ID Application `.p12` export, including its private key |
| `APPLE_CERTIFICATE_PASSWORD` | Password used to export the `.p12` |
| `APPLE_ID` | Apple Account email for notarization |
| `APPLE_APP_SPECIFIC_PASSWORD` | App-specific password for `notarytool` |
| `APPLE_TEAM_ID` | Team ID on the Developer ID Application certificate |

Give only the Developer ID signing and notarization step access to Apple credentials. Give only the Sparkle signing step access to the Sparkle private key. Preserve the existing Sparkle key pair across the switch to Developer ID and future certificate renewals. Local builds use ad hoc signing and skip notarization.

Use the GitHub Actions variable `SPARKLE_PUBLIC_KEY` and secret `SPARKLE_PRIVATE_KEY`. Before a publication push, check the configured **names only** in `iamdevlinph/snip-snap-send`. Use `gh variable list --json name` and `gh secret list --json name` from the repository when available. If access is unavailable, confirm setup with the maintainer without requesting any key values.

For initial setup, the maintainer runs `bash Support/setup-sparkle.sh` on their Mac while signed in to GitHub CLI as the repository owner. It creates or reuses the `ph.devlin.SnipSnapSend` signing key in the login Keychain and configures GitHub Actions. Keep an encrypted backup. Never request, log or commit a key value. If a key mismatch occurs, restore the original key before publishing. Installed copies rely on its signature.

Keep the bundle identifier and feed URL stable. The Swift package uses the Sparkle 2.11.0 binary target. To upgrade Sparkle, verify the upstream release checksum, update the version and checksum together in `Package.swift` and `Support/setup-sparkle.sh`, and refresh the bundled licenses in `THIRDPARTY.md`.

## Prepare

1. Fetch the full history of `origin/main` and the tags. Check the latest GitHub release, its commit, and any pending or failed runs of `.github/workflows/release.yml`. Investigate an unpublished tag before choosing another version.
2. Review all changes since the last release, including staged and unstaged work. Use `major` for breaking behavior, `minor` for compatible new features, or `patch` for fixes. Pick the highest applicable level. For documentation, tests or formatting alone, run `python3 .agents/skills/snip-snap-send-release/bump.py none`, leave both release files unchanged and use `[skip ci]`.
3. Keep the initial release at `0.1.0`. For later releases, write concise Markdown bullets describing what changed for users, one `- ` bullet per line. Use a temporary file outside the checkout. Replace the example level and path below.

   ```sh
   python3 .agents/skills/snip-snap-send-release/bump.py patch --notes-file /tmp/snip-snap-send-notes.md
   ```

   A bullets-only file preserves the title and installation instructions. Alternatively, edit `RELEASE_NOTES.md` directly and omit `--notes-file`. The helper updates the version and optional notes locally. Repeating the same bump retains the unpublished version. It leaves staging, commits, tags and publication to the release process.

4. Review the release files and update any affected README instructions. Use the same user-facing changes for GitHub Releases and Sparkle. Run these checks.

   ```sh
   python3 .agents/skills/snip-snap-send-release/test_release.py
   python3 .agents/skills/snip-snap-send-release/bump.py --check
   for file in Support/*.sh launch.command package.command; do bash -n "$file" || exit 1; done
   git diff --check
   git diff --cached --check
   ```

   On macOS run `swift test` and `bash package.command`. If working on another platform, disclose the missing native checks and use the release job for them. Verify that the packaged app uses `ph.devlin.SnipSnapSend`, supports Apple silicon and Intel, and opens after a Finder copy and eject when manual testing is available.

## Publish

Push ordinary commits with `[skip ci]` separately. Recheck the remote branch before the release. Submit one final commit to `main` with the version and notes, using `Release vX.Y.Z` without a skip marker. The release workflow creates the tag. Avoid independent tag pushes and duplicate runs.

Monitor the single macOS release job. It runs tests, builds both packages and renders sample images.

Require Developer ID signatures with secure timestamps and hardened runtime for the app and its nested code. Verify Apple accepted both the app and DMG, their stapled tickets validate and Gatekeeper accepts the DMG and the app from each package. Stop on any failure. Only then sign the final ZIP and appcast with the Sparkle private key. Upload the DMG, ZIP and appcast directly to the release with the job’s GitHub token. Avoid Actions artifacts and caches.

Verify each of the following before reporting success.

- The release tag resolves to the tested commit. Its body matches `RELEASE_NOTES.md`.
- The ZIP and feed signatures verify with the embedded public key. The feed identifies `ph.devlin.SnipSnapSend` and contains the correct version, ZIP URL and byte length.
- The workflow redownloaded `SnipSnapSend-X.Y.Z.dmg`, `SnipSnapSend-X.Y.Z.zip` and `appcast.xml` and compared each with the packaged files.
- For a public repository, check that [the latest update feed](https://github.com/iamdevlinph/snip-snap-send/releases/latest/download/appcast.xml) returns the same signed appcast without authentication. Allow a short delay for GitHub’s latest-release redirect. Verify the ZIP URL works without credentials as well. A private repository requires manual installation through signed-in GitHub until these URLs become public.
- Inspect `Editor.png`, `Combine.png`, `Result.png` and `Hotkeys.png` on the `screenshots` branch. Keep all previews limited to generated samples and default settings. Run [sync-product-page](../sync-product-page/SKILL.md) with Product.json and the rendered images for this commit. Verify the page and report its status separately.

Link the DMG first. Report the release URL, tested commit, checks and any remaining issue. Upgrading from an ad hoc build to v0.4.0 or later may require granting Screen Recording access again. People upgrading from v0.1.0 need a manual installation of v0.2.0 or later once to receive Sparkle updates.

## Refresh screenshots only

For a requested screenshot update outside a release, keep the version and tag untouched. Use the exact subject `Refresh sample screenshots` without a skip marker on main. The separate preview job runs just the bundled examples. Review the four images and Product.json on the screenshots branch and follow [sync-product-page](../sync-product-page/SKILL.md).

## Retry an unpublished build

Check the failure logs, release, draft, tag and active runs. Keep the same version while correcting a failed candidate. Once checks pass and there is no active run or existing release, use exactly one route.

- Push the fix with `[skip ci]`, then dispatch `release.yml` once on `main`.
- If dispatch is unavailable, push the final correction to `main` with the exact message `Retry release vX.Y.Z`, substituting the current version and omitting the skip marker.

If a tag already points at the tested commit, dispatch on that unchanged commit. Investigate a draft or mismatched tag before retrying. Never move a tag or overwrite a published release. Verify the result using the same checks as a new release.
