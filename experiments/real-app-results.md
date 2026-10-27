# TextEdit and Finder focus trials

2026-10-27, macOS 15.6. Each trial used two TextEdit documents, a Finder window and a separate control app window. All began on the same Space. The probe verified that the control began above all three targets. It checked order and final focus immediately after the action and again after 150 ms.

The smoke test passed one trial per AX method. In the first batch, each AX method passed five of five trials after settling. Zero-delay action time was 25–64 ms; the fixed 80 ms loop was 255–269 ms. The first batch did not record immediate order.

The second batch recorded immediate order:

| Method | Time in ms | Immediately ordered | Ordered after settling | Focus after settling | AX errors |
| --- | --- | --- | --- | --- | --- |
| 80 ms per window | 262–268 | 5/5 | 5/5 | 5/5 | 0 |
| No wait | 40–59, plus one 1512 ms outlier | 0/5 | 4/5 | 5/5 | 1 |
| Observer plus 5 ms polling | 36–66 | 2/5 | 5/5 | 5/5 | 0 |
| SLS ordering plus final AX focus | 5–37 | 0/5 | 0/5 | 5/5 | 0 |

All SLS order calls returned errors. The initial SLS run that printed error 1000 had an invalid baseline, so it does not establish the error code for the valid real-app runs.

Immediate focus was true in every second-batch trial, including those in which order was still wrong. Focus alone is therefore not sufficient evidence that every window has reached the front. The probe polls focus alongside an AX observer; it does not yet record whether observer registration or notifications succeeded.

These are small, single-machine samples. They do not verify immediate keyboard input, different application types, cross-Space moves, or whether target windows cover arbitrary unrelated windows. Do not remove the delay based on this test alone. The fixed loop also waits after its last window; the hybrid test below measures the effect of omitting that wait.

## Hybrid test

The hybrid requests activation and AXRaise, then polls until the current target is both focused and above the known control window. It gives up after 250 ms per target. A smoke test exposed another 1.75 s AX error in the fixed-delay baseline; that run predated per-call diagnostics. After adding diagnostics, a second smoke test passed. The following five-trial batch had no AX errors, slow calls or polling timeouts:

| Method | Action time | Ordered immediately | Ordered after 150 ms |
| --- | --- | --- | --- |
| 80 ms per window | 258–265 ms | 5/5 | 5/5 |
| 80 ms except final window | 175–195 ms | 0/5 | 5/5 |
| Focus and order polling | 65–97 ms | 5/5 | 5/5 |

All three methods had the final window focused immediately in all five trials. This is a useful lead, not evidence of general reliability: the probe compares against one known control, all windows are on one Space, and its polling timeout does not bound synchronous AX requests. The previous 1.5 s error did not recur with diagnostics, so its cause remains unknown.

## General overlap checker and app functions

The general checker compares each member with overlapping normal-level non-group windows, not just the known control. It excludes the group's own windows, fully transparent windows and the calling app's windows. Missing metadata does not count as success.

In a later five-trial real-app batch, the probe exercised the app's actual `WindowRaiseChecked` and `WindowIsFocused` functions along with the general checker. Action times were 58–97 ms. All five had the expected control order, general overlap result and final focus immediately and after settling. This did not exercise the full `ActionSummonGroup` UI, Space transfer, or the fallback path.

In that batch, two fixed-delay trials hit `kAXErrorCannotComplete` (-25204) when reading TextEdit's AX window list, each after about 1.5 seconds. One other general-check smoke test reported the same error. The error identifies failed AX messaging, but does not establish why TextEdit could not respond. The checked path sets a 250 ms AX messaging timeout where supported; not every operation is guaranteed to respect that bound, and the original fallback can still block.
