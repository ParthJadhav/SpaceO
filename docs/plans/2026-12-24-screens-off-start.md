# Starting agents while every screen is off

Status: **Proposed, not implemented.** Nothing here changes what SpaceO does. New agent displays are
still refused while no user screen is active.

Date: 24 December 2026. Base commit: `9ba8cf1`. Related issue:
[#38](https://github.com/ParthJadhav/SpaceO/issues/38), which stays open.

## Summary

- **Goal:** let an agent start while the user's screens are asleep, without changing those screens.
- **Problem:** in the one recorded trial, adding an agent display while the screens slept changed
  what macOS reported for a real screen.
- **Proposal:** never add or remove a display while a screen sleeps. Add it while the screens are
  awake, keep it through sleep, and let agents start on the display that is already there.
- **Limit:** if no agent display was attached before the screens slept, SpaceO still refuses.
- **Not proven:** that a kept display survives sleep and leaves the user's screens alone after wake.
  Supervised trials must show that before any agent is allowed to start this way.
- **No screen connected at all** is a different case and a separate, later phase.

"Awake" below means the user's screens pass the check SpaceO already uses before adding a display
(`Stage.admissionFailure`): at least one screen is active with a readable mode, and no screen is
inactive unless it mirrors another. One sleeping, unmirrored screen beside an awake one does not pass.

## What happens today

| Operation | Behavior with every user screen off |
| --- | --- |
| Add a new agent display | Refused before attachment by `Stage.admissionFailure`, for both an empty and an all-inactive inventory. No failure latch is set. `testCreationAdmissionRejectsUnsafeOrUnknownUserDisplays` pins this. |
| Reuse an attached agent display | **Not checked.** `DisplayPool.allocate` and `allocateExclusive` check host health and the display's own validity, not the user's screens. A session can therefore start on a display kept from earlier work. |
| Remove an idle agent display | **Not checked.** `Stage.retire` compares the user's screens before and after removal, but does not ask whether they are awake. The idle timer can remove a display while they sleep. |
| Wake | `DisplayEnvironmentObserver` reports wake and reconfiguration, not sleep. `revalidateDisplays` then looks for lost agent displays and stray windows. It does not compare the user's screens with their state before sleep. |

The two unchecked rows come from reading the source. No failure has been recorded from either. They
matter because this design depends on reuse, and removal is the same kind of change as attachment.

## Evidence

From the [October 4 record](../validation/2026-10-04-report-driven-reliability.md), one Mac:

- With display sleep requested, a short probe still read one active screen and none asleep. A longer
  probe read two online and zero active screens for 20 seconds. The active list alone may therefore
  not show sleep straight away.
- An experimental build attached an agent display in the all-inactive state. A sleeping physical
  screen's **reported mode changed**, so publication failed. No app was launched and no input sent.
- SpaceO kept the display and refused a normal shutdown. Recovery meant waking a screen, ending the
  test process and an operator recovery of the journal. The original screen setup, including modes, came back.
- The experiment was withdrawn. The current refusal then passed a supervised check with no change to
  the screens.

Other records that bear on this:

- In the [July 26 lockout](../incidents/2026-07-26-display-input-lockout.md), only SpaceO displays
  were active while both real screens were online but inactive. Those displays had no owner and followed
  heavy test churn, so it is not the same situation. It is the same *shape* as a kept display during
  sleep, and the reason wake is the first thing to test.
- That incident was cleared by a display sleep and wake, which removed ownerless displays. Whether
  macOS also drops an *owned* display across sleep is unknown.
- An [August run](../validation/2026-08-29-claude-full-feature-regression.md) saw macOS rewrite the
  reported mode of an inactive mirrored screen on attachment and restore it on removal. The October
  change might be the same effect. **The cause is unproven**, and nobody has shown that it is harmless.

No record in `docs/validation/` covers an owned agent display staying attached through sleep and wake.

## Two different cases

| | Screens connected but asleep | No screen connected |
| --- | --- | --- |
| Inventory | Online, none active | Readable, zero displays |
| What is at risk | Mode, position, mirroring and main role of real screens | No screen to change now; the layout macOS restores when one is connected |
| Safe moment to attach | While the screens are awake | None is known |
| Can this design help? | Yes, if a display was attached before sleep | No |
| Plan | This document | Separate phase with its own design and trials |

A closed laptop lid or an unplugged monitor can move a Mac from the first case to the second. An
unreadable inventory is neither case. It stays unknown and is refused.

## Recommendation for sleeping screens

1. **Attach only while awake.** `Stage.admissionFailure` does not change.
2. **Keep the display through sleep.** Do not remove any agent display while a screen sleeps. This
   covers the idle timer, `pool trim`, `pool remove`, failed-session cleanup, `daemon stop` and
   `daemon restart`. The common point is `Stage.retire`, which already reads the user's screens before
   it starts a removal. A refusal there must happen before the pending marker is written and leave the
   display owned, valid and unlatched, as a settling refusal does now. The idle timer should check
   first and try again later, because it never retries a removal that was attempted and failed.
3. **Reuse it.** A session may start on a kept display with a free tile and the requested size. This
   makes no change to the display graph. If none fits, refuse with a message that says to wake a screen.
4. **Remove it after wake.** Wait until the screens are awake and settled, then apply the normal
   retirement rules and before/after comparison.

To detect sleep, combine the active list, `CGDisplayIsAsleep` and the workspace's screen sleep and
wake notifications. If they disagree, the state is unknown and nothing is added, removed or reused.

SpaceO would record the user's screens while awake and compare them after wake. A difference pauses
reuse and removal and is reported. SpaceO cannot tell its own effect from a person moving a monitor,
so it must not "repair" the difference.

### What it costs

- **Memory.** A kept display holds its framebuffer for the whole sleep. The pool counts four bytes per
  requested pixel, about 8 MB at 1920×1080. The real HiDPI cost has not been measured.
- **Five-minute retirement.** The newest idle display is retired after five minutes today, added for
  [#71](https://github.com/ParthJadhav/SpaceO/issues/71). Holding it through sleep makes an exception.
  Having one ready *whenever* the screens sleep needs a longer exception while awake too.
- **A visible extra display.** It stays in System Settings, and the pointer can still cross onto it.
- **Slower shutdown.** Stopping or updating SpaceO would wait for a screen to wake.
- **ColorSync.** macOS can keep polling ColorSync for an attached display. The load over a long sleep
  has not been measured.

### What it does not solve

- An agent cannot start after a reboot, crash or update until a display has been attached while awake.
- SpaceO does not keep the Mac itself awake. If the computer sleeps, agents stop.
- Screens that turn off usually also lock the session. App control under a locked session needs its
  own evidence; trials must record the lock state.
- An app window adopted from the user has no awake screen to return to, so ending that session may
  stay incomplete until wake.

## Rejected approaches

| Approach | Why not |
| --- | --- |
| Ignore a changed mode on a sleeping screen | It removes the check that caught the problem. The cause is unproven, so a real change would look the same as a harmless one. |
| Set the user's modes or positions back afterwards | It adds another change to a graph in an unknown state. Changing display origins has already caused display loss and is banned in [AGENTS.md](../../AGENTS.md#safety). |
| Wake the screens silently | It lights up someone's room or office without asking and may expose the desktop. Waking stays a person's choice. |
| Attach anyway, then remove on failure | Removal is a second change while the screens sleep. In the recorded trial SpaceO refused it as unconfirmed. |

## Refusal rules

These extend [DISPLAY_SAFETY.md](../DISPLAY_SAFETY.md); none of its checks is relaxed.

| Condition | Required result |
| --- | --- |
| Inventory unreadable, malformed or over its bound | Refuse to add, remove or reuse. Never treat it as "no screens". |
| Sleep signals disagree | Unknown: refuse all three. |
| Screens sleep, wake, connect or disconnect **before** a change starts | Abandon it with no change made and no latch. Keep any display that is already attached. |
| The same **during** a change | Fail verification, latch and keep the display owned, as today. A check cannot be atomic with the macOS call, so this gap can be narrowed but not closed. |
| ColorSync identity or state unknown, or host health blocked or stale | Refuse. A verified memory-idle exit is still accepted as idle; any other exit is unknown. |
| Kept display missing, inactive, overlapping, or without its own Space | Do not reuse it. Do not attach a replacement until the screens are awake. |
| Owner process crashes or is killed while screens sleep | macOS removes the display and SpaceO cannot prevent it. The next owner must not attach until the screens are awake and no unowned SpaceO display is online. |

The last rule has a gap. The journal records pending changes, not an attached display, so a crash
between changes leaves it `ready`. A later change should record that a display is held through sleep,
so the next owner knows the user's screens were never compared afterwards.

## Later pull requests

Each step needs its own approval, and the first failed trial stops the sequence.

| Step | Change | Gate before the next step |
| --- | --- | --- |
| 1 | Detect sleep and defer removal while screens sleep. Settle the reuse question below. Agents still cannot start because of this work. | Simulated tests for every refusal rule, then trials A, B and E. |
| 2 | Compare the user's screens before sleep and after wake. Record a held display in the journal. | Trials A, B and E again on the new revision, plus C. |
| 3 | Allow a session to start on a kept display while screens sleep, off by default. | Trial D, repeated on each supported macOS version and on built-in, external and mirrored setups. |
| 4 | Decide whether to turn it on by default and update the user documentation. | Owner decision based on the recorded results. |
| Separate | Design for a Mac with no screen connected. | Its own plan. |

### Supervised trials

Run them only on a reserved Mac under [LIVE_TESTS.md](../LIVE_TESTS.md), with someone able to wake
the screens and recover the machine.

| Trial | Steps | Passes when |
| --- | --- | --- |
| A. Kept display | Attach while awake, start nothing, sleep the screens, wake them, remove. | The display is still owned, active and in its own Space; the user's screens match exactly after wake and after removal. |
| B. Deferred removal | Let the idle deadline pass, and request a trim and a stop, during sleep. | Nothing is removed or latched during sleep; removal is clean after wake. |
| C. Memory-idle ColorSync | Repeat A when launchd reports a verified memory-idle ColorSync exit. Wait for that state; never force it. | Same as A, with lifecycle and health ready throughout. |
| D. Real use | With step 3 enabled, start a session on the kept display during sleep, then launch, read, click, type, capture and end it. | The workflow and isolation checks pass and the user's screens match after wake. |
| E. Changed evidence | Wake a screen or connect a monitor just before a planned change. Unreadable inventory, ColorSync and health are injected in simulated tests, not forced on a real Mac. | SpaceO refuses, changes nothing further and leaves no unowned display. |

Every run records the macOS build, SpaceO revision, toolchain, starting display and ColorSync service
state, lock state, each action with its time, and the full display inventory before, during and after.
Runs that use the testing-host override are diagnostic only and must say so.

**Stop at once, keep the evidence and do not rerun if:**

- a user screen does not come back on wake, or its mode, position, mirroring or main role differs;
- a kept display disappears, becomes inactive or loses its Space;
- the safety circuit latches, or health or ColorSync state becomes unknown;
- any SpaceO display is left without an owner.

If trial A fails because sleep itself drops or changes displays, this approach is wrong. Close it and
keep today's refusal.

## Decisions for the owner

1. **Reuse today.** An agent can already start on a kept display while the screens are off, because
   reuse is not checked. Should step 1 block that until step 3? *Recommended: yes*, so that "agents
   can't start with screens off" is true in every case.
2. **How long to keep a display.** Only hold one that happens to be attached when the screens sleep,
   or keep one ready all the time? *Recommended: hold only, by default, with an opt-in setting to keep
   one ready.* Without the setting, a screens-off start works only soon after earlier agent work.
3. **Stopping during sleep.** Should `daemon stop` refuse, or wait for wake? *Recommended: refuse with
   a clear message.* Ending the process by force stays a separate operator action.
4. **A screen that never wakes.** Removal would be deferred for as long as it sleeps. Is a manual,
   confirmed override wanted? *Recommended: not until trials show what removal during sleep does.*
5. **No screen connected.** Is this needed soon enough to plan now? *Recommended: wait for trial A.*
