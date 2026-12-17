# Multi-agent reliability review, December 17

Reviewed upstream `163798f` (1.0.11) and the 13 GitHub issues available on December 17.
The implementation and an independent architecture review reached the same conclusion.
Keep the shared daemon, tiles, process identity checks and serialized display mutations.
The main scaling constraint is the time one agent can hold up unrelated work.

## Boundaries that matter

- A single writer owns the display graph, persistent creation budget and session ledger.
  Per-session actors alone cannot order two changes to the same desktop. Keep the gate for
  mutations and final admission. Release it while waiting for a second screen to settle,
  rechecking the pool on wake. A free tile can satisfy the request without an attachment.
- The caller's lease determines whether window discovery is necessary. In the same three-app
  fixture, the upstream daemon made three provider calls for an owner of one session and
  three for an observer. After scoping, those counts are one and zero. An operator still
  makes three. This measures work avoided, not wall latency or CPU on a real Mac.
- A slot needs its own reservation identity. A regression reproduced both a shared tile and
  an exclusive display being released after reassignment. Releasing either stale handle
  now leaves the new reservation intact. A failed immediate removal remains retryable by
  its original handle until reuse.
- Separate a known idle graph from an unresolved graph. A swap-only refusal while idle
  needs fresh evidence. Pending mutations, uncertain removal, missed watchdog deadlines
  and failures with a live display still require containment. A quiet, ownerless daemon
  stops sampling after 30 seconds of settled evidence. This eliminates two process listings
  and four launchd queries per subsequent interval until display work resumes.
- A disconnected client can leave queued input behind. Check the socket and a monotonic
  deadline at admission. An effect that already began may complete. This does not provide
  exactly-once delivery, and callers must observe the target before replaying an action.

## Issue dispositions

| Report | Source disposition and evidence still needed |
| --- | --- |
| [#71](https://github.com/ParthJadhav/SpaceO/issues/71) | 1.0.11 admitted small swap-ins and a mode-less active companion beside a qualified display. Doctor now checks the same user graph, with an optional independent health interval. Expire the final idle framebuffer at five minutes when health permits. Confirm with real Sidecar and long uptime. |
| [#70](https://github.com/ParthJadhav/SpaceO/issues/70) | Never accept a shifted desktop or programmatically reset origins. For an exact first-display insertion, wait for fresh settling, remove the unpublished display once, and verify the original inventory and configuration. Refuse later attempts on the last conflicting layout in this daemon. A first attempt can move the monitor, and the layout still cannot host a session if the OS inserts the virtual display there. Hardware trial pending. |
| [#66](https://github.com/ParthJadhav/SpaceO/issues/66) | Previous releases removed the historical WindowServer diagnostic check. An idle swap-only refusal now remains temporary. A restart reports the actual persisted reason. Existing latches still need operator recovery. |
| [#65](https://github.com/ParthJadhav/SpaceO/issues/65) | Contributor design request. See the portability recommendation below. No Linux implementation or CI commitment. |
| [#64](https://github.com/ParthJadhav/SpaceO/issues/64) | Preserve the 1,024-page swap-in allowance and zero swap-out admission limit. Surface deltas, preview and LaunchAgent lock guidance. Never relax a live-owner or pending journal failure. |
| [#54](https://github.com/ParthJadhav/SpaceO/issues/54) | Closed. The bounded read-only query path keeps verified snapshots. A mutation behind a wedged worker retains its own hard deadline. See DisplayLifecycleContainmentTests. |
| [#53](https://github.com/ParthJadhav/SpaceO/issues/53) | Closed. AgentFocusGuardTests cover identity and focus repair. Repeat the managed Chromium popup workflow with an unrelated agent active during qualification. |
| [#47](https://github.com/ParthJadhav/SpaceO/issues/47) | Closed. Retain offscreen owner lookup and per-row discovery failures. AccessibilityBlackoutWindowTests now also check that foreign apps receive no discovery calls. |
| [#38](https://github.com/ParthJadhav/SpaceO/issues/38) | The empty-display proposal was withdrawn. Empty/inactive graphs still refuse before mutation. Real launchd memory-idle ColorSync evidence remains outstanding. |
| [#36](https://github.com/ParthJadhav/SpaceO/issues/36) | Closed. Keep verified launchd idle states, launch-count reconciliation and unknown-state refusal in DisplayHostHealthTests. |
| [#34](https://github.com/ParthJadhav/SpaceO/issues/34) | Closed. Preserve bounded service sampling and explicit unavailable-input reporting. The preview is independent of any persistent recovery decision. |
| [#30](https://github.com/ParthJadhav/SpaceO/issues/30) | Closed. NativeTextInputTests cover replace, select-all and empty replacement. |
| [#29](https://github.com/ParthJadhav/SpaceO/issues/29) | Closed. ScreenshotCaptureTests cover missing parent chains and blocked directories. |

## Portability recommendation for #65

Review a small portable-core build change first. Keep the wire contract and capability
vocabulary common. Isolate lifecycle ownership, launch, input, capture and accessibility
behind backend interfaces once a second implementation can exercise them. Use Swift Crypto
on Linux instead of maintaining digest and HMAC code. A Linux CI lane can test a private
Xvfb display, session-specific accessibility bus and the absence of any fallback to the
host seat. Keep separate macOS checks on shared changes. These are recommendations for
maintainers, not acceptance of the proposal.

## Deterministic verification

On macOS 27.3 with Swift 6.4.2, `make verify-release` built the optimized executable
and passed 1,934 XCTest cases, 32 Node tests, installer checks and the MCP smoke test
covering all 35 tools. The regression tests use inert displays, simulated health samples
and local sockets. They exercise both successful restoration and refusal when the evidence
changes. They cannot establish how WindowServer will restore a physical monitor.

## Qualification still required

Use a reserved graphical login and [the supervised live procedure](../LIVE_TESTS.md).
Record the build, toolchain, baseline topology, exact app versions and independent cleanup
evidence. Neither a successful probe nor a deterministic fixture qualifies this revision.

1. Repeat create, work, destroy and reuse with two and four controllers, both tiled and on
   separate screens. Record queue latency, heartbeat failures, attachment counts, rejected
   commands and ownership after each step. Check pointer, focus and Space before and after.
2. Repeat the offset external-monitor layout from #70. Confirm the user graph exactly
   matches baseline after a refused insertion. A second attempt in the same daemon must
   leave the creation budget unchanged. Verify a different arrangement independently.
3. Repeat on a Sidecar host, a long-uptime Mac and a host with a verified idle ColorSync
   service. Check inactivity beyond the retention window and subsequent cold admission.
   Never induce pressure or service failure on a live desktop.
4. Run the full live and computer-use gates with retained evidence before qualification.
   Stop on unverified cleanup. Follow [display recovery](../DISPLAY_SAFETY.md) before
   further display work.

Actual attachment, removal and synchronous app calls still occupy the command path.
Measure these separately before introducing two-phase pool reservations or allowing more
concurrent input. Capture content enumeration and HiDPI footprint also need real profiling.
No conclusion about throughput, sustained uptime or safe unattended deployment follows from
the synthetic call counts.
