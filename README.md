<img src="assets/icon.svg" width="64" height="64" alt="">

# DeadPixel

DeadPixel fits a live macOS desktop into the usable rectangle of a damaged screen. It supports one active, unmirrored display and requires macOS 14 or later.

[Download DeadPixel](https://github.com/mriziq/deadpixel/releases/latest/download/DeadPixel.dmg) · [Website](https://mriziq.github.io/deadpixel/)

## Set up

1. Open the DMG, drag DeadPixel to Applications, and launch it. The release is Developer ID signed and unnotarized. See [Apple’s Gatekeeper guidance](https://support.apple.com/en-us/102445) for first-launch behavior.
2. Follow the first-launch permission guide for **Screen & System Audio Recording** and **Accessibility**. DeadPixel asks for **Input Monitoring** if macOS requires it on your Mac. The guide opens the right System Settings pane and resumes after a restart.
3. Start calibration. Select an edge with **L**, **R**, **T**, or **B**. Use the arrow keys to move it, hold **Shift** for fine adjustment, or press **0** to reset. Press **Return** to preview, then **Return** again to save that display's rectangle. **Escape** cancels.
4. Once the live desktop appears, click **Keep Working Area** within 20 seconds. Otherwise the original desktop returns automatically.

**Press Option–Shift–Command–D from any app** to restore the desktop. The DeadPixel menu-bar icon also has **Restore Desktop**, **Preferences**, and **Quit DeadPixel**. Use **Open Tutorial** in Preferences to revisit setup. If the app stops responding, use **Option–Command–Escape** to force quit it. macOS releases the virtual display when the app exits. The mode also stops on sleep or session switch and must be enabled again manually.

The virtual display becomes primary, so the menu bar, Dock, and new full-screen Spaces belong to the smaller desktop. DeadPixel moves and resizes ordinary app windows that extend onto the physical desktop. Exit any existing full-screen apps before applying, then reopen them in full screen afterward. Apps can enforce minimum window sizes, and protected content can appear blank when macOS disallows capture.

## Build

```sh
./build.sh          # universal app and geometry self-check
./build.sh --dmg    # drag-to-Applications disk image
```

Set `DEADPIXELS_SIGN_IDENTITY` to a local Developer ID Application identity for a signed package. With the app closed and one active display, run `build/DeadPixel.app/Contents/MacOS/DeadPixel --test-display` to test virtual display creation, primary-display switching, and restoration.

Run `build/DeadPixel.app/Contents/MacOS/DeadPixel --export-onboarding-screens` from the project root to refresh the tutorial screenshots from the current UI.

Upload the release disk image to GitHub as `DeadPixel.dmg` so the website's download button follows the latest release.
