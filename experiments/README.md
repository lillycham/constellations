# Focus ordering experiment

By default the probe launches four temporary windows in separate child processes. With `--real`, it opens two uniquely named temporary TextEdit documents and one Finder window, plus a control window from its own child process. It compares the existing 80 ms AX loop, a zero-delay AX loop, an AX observer with bounded focus polling, and a private SkyLight ordering attempt. It records elapsed action time and checks window order and final focus, both immediately and after a short settle period.

The real-app mode requests Automation access to TextEdit and Finder. It closes only the uniquely named documents and Finder window it created, then removes its temporary directory. It does not quit or restart either app. If cleanup fails, it reports the retained temporary directory.

Compile with a Nix-provided clang. The named app bundle needs Accessibility permission for the AX tests. No permission prompt appears in a normal run; use `--request-access` to request it.

```sh
sh experiments/build-focus-probe.sh
build/FocusProbe.app/Contents/MacOS/FocusProbe --request-access
build/FocusProbe.app/Contents/MacOS/FocusProbe
build/FocusProbe.app/Contents/MacOS/FocusProbe --real-smoke
build/FocusProbe.app/Contents/MacOS/FocusProbe --real
build/FocusProbe.app/Contents/MacOS/FocusProbe --hybrid-smoke
build/FocusProbe.app/Contents/MacOS/FocusProbe --hybrid
```

`--sls-only` can run without Accessibility access. Its `control_started_above_targets` field must be 1 for an ordering result to be valid.

On macOS 15.6, with the probe as an accessory app and four separately bundled copies of the same test program, each method had five trials with valid starting order. All three AX methods placed every target above the control and focused the final target in every trial. The 80 ms loop took 261–303 ms, the zero-delay loop 12–23 ms, and the observer plus 5 ms polling loop 23–37 ms. Each trial used a 150 ms settle period after the action; those times exclude it. Observer registration can fail and then the method polls, so these timings do not prove notifications arrived or that a user can interact immediately.

All three `SLSOrderWindow` calls returned errors in each of five valid trials. The target windows did not all rise above the control. Earlier tests reported error 1000, but some had invalid starting order; the error does not establish why the call failed.

See `real-app-results.md` for the subsequent TextEdit and Finder trials. Run more trials with varied apps, other Spaces, and obscured windows before changing the app. Earlier failed AX trials had invalid setup because the probe itself ran as a regular foreground app; the harness now uses accessory activation.

The hybrid waits for each target to be both focused and ordered above the control, polling at 5 ms intervals for up to 250 ms. The timeout bounds only this polling loop: AX calls themselves can block longer. The control is a known window that the test starts above every target; a production implementation needs a general definition of the desired order.
