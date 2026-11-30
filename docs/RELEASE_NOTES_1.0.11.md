# SpaceO 1.0.11

This maintenance update fixes two admission refusals reported in
[#71](https://github.com/ParthJadhav/SpaceO/issues/71).

- **Occasional swap-ins no longer latch the display safety circuit.** A Mac that has been up for
  days keeps old pages in swap and reads a few back now and then, at normal memory pressure and
  with nothing swapped out. Earlier versions refused any swap-in, and the refusal latched the
  circuit until operator repair ([#64](https://github.com/ParthJadhav/SpaceO/issues/64)). Swap-ins
  alone are now admitted up to 1,024 pages per five-second sample. Any swap-out, a larger
  swap-in burst, non-normal memory pressure, ColorSync load and unreadable counters still refuse
  and latch.
- **A connected Sidecar iPad no longer refuses every session.** An active user display that
  publishes no CoreGraphics display mode is admitted when another active display has one. It
  still needs readable, positive bounds, and any change to it while SpaceO attaches its display
  still refuses. The refusal now names the display that failed.
- **Clearing an old latch.** A `swap_activity` latch recorded by an earlier version stays until
  cleared. After updating, stop all display owners and run
  `spaceo safety clear-host-health --operator`.

## Validation and limits

The release source passed the deterministic suite (including new tests for the reported swap-in
counts and a mode-less display), the optimized warnings-as-errors build, the MCP smoke check, the
release-security and live-test gate tests, and hosted CI.

This is an owner-directed maintenance release with a qualification exception. The release was
prepared from an agent session on the owner's active desktop, where the live suite and the
computer-use matrix must not run, so the full live suite, the computer-use matrix and
signed-artifact behavior qualification are missing for 1.0.11. No Sidecar device or long-uptime
swap host was exercised; the Sidecar shape comes from the reporter's diagnosis. None of these is
relabeled as passed.

Not changed in this release: the idle display retained after the last session, and macOS
shifting a user display to make room ([#70](https://github.com/ParthJadhav/SpaceO/issues/70)).
Runtime health refusal, creation budgets and owner retention remain enforced. Version 1.0.10
remains available for rollback.
