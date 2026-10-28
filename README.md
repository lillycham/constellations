# Constellations

An experiment in grouping individual macOS windows into constellations and bringing them to the current Space. The first intended interface is a keyboard-driven picker. A spatial view can come later.

## Prototype

Run `sh build.sh`, then open `build/Constellations.app`. It appears as ✦ in the menu bar. Focus an app window and press Control-Option-Command-G to add it to a named constellation. Press Control-Option-Command-P to choose a constellation to recall. Both actions are also available from the menu bar. Quit from the menu.

Every action uses a palette that filters names as you type. Use Up and Down to select, Return to confirm, and Escape to cancel. The most recently recalled constellation appears first. The add palette suggests a name from the window title or app name; type another name or select an existing constellation. A short message in the menu bar confirms the add.

The palette header names the action and shows its hotkey, so it is clear which action opened it: add, recall, update layout or manage. The palette is a non-activating, translucent panel. It closes when Escape is pressed or it loses key focus. Its fade respects Reduce Motion.

Choose **Keyboard Shortcuts…** from the menu to change the shortcuts. Click a shortcut, then press the new keys. Escape cancels and Delete clears it. A shortcut needs at least one of Control, Option and Command, and two actions cannot share one. If macOS or another app already uses a shortcut, the row says so. The defaults are Control-Option-Command G (add), P (recall) and L (update layout). Manage has no default shortcut. The shortcuts are saved across app restarts.

The app requests Accessibility permission on first use. Grant it in System Settings and try again. Constellations and recent order are saved across app restarts. Original live windows are identified by process ID, process start time, bundle ID and window ID.

The **Experimental order-aware raise** menu setting is off by default. When enabled, the app waits for each window of the constellation to be focused and clear of overlapping normal windows, then verifies the constellation. If a request or check fails, it retries with the original fixed-delay method and reports a failure if the final check does not pass. Normal-window overlap is a conservative approximation; floating windows and unusual window shapes are not fully modelled.

For diagnostics, set the `OrderDiagnostics` user default to true. The system log then includes window IDs, blockers, errors and elapsed times. The polling timeout does not guarantee a bound on all AX calls. This experimental option still needs wider testing with different apps and Spaces.

Use **Manage constellations…** from the menu to inspect members, remove a window, rename a constellation or delete it. Missing members are marked. On recall, if a saved window is missing, the app looks for accessible windows with the same nonempty app bundle ID and exact saved title. It offers a replacement only when there is one candidate, and asks before reconnecting it. A changed title, duplicate or inaccessible window will remain missing. It never opens an app or document. Entries made by older builds may lack a saved title; remove and add those windows again to enable reconnection.

Press Control-Option-Command-L or choose **Update layout** from the menu and select a constellation to capture its positions and sizes. If any member cannot be read, the previous layout is kept. On recall, the layout is applied relative to the target display. Windows without a saved layout are left as they are. Windows on another Space may not be available to the Accessibility API for layout capture; recall them first if needed. Some apps may reject resizing or movement.

It tries to focus the last window added, not the last one used. Closed windows are reported. Moves are verified individually. The palette has automated ordering, filtering and arrow-navigation checks. Constellation editing, reconnection, persistence and layout have not yet been verified end-to-end. It does not reopen closed windows or implement a spatial view.

When some windows cannot be recalled or laid out, the alert lists each window with the reason. After a move the app waits up to one second for the Accessibility API to list the window before it applies the layout.

## Source layout

- `Sources/main.m`: menu bar app and the `--test-palette`, `--test-panel`, `--test-shortcuts`, `--test-recorder`, `--test-manage`, `--test-alerts`, `--render-palette` and `--render-shortcuts` self-tests. The tests that save use their own defaults suites, so they never change your saved shortcuts or constellations.
- `Sources/Shortcuts.m`: the saved shortcuts and their registration as global hotkeys.
- `Sources/ShortcutsWindow.m`: the Keyboard Shortcuts window and its recorder.
- `Sources/Actions.m`: add, recall, update layout and manage constellations.
- `Sources/Palette.m`: the constellation picker panel. (The code still says "group"; saved data keeps that name.)
- `Sources/GroupStore.m`: saved constellations and recent order.
- `Sources/Windows.m`: window records, reconnection and layout through the Accessibility API.
- `Sources/Spaces.m`: private SkyLight calls to read and move Spaces.

`--render-palette <png> [add|layout|manage|windows|rename|refused|delete] [focus]` writes an image of a palette with sample data. The last four are states of manage. Use `focus` to render the field as it looks live: a focused field draws its text higher than an unfocused one.

## Demo recording

`demo/demo.sh` plays a scripted run with invented TextEdit and Finder windows, so a recording shows nothing personal. Run `sh demo/build.sh` first. It builds a copy of the app with its own bundle ID, so the demo never reads or changes your saved constellations. Then run:

```sh
RECORD=1 REGION=0,40,1152,648 START_DELAY=5 sh demo/demo.sh
```

The recording goes to `build/demo.mov`. `demo/overlay.m` draws the key captions inside the recorded region. Before you start:

- Quit the real Constellations, so the two apps do not compete for the hotkeys.
- Have at least two desktops and start on the first.
- Close other windows on those desktops, hide desktop icons, and turn on Do Not Disturb.
- Keep your hands off the keyboard while it runs.
- Give the app that runs `osascript` Accessibility permission, and give the demo app its own on first launch.

## SkyLight probe

`probe.m` opens a disposable window in a separate process, moves it to another normal Space on the same display with `SLSBridgedMoveWindowsToManagedSpaceOperation`, checks membership, and moves it back. It closes the test window when finished. It needs two normal Spaces on one display. It uses private APIs and is exploratory code, not a window manager.

On 2026-10-27, the probe succeeded on macOS 15.6 (24G84): both cross-process move and return were verified by `SLSCopySpacesForWindows`. The test did not establish SIP status, cross-display behaviour, focus behaviour, or compatibility with other applications and OS versions.

Build with a Nix-provided clang and macOS frameworks:

```sh
nix shell nixpkgs#clang -c clang -fobjc-arc -framework AppKit -framework Foundation -framework CoreGraphics probe.m -o probe
./probe
```

The probe uses `performWithWMBridgeDelegate` as described in the [SkyLight bridge headers](https://gist.github.com/stephancasas-openai/1b31a8d76c6a103e4676ac196e06e9d8). The operation is asynchronous; success is determined from observed membership, not its return value.
