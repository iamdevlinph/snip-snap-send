<p align="center"><img src="Support/Icon.png" width="116" alt="Snip Snap Send icon"></p>

# Snip Snap Send

A native macOS screenshot editor for collecting several captures, marking up each one, and combining the ones you want to share. Works on Apple silicon and Intel Macs running macOS 14 or later.

[Get the latest release](https://github.com/iamdevlinph/snip-snap-send/releases/latest) · [Product page](https://projects.devlin.ph/apps/snip-snap-send)

## Install

1. Download **SnipSnapSend-X.Y.Z.dmg** from the latest release and open it.
2. Drag **Snip Snap Send** to **Applications**. Eject the disk image and launch the app from Applications. The ZIP contains the same app.
3. Choose **Try combining three sample images** to explore without permissions. For live captures or color picking, grant Screen Recording access when macOS asks. Reopen the app if prompted.

The app is ad hoc signed and has no Apple notarization. See [Apple’s instructions for opening downloaded apps](https://support.apple.com/102445) if macOS cannot verify the developer. Install new versions by quitting the previous copy and replacing it in Applications.

## Try the workflow

1. Open screenshots, paste images or capture a region. Drag over a frozen frame to take a region screenshot. Click the desired screen for a display capture. Esc cancels. A region stays on the screen where the drag started.
2. Add arrows, boxes, highlights and numbered steps. Choose **Select** to move, resize, recolor or delete marks. Crop or blur a region, or choose **Cover** to put opaque black over sensitive details. Each tab has its own undo history and zoom.
3. Choose **Combine**. All tabs start checked. Uncheck any you want to leave out, reorder the rest with the arrows and preview them vertically or horizontally. Set the gap, alignment and background. **Create New Tab** adds a flattened snapshot of those edits and leaves every source tab intact.
4. Copy the current image or save it as a PNG. Tabs and editable annotations live in memory until closed. Exported PNGs contain the visible edits. Save All uses the local capture time in `yyyyMMdd-HHmmss` format and adds a number to avoid overwriting files.

![Editing a sample screenshot](https://raw.githubusercontent.com/iamdevlinph/snip-snap-send/screenshots/Editor.png)

| Select and arrange | Combined tab |
| --- | --- |
| ![Combine sheet](https://raw.githubusercontent.com/iamdevlinph/snip-snap-send/screenshots/Combine.png) | ![New combined image](https://raw.githubusercontent.com/iamdevlinph/snip-snap-send/screenshots/Result.png) |

The app processes images locally. **Copy after capture** is optional. When enabled, the unedited image goes to your system clipboard immediately after capture. Pick Color copies the sRGB hex value without creating a tab. **Delete All** offers to save the tabs before closing them and leaves existing files alone.

## Keyboard shortcuts

These commands work while Snip Snap Send is active.

| Action | Shortcut |
| --- | --- |
| Capture region / display | ⇧⌘R / ⇧⌘D |
| Pick color | ⇧⌘P |
| Open images / paste as a new tab | ⌘O / ⌘V |
| Copy image with edits | ⌘C |
| Save / Save All | ⌘S / ⇧⌘S |
| Combine | ⌘K |
| Undo / redo | ⌘Z / ⇧⌘Z |
| Previous / next tab | ⇧⌘[ / ⇧⌘] |
| Close tab | ⌘W |

## Develop on a Mac

Use a current Xcode or compatible Command Line Tools with a macOS 14.2 or newer SDK. The Swift package has no external dependencies.

```sh
swift test
bash launch.command
```

The launcher creates a locally signed app in `dist/`. Run `bash package.command` to build and verify the universal DMG and ZIP. Import and Combine support images up to 64 megapixels and 32,768 pixels per side. See the [release guide](.agents/skills/snip-snap-send-release/SKILL.md) for versioning and verification.
