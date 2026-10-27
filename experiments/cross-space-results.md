# Cross-Space Accessibility investigation

2026-10-27, macOS 15.6. A test group had two windows move to the target Space, but their layouts could not be applied because the app could not find the windows through Accessibility. The experimental order check also could not confirm the final order.

A read-only diagnostic later found both windows in the saved group on-screen, in the current Space and present in their applications' Accessibility window lists. No normal-level overlap blocked either window at that point. This snapshot does not establish what happened during the earlier summon.

The disposable TextEdit/Finder cross-Space smoke test moved both windows to another normal Space and back. The layout lookup succeeded before and after app activation for both windows. This did not reproduce the reported failure.

The preview now checks Accessibility permission before summoning. If a saved layout lookup cannot find a window after its move, it activates the owner and retries once. A persistent failure is still reported. Focused tests cover retry success, retry failure, and unrelated errors, but the reported ChatGPT/Claude case remains unverified.
