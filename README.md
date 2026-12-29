# TrackpadGestures

Lightweight macOS app (Swift/AppKit, no Xcode project, no SwiftUI, no third-party dependencies) for Apple Silicon MacBooks.

- **Command + one-finger vertical slide starting on the RIGHT edge** of the built-in trackpad → adjusts system output volume (`0...1`).
- **Command + one-finger vertical slide starting on the LEFT edge** of the built-in trackpad → adjusts built-in display brightness (`0...1`).
- **Command + one-finger horizontal slide starting in the BOTTOM strip** of the built-in trackpad → seeks media by posting Right/Left Arrow keys (without Command modifier flags).
- **Command + one-finger drawn symbol starting in the CENTER** (outside edge/bottom strips) → matches a saved macro on lift and opens an application, opens a URL (`http`/`https`/`spotify`/`music`), or runs an Apple Shortcut.

Macros are stored as JSON at `~/Library/Application Support/TrackpadGestures/macros.json` using atomic writes (corrupt files are backed up beside it rather than overwritten). Closing the window keeps gestures active; reopen via **Open TrackpadGestures** in the menu bar menu or by clicking the Dock icon.

## Build, Test, and Run (Command Line Tools Only)

Run unit tests (uses a standalone Swift executable target—no Xcode or `XCTest` required):

```zsh
bash TrackpadGestures/scripts/test.sh
```

Build the ad-hoc signed `.app` bundle:

```zsh
bash TrackpadGestures/scripts/build.sh
```

Launch the built app:

```zsh
open TrackpadGestures/build/TrackpadGestures.app
```

*(If running scripts directly with `./TrackpadGestures/scripts/...`, mark them executable once with `chmod +x TrackpadGestures/scripts/*.sh`.)*

## Permissions

- **Accessibility (`AXIsProcessTrusted`)**: Requested on first launch so the app can create a single active `CGEventTap` to:
  - Track the Command modifier (`flagsChanged`)
  - Cancel active gestures on any key press (`keyDown`) or mouse click (`*MouseDown`), passing those events through unchanged
  - Swallow pointer movement (`mouseMoved`, `*MouseDragged`) **only while a gesture is active**
- If Accessibility is denied, gestures stay disabled and the menu displays `Accessibility: Required — gestures disabled`.
- **Ad-hoc rebuild note**: Because `scripts/build.sh` ad-hoc signs (`codesign --sign -`), each rebuild changes the binary's CDHash. After rebuilding, macOS may require removing `TrackpadGestures` from **System Settings → Privacy & Security → Accessibility** (`-` button) and re-adding it (`+` or re-toggling) before the event tap can be created again.

## Manual Test Checklist

- [ ] **Permission prompt & denial**: Launch without Accessibility granted; verify menu shows `Accessibility: Required — gestures disabled` without crashing. Grant Accessibility, open the menu (or toggle **Enabled**), and verify status switches to `Status: Active`.
- [ ] **Right edge → Volume**: Hold Command, touch down on the far right edge of the built-in trackpad, and slide up/down. Verify volume changes smoothly, clamps at `0%` and `100%`, and cursor stays frozen during the slide.
- [ ] **Left edge → Brightness**: Hold Command, touch down on the far left edge, and slide up/down. Verify built-in display brightness changes smoothly, clamps at `0%` and `100%`, and cursor stays frozen during the slide.
- [ ] **Bottom strip → Video seek**:
  - In a browser video (e.g. YouTube) or media player, hold Command, touch down in the bottom strip, and slide right/left. Verify Right/Left Arrow seeks without triggering Command+Left browser Back, and cursor stays frozen while active.
  - Reverse direction mid-slide and verify steps reverse smoothly; lift finger and verify no extra arrow keys arrive after lift.
- [ ] **Bottom corners**: Start in bottom-right or bottom-left corner with Command held; verify a vertical-first slide adjusts volume/brightness while a horizontal-first slide seeks.
- [ ] **Cursor release on lift**: Lift finger after a gesture and verify cursor movement resumes immediately.
- [ ] **Must begin in edge strip with Command down**:
  - Start in center of trackpad with Command held and slide into an edge → must **not** trigger.
  - Start in an edge without Command, then press Command mid-slide → must **not** trigger.
- [ ] **Cancellation & no-resume-until-lift**: During an active gesture, test each trigger separately and confirm gesture stops, cursor unfreezes, and sliding further without lifting does **not** resume:
  - [ ] Second finger touch-down
  - [ ] Any key press
  - [ ] Trackpad/mouse click
  - [ ] Releasing Command (even if re-pressed before lifting)
- [ ] **Palm rejection**: Rest a palm on the trackpad (including near an edge) and verify it neither triggers a gesture nor cancels a valid one-finger edge gesture.
- [ ] **HDMI / non-settable & per-channel audio**: Switch default output to an HDMI/DisplayPort audio device without volume control; verify menu reports `(no volume control)` and volume gestures do not crash. Test a device with per-channel volume (e.g., USB audio interface) if available.
- [ ] **Menu Enabled toggle & Quit**: Toggle **Enabled** off (even mid-gesture if triggered) and verify gestures pause, cursor is unfrozen, and the HUD hides immediately. Quit and verify normal pointer tracking and immediate HUD dismissal.
- [ ] **Sleep / Wake**: Put the Mac to sleep (or close/open lid) and wake; verify the HUD hides immediately on sleep, trackpad re-registers automatically on wake, and edge gestures work again without stuck cursor freeze.
- [ ] **Drawn-symbol macros & App window**:
  - Launch the app and verify the main window, Dock icon, and main menu (App, Edit, Window) appear. Test Cmd+C / Cmd+V in text fields inside the Add/Edit sheet.
  - Close the window and verify gestures still work; reopen via **Open TrackpadGestures** in the menu bar menu and by clicking the Dock icon.
  - Add a macro: record 3 samples via trackpad (Command held) and via click-drag in the preview box; test **Redo Last** and **Clear All**.
  - Verify a straight-line stroke is rejected, and saving a symbol too similar to an existing macro is blocked with a warning.
  - Test all 3 actions (**Open Application**, **Open URL**, **Run Shortcut**) via the **Test** button and via drawn trackpad gesture, including failure alerts for invalid/missing targets.
  - Verify Command pressed *after* touching the center trackpad allows normal Command+Click without drawing; verify Command held *before* touching draws the trail overlay, freezes the cursor after the minimum stroke length, and shows either the macro name or `"No match"` on lift.
  - Test **Edit** and **Delete** (with confirmation alert), and verify a corrupt `macros.json` triggers a warning banner and creates a `.corrupt-*.json` backup without crashing.
- [ ] **On-screen HUD**:
  - Verify the rounded translucent card appears horizontally centered near the bottom of the built-in display (in both Light and Dark mode) with speaker/sun SF Symbol, level bar, and percentage.
  - Verify seek gestures show the forward/backward symbol (`forward.fill` / `backward.fill`) and the signed net step count (no seconds).
  - Verify 0% volume shows the muted speaker symbol (`speaker.slash.fill`).
  - Verify the HUD never steals focus from the active app or full-screen video/Space, and ignores mouse clicks/hover.
  - Verify the HUD fades out ~1 second after the last change, and starting a new slide mid-fade immediately restores it without a stale hide.
  - Enable **Reduce Motion** in System Settings and verify the HUD disappears without fading.
  - Verify no HUD appears when attempting a volume gesture on a non-settable output (e.g., HDMI).
