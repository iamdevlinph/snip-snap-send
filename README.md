<p align="center"><img src="Support/Icon.png" width="116" alt="Snip Snap Send icon"></p>

# Snip Snap Send

Capture a series of screenshots, edit each in its own tab, then combine the ones you want to share. Snip Snap Send runs in the menu bar on Apple silicon and Intel Macs with macOS 14 or later.

[Get the latest release](https://github.com/iamdevlinph/snip-snap-send/releases/latest) · [Product page](https://projects.devlin.ph/apps/snip-snap-send)

## Install

1. Download **SnipSnapSend-X.Y.Z.dmg** from the latest release and open it. The ZIP contains the same app.
2. Drag **Snip Snap Send** onto **Applications**, eject the disk image and open the app from Applications.
3. Choose **Try combining three sample images** to explore the editor without granting permissions. For a capture or a color sample, allow Screen Recording when prompted. If macOS asks you to restart the app, choose **Quit Snip Snap Send** from the menu bar icon and reopen it.

**Upgrading from v0.1.0?** Save your work and quit the old copy. Install v0.2.0 or later manually once, choosing **Replace** when Finder asks. This adds Sparkle support for future updates.

Starting with v0.4.0, both downloads contain the same app, signed with Developer ID and notarized by Apple. If you upgrade from an earlier release, macOS may ask you to allow Snip Snap Send again in **System Settings → Privacy & Security → Screen & System Audio Recording** (called **Screen Recording** on some versions of macOS).

Choose **About Snip Snap Send** from the menu bar icon to see the installed version. Click **Check for Updates…** below the version number to check for a newer release. The About window also links to **Project Website**, **GitHub Repository** and [@iamdevlinph](https://github.com/iamdevlinph).

## Start at login and stay in the menu bar

Turn on **Settings → Start at login** to launch in the menu bar when you sign in. This is optional and off by default. If macOS needs approval, choose **Allow in Login Items…**. Opening Snip Snap Send yourself still shows the editor.

Press **⌘Q** to close all Snip Snap Send windows and keep your session running. The red close button closes just that window. Once you close the last window, the app switches to menu bar mode and leaves the Dock and app switcher. Global capture shortcuts still work. Choose **Show Editor** from the menu bar icon to return to your tabs and edits.

To exit completely, choose **Quit Snip Snap Send** from the menu bar icon or the app menu. You’ll be prompted to save unsaved work.

## Capture from any app

Use the menu bar icon or a global shortcut. By default, a screenshot opens in a new tab on the current desktop. If you closed the editor or left it on another desktop, the app moves your tabs and edits into a fresh window before requesting focus. If macOS keeps that window on a different Space, the menu bar confirms the capture and the app skips the focus request. Cancelling a selection or picking a color leaves the editor on its original desktop.

For a series of screenshots, turn on **Settings → Keep working after capture**. Each capture adds a tab without bringing the editor forward or moving it between desktops. A checkmark and the capture name appear briefly in the menu bar. Choose **Show Editor** from the menu bar when you’re ready to review or combine the images. **Copy after capture** works independently. Both settings are off by default.

The defaults use **⌃ Control + ⌥ Option + ⌘ Command** and one letter.

| Action | Shortcut | What happens |
| --- | --- | --- |
| Capture Region | ⌃⌥⌘R | Drag a rectangle over the frozen screen. |
| Repeat Last Capture | ⌃⌥⌘L | Take a fresh screenshot of the previous area, screen or window. |
| Capture Active Screen | ⌃⌥⌘S | Capture the display under the pointer. |
| Choose Display | ⌃⌥⌘D | Click the display you want. |
| Capture Active Window | ⌃⌥⌘W | Capture the frontmost eligible app window. |
| Pick Color | ⌃⌥⌘P | Use the corner magnifier to choose a pixel. Press Return (Enter) or click to copy its sRGB hex value. |
| Choose Window | ⌃⌥⌘O | Click the highlighted window to capture it. |
| Fixed-Size Region | ⌃⌥⌘F | Position a rectangle and click. The default is 800 × 600 pixels. |
| Freehand Region | ⌃⌥⌘H | Trace a shape. Pixels outside the shape are transparent. |

In **Pick Color**, the magnifier switches corners to stay out of your way. The arrow keys move the crosshair one image pixel at a time. The picker closes after copying `#RRGGBB` and returns you to your previous app without opening a tab. In **Capture Region**, use the arrows and press Return at each of two opposite corners for a keyboard-only selection.

Press **Esc** to cancel a selection. A region stays on the display where the drag began. If the display layout changes or the previous window closes, choose a fresh capture target.

- **Settings** (⌘,) — Click a binding to record a replacement, press Esc to cancel or use × to clear it. A warning marks an unavailable key. Choose another combination or retry after the other app releases it. **Reset Shortcuts** restores all nine global capture shortcuts and leaves your capture preferences unchanged. You can also edit the fixed region’s width and height here.
- **Delay** — Set 0–30 seconds to give yourself time to open a menu or arrange a window. By default, the delay resets to zero after a successful screenshot. Turn off the reset option to reuse the delay.
- **Pointer** — Screenshots exclude the pointer by default. Enable it to show where you clicked. Pick Color always samples the image beneath the pointer.

To use **⇧⌘R** from any app, open **Settings**, click the **Capture Region** shortcut and press **⇧⌘R**. While assigned, this takes priority over browser hard reload.

The app registers just the assigned shortcuts globally. Its shortcut recorder listens to local key presses only while you are setting a binding. Keys follow their physical positions if you change keyboard layouts.

## Edit and combine

1. Capture, open or paste images. Each tab keeps its own edits, zoom and undo history.
2. Draw arrows, boxes, highlights and numbered steps. Choose **Text** and click the image to add a short label. Use **Select** to move, resize, recolor or delete marks. Crop or blur an area, or use **Cover** to hide sensitive details under opaque black.
3. Choose **Combine**. All tabs start selected. Click a thumbnail to leave it out or click it again to include it. Drag any thumbnail left or right to reorder it. The numbers show the order of the selected images.
4. Choose **Vertical** or **Horizontal**, then set the spacing, alignment and fill. Check the output dimensions and click **Combine**. The result opens in a new tab with the edits flattened. The original tabs keep their order and edits.

**Zoom and pan.** Point at a detail and pinch on the trackpad or turn the mouse wheel to zoom in or out. Scroll with two fingers to pan. Choose **Fit to Window** from the zoom menu to see the whole image again. Zoom leaves the exported image and undo history unchanged.

**Close tabs.** Right-click any image tab and choose **Close Tab**, **Close Tabs to the Left**, **Close Tabs to the Right** or **Close Other Tabs**. The last three keep the tab you clicked. If the tabs being closed contain unsaved changes, you can save or discard them together. **Cancel** keeps all tabs open.

**Text labels.** Choose **Text** and click the image to add a label. Click an existing label with **Text**, double-click it with **Select**, or select it and press Return to edit it. The floating window opens across from the label. Drag the title bar to move the window, or drag the label itself on the image. Text, color, size and position preview directly on the screenshot.

Press Return for a new line. Click **Add Label** or **Save Changes**, or press ⌘Return, to commit the whole edit in one undo step. Esc, **Cancel** or closing the panel discards the draft. A label near an edge shifts inward to fit. If it’s too large, shorten the text or pick a smaller size. After saving, use **Select** to move the label, change its color or size, or press Delete to remove it. Labels stay editable in their original tabs. Combined images, clipboard copies and exported PNGs include the saved labels as pixels.

Snip Snap Send processes images locally. To copy every new screenshot to the clipboard, open **Settings → Copy after capture**. This is off by default. **Save All** names PNGs from the local capture time in `yyyyMMdd-HHmmss` format and adds a number if a name is taken. **Delete All** offers to save tabs before closing them and leaves existing files alone. Editable annotations live in memory. Open, Paste and Combine support up to 64 megapixels and 32,768 pixels per side.

| Editor command | Shortcut |
| --- | --- |
| Open images / paste into a new tab | ⌘O / ⌘V |
| Copy image with edits | ⌘C |
| Save / Save All | ⌘S / ⇧⌘S |
| Combine | ⌘K |
| Undo / redo | ⌘Z / ⇧⌘Z |
| Previous / next tab | ⇧⌘[ / ⇧⌘] |
| Close tab | ⌘W |
| Close all windows to the menu bar | ⌘Q |

## Screenshots

These examples use the built-in sample trip through Cebu, Bohol and Siquijor.

![Editing a sample screenshot](https://raw.githubusercontent.com/iamdevlinph/snip-snap-send/screenshots/Editor.png)

| Select and arrange | Combined tab |
| --- | --- |
| ![Combine sheet](https://raw.githubusercontent.com/iamdevlinph/snip-snap-send/screenshots/Combine.png) | ![New combined image](https://raw.githubusercontent.com/iamdevlinph/snip-snap-send/screenshots/Result.png) |

<img src="https://raw.githubusercontent.com/iamdevlinph/snip-snap-send/screenshots/Hotkeys.png" width="516" alt="Settings with Start at login, Copy after capture, Keep working after capture, global shortcuts and fixed region dimensions">

## Updates

Release builds check daily by default. They use [Sparkle](https://sparkle-project.org/) to verify the signed [update feed](https://github.com/iamdevlinph/snip-snap-send/releases/latest/download/appcast.xml) and ZIP. Use **Check for Updates…** to look for a new version. Save any open work before relaunching.

## Develop on a Mac

Use a current Xcode or compatible Command Line Tools with the macOS 14.2 SDK or newer. Swift Package Manager downloads the pinned Sparkle 2.11.0 binary on the first build.

```sh
swift test
bash launch.command
```

The launcher creates an app in `dist/`. Run `bash package.command` to build and verify the universal DMG and ZIP. Local builds use ad hoc signing and skip notarization. See the [release guide](.agents/skills/snip-snap-send-release/SKILL.md) for the `macos-release` environment, Developer ID signing, notarization and Sparkle updates.

## License

Copyright © 2026 iamdevlinph.

Snip Snap Send is licensed under the [GNU General Public License, version 3 only](LICENSE) (`GPL-3.0-only`). Each [GitHub release](https://github.com/iamdevlinph/snip-snap-send/releases) includes a source archive for that version.

See [third-party notices](THIRDPARTY.md) for the original QuickSwitch code, Sparkle and its bundled components.
