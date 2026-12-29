# Changelog

All notable user-visible changes are recorded here. SpaceO follows
[Semantic Versioning](https://semver.org/spec/v2.0.0.html) and uses the structure from
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Added

- `spaceo doctor` tells you when a newer release exists, in one line with the version, the upgrade
  command and a link to the release notes. `--json` has the same details under `update`. The check
  waits at most 3 seconds, prints nothing when offline, never changes the exit code and downloads
  nothing. Skip it with `--no-update-check`.
- `spaceo key` and `spaceo_press_key` accept the punctuation keys ``, . / ; ' [ ] \ - = ` ``, in
  native apps and web pages, so `cmd+,`, `cmd+-` and `/` work. Use `plus` for `+`, as in
  `cmd+plus`. Keys follow the US layout; another keyboard layout may hit a different key in
  native apps. A native Command shortcut that is copy, cut or paste in the active keyboard layout,
  such as `cmd+.` on Dvorak, is refused so it can't reach your clipboard.

### Fixed

- Viewer Control now cancels a paste before sharing personal text if restoring the session
  clipboard would exceed the daemon's request limit.
- Viewer now sends ⌘V to the window receiving keyboard input, even when another app has a
  larger window. Before the first click or keystroke, each paste checks the current front
  window. Viewer blocks paste if the target is unavailable and asks again if you switch
  windows during confirmation, whether by clicking or with a shortcut such as ⌘N. Paste
  stops if the window loses focus or leaves the session, and never moves focus back.
  An app that does not report its focused window accepts paste while it has only one window.
  In a managed browser, paste goes to the page SpaceO is attached to when it is the one
  showing in the window you clicked, and is refused when DevTools cannot tell.
  Rapid pastes run in order using the text copied at each shortcut. Releasing Control
  cancels waiting pastes and still lets Viewer restore the session clipboard.
  A newly launched app accepts paste once the session refreshes, without another click.
  The six-second confirmation window starts at the first shortcut. Viewer keeps your
  text out of the agent’s clipboard and blocks paste on older daemons that cannot
  confirm the destination. If a paste is too long to type within three seconds, Viewer
  inserts it in one step where the field allows it, or refuses before typing anything.
  In display view, select a session before pasting.
- Replacing text in a web page (`spaceo type --web --replace`, or `spaceo_type` with `web` and
  `replace`) failed before typing anything. It now selects the field's contents and types over them.
- Return in a web page (`spaceo key return --web`, or `spaceo type --web --submit`) reported success
  but did not submit forms or add a line in a text area. The page now gets the full key press, for
  Shift-Return too. Return with Command, Control or Option is unchanged.
- `cmd+c`, `cmd+x` and `cmd+v` sent as a separate key-down or key-up, or with a hold, each ran a
  complete copy, cut or paste, so a down and up pasted twice. They are now refused with
  `bad_request` before the clipboard or the app is touched. Ordinary taps are unchanged.
- In a SpaceO browser, `cmd+c`, `cmd+x` and `cmd+v` always acted on the page, so a cut meant for
  the address bar could delete the page's selected text. They now act on the browser's own controls
  with `web: false` or after a click on one. The page is still the default when there was no click.
- A key held down in one app was forgotten when its key-up went to another app, so SpaceO never
  released it. Held keys are now tracked per app until that app gets the key-up, 10 seconds pass or
  the session ends. The same key can be held in two apps, and `enter` and `return` count as one key.
- Key presses in web pages now work for every key SpaceO accepts, including letters, digits,
  space, Page Up/Down, Home, End, forward delete and F1–F12. Clipboard shortcuts are still refused,
  including Shift-Forward Delete, which Chromium treats as Cut.
- Dragging from coordinates to an element (`spaceo drag --x 10 --y 20 --to-element 9`, or
  `spaceo_drag` with `x`, `y` and `to_element`) always failed asking for a destination. It now
  ends at the element, in native windows and web pages. Combining `web` page coordinates with a
  native element is refused, because the two use different coordinate spaces.
- Relative and `~` paths given to `spaceo screenshot -o`, `spaceo run` and
  `spaceo session create --app` now resolve against the folder you run the command from. They
  used to resolve against the daemon's folder, so a screenshot could land elsewhere or fail and
  `spaceo run TextEdit notes.txt` could look for the file in the wrong place. App names, bundle
  identifiers and URLs are unchanged.
- Retry and reclaim times for abandoned sessions now use each session's own grace period.
- Opening a URL in a new tab (`spaceo open-url <URL> --new-tab`, or `spaceo_open_url` with
  `new_tab`) now waits for the page to load, up to `timeout`, and reports its final title and
  URL. It used to report `load: complete` as soon as the tab existed. A page that is still
  loading is now reported as `load: timeout`.

## [1.1.2] - 2026-12-22

### Added

- `spaceo doctor` identifies the edges where the pointer can cross from your desktop onto
  an active virtual display. The check only reads the current display arrangement.

### Fixed

- Display creation failures now point to `spaceo doctor`. The agent playbook distinguishes
  these failures from pool limits so agents leave existing sessions alone on a safety refusal.

## [1.1.1] - 2026-12-18

Version 1.1.0 was tagged but not published. Its changes first ship in 1.1.1.

### Fixed

- A burst of reads from swap on a Mac with normal memory pressure could leave an empty
  screen attached and prevent SpaceO from quitting. With a verified screen and no swap-outs,
  SpaceO pauses work until two quiet intervals pass. Idle cleanup then resumes. This change
  preserves existing safety blocks and the checks before every display change.
- In SpaceO Viewer, **Remove Display** could be confirmed and appear to do nothing. The
  refusal showed for about two seconds. A refused action now stays at the top of the
  window, in Settings too, until you dismiss it or it no longer applies.
- The Viewer did not show when SpaceO had blocked display changes. It now shows
  **SpaceO needs recovery** with the reason. **Remove Display** opens the recovery sheet
  when removal cannot work.

### Added

- **Recover** in the Viewer restarts SpaceO into the Viewer's version. For a blocked
  SpaceO it stops it, clears the block once the Mac is ready, and starts it again. If
  SpaceO cannot stop because it still holds a display, the sheet offers **End SpaceO**.
  That needs a second confirmation and a fresh check of the Mac, and applies only to the
  SpaceO process that refused. Recovery is reported only after the Viewer has read the
  saved safety state and seen its own version running. The version notice is now a
  **Restart** button.

### Changed

- The Viewer uses less text. Banners, notices, Settings, the setup guide, confirmations,
  tooltips, notifications and activity entries are shorter. Activity entries with nothing
  to add show only a title.

## [1.1.0] - 2026-12-17

### Added

- SpaceO Viewer groups requests for help under **Needs You**. Pause or take control beside
  the task title, switch between shared screens, and open **Details** for session information
  or activity. A floating control bar keeps zoom and screen selection below the picture.
  The Viewer uses Liquid Glass on macOS 26 and later, with a frosted appearance on older Macs.
  The new setup guide and sidebar link directly to agent connections.

### Changed

- Session listings refresh only the caller's sessions. Other agents' windows, action details,
  titles and handoff notes stay private. Operators can still inspect all sessions.
- A late release cannot free a reused tile. While a second screen waits for ColorSync, another
  agent can renew a lease or release its screen. Queued controller work now checks the client
  connection and its admission deadline before starting. Renewals can also complete during
  attachment, idle retirement and pool trimming, with live geometry omitted from the reply.
- A disconnect during attachment releases the reservation before session publication. A
  disconnected batch preserves completed steps and skips further actions.
- A listing takes one display geometry observation per shared screen. Shorter safety journal
  updates cover the old record in one write while retaining the same file lock.
- The last idle display expires after five minutes. Other empty displays become eligible for
  retirement after 15 seconds each. Reuse cancels expiration for that display (#71).
- Paging and warning-level pressure on a verified idle graph now refuse temporarily. Expired
  idle samples require fresh observations. Existing failures stay latched. Doctor
  shows the paging limits and supports a read-only `--sample-health` preview (#64, #66, #71).
- If macOS inserts the first virtual display between monitors and shifts a monitor by exactly
  its width, SpaceO can remove that display after settling and verify restoration before
  refusing the session. Unverified cleanup still blocks work (#70). Hardware validation pending.

See the [release notes](docs/RELEASE_NOTES_1.1.0.md) for update instructions, rollback and
the limits of isolated testing.

## [1.0.11] - 2026-11-30

- A Mac that has been up for days no longer latches the display safety circuit on an occasional
  swap-in (#64, #71). Reading old pages back from swap, at normal memory pressure with nothing
  swapped out, is admitted up to 1,024 pages per five-second sample. Any swap-out, a larger
  swap-in burst, non-normal memory pressure and ColorSync load still refuse and latch.
- A connected Sidecar iPad no longer refuses every session (#71). An active user display that
  publishes no CoreGraphics display mode is admitted when another active display has one; it
  still needs readable, positive bounds, and any change to it during display creation still
  refuses. The refusal now names the display that failed.

Owner-directed maintenance release with a qualification exception: the full live suite, the
computer-use matrix, signed-artifact behavior qualification and a Sidecar or long-uptime swap
hardware run were not done for this release. See the [release notes](docs/RELEASE_NOTES_1.0.11.md).

## [1.0.10] - 2026-11-08

- A WindowServer crash or watchdog report from earlier in the boot no longer blocks display
  creation until the Mac restarts. With display identities bounded and ColorSync residue removable
  (RA-057), the owner retired that admission check: neither the daemon nor the live-test
  preflight reads DiagnosticReports, and host-health reports drop `windowServerDiagnosticReports`
  and the `recent_windowserver_diagnostic` reason. Current ColorSync load, memory pressure, swap
  and creation budgets still refuse. A `recent_windowserver_diagnostic` latch recorded by 1.0.9
  or earlier can be cleared with `spaceo safety clear-host-health --operator`.
- Internal cleanup with no intended behavior change (#67). Each MCP tool is defined once, and
  request limits and vocabularies are defined once on the type that enforces them. `tools/list`,
  accepted arguments, refusal messages, CLI help and the daemon protocol are unchanged. Unused
  members of the internal `SpaceOKit` module were removed; it is built into the CLI, daemon, MCP
  server and Viewer and is not distributed or supported as a library.

Owner-directed maintenance release with a qualification exception: the full live suite, the
computer-use matrix and signed-artifact behavior qualification were not run for this release.
See the [release notes](docs/RELEASE_NOTES_1.0.10.md).

## [1.0.9] - 2026-10-16

- Stop growing macOS's display state with every virtual display (RA-057). SpaceO gave each
  attachment a new random serial, and macOS keeps a ColorSync device registration, a display
  profile and WindowServer mappings for every serial it sees. ColorSync re-reads that registry
  for each display request, so on a heavily used Mac every display change got slower until
  ColorSync saturated and WindowServer's watchdog ended the login session. Serials now come from
  a bounded, deterministic set per display size (32 slots), so re-creating a display reuses its
  identity; an identity macOS restores into an unusable state is rejected and retired for good.
- `spaceo doctor` reports leftover SpaceO display identities, and the new
  `spaceo safety clean-display-identities --operator` lists them;
  `sudo spaceo safety clean-display-identities --apply --operator` backs up and removes only
  SpaceO's ColorSync registrations and profiles. Log out and back in afterwards. On the
  development Mac it removed 525 registrations and 763 profiles, and ColorSync's display requests
  stopped as soon as it finished.
- The reserved testing-host override (`SPACEO_LIVE_TESTS=1 SPACEO_TESTING_HOST=1`) no longer
  waives measured ColorSync load. Display changes wait for ColorSync below 25%, measured after
  the previous change, and the live-test preflight refuses at 50% as in normal mode. Display
  attachments can leave macOS polling ColorSync long after the display is gone, and runs that
  ignored that load ended the login session.
- A display whose mode settings macOS refuses is now kept and rejected instead of being released
  implicitly.

Owner-directed maintenance release with a qualification exception: normal admission correctly
refused display creation on the only test host for the rest of its boot after a WindowServer
watchdog report, so the live checks ran under the testing-host override, and signed-artifact
behavior qualification remains incomplete. See the [release notes](docs/RELEASE_NOTES_1.0.9.md).

## [1.0.8] - 2026-10-16

- Return activation to the person when an agent app takes it, for example Chrome showing a
  page's popup window (#53). The daemon follows public activation notifications and
  re-activates the person's previous app with public activation, usually within tens of
  milliseconds. Agent receipts report the event as a warning, and background events publish
  `isolation.activation_restored`. Pointer breaches, returns whose route is not fully confirmed,
  and apps that keep re-taking activation still report a breach and pause. Following these
  notifications also keeps the daemon's frontmost-app view current, so a resolved breach no
  longer lingers for seconds.
- Keep a slow read-only display query from latching the persistent safety circuit. A geometry
  or Space read that outlives its one-second deadline now keeps the last verified snapshot and
  logs `display.query.slow`; a mutation that cannot run behind it still opens the circuit at its
  own deadline (#54).
- Resolve the owner of an ordered-out window. The single-window Core Graphics query answers
  only for on-screen windows, so a closing Chrome sign-in popup that still had WindowServer
  geometry failed every window read in its session with "known window owner is unavailable"
  for up to a minute (#47).
- Keep `session.list` working when one session's window discovery is incomplete. The row keeps
  its last-known windows and reports `windowDiscoveryFailure`; commands still refuse. One
  listing refreshes every session under a shared four-second budget, each getting a fair share
  of what remains; cancellation still stops the listing. The Viewer marks a
  session whose windows may be out of date.
- Report a running LaunchAgent as running in `doctor`: nested `launchctl print` blocks no longer
  override the service's own state. Re-check MCP daemon drift against the daemon answering now,
  so a replaced daemon's old version is not reported.

- Preserve AX provider failures during snapshot window-root lookup instead of reporting a
  missing window. Apply the existing bounded retry and shared traversal budgets.

- Keep failed web verification reads distinct from absent page events. Resolve hover and
  text-input targets from current page references instead of guessed offsets or fixed indices.

- Include timestamped, content-free console observations in live host-health reports. Mark
  unavailable values as unknown and undocumented lock flags as diagnostics; they do not
  alter health admission or testing overrides.

- Continue bounded native launch readiness past an invalid AX element when a later window
  has a resolved identity. Preserve provider failures when none resolves, and keep complete
  window discovery strict before placement.

- Distinguish readable zero-count display inventories from query failure. Unqualified empty
  or sleeping graphs refuse before mutation without incorrectly latching an inventory failure.

- Validate known screenshot targets through their live WindowServer owner, process identity
  and bounds instead of re-reading every application's AX window list. Keep pre-capture and
  pre-publication checks, verify ScreenCaptureKit snapshot geometry, and discover unknown
  targets under the same capture deadline.

- Add an explicit reserved-testing-host mode requiring both `SPACEO_LIVE_TESTS=1` and
  `SPACEO_TESTING_HOST=1`. Bypass host-health admission for diagnostic workloads and allow
  archived idle host-health recovery, while retaining ownership, pending-mutation,
  topology, deadline and cleanup checks. Permit diagnostic rolling creation-rate admission
  while retaining bounded attempt history that constrains later normal runs. Mark overridden
  health and creation-rate admission in reports, including doctor's read-only safety status
  before any daemon owns the journal. The computer-use matrix records the daemon-reported
  override and refuses a daemon whose mode differs from its own environment.

- Allow explicit operator recovery of an idle memory-pressure or swap latch after all display
  owners stop and fresh, settled health passes. Preserve budgets and fault archives; pending
  mutations, ColorSync incidents, diagnostics and timeout faults still refuse recovery.
- Correct improvement-loop cleanup signals, preserve ownership context across date filters,
  distinguish active connections, and record retained create/bulk teardown ownership without
  credentials. Missing leases now report `lease_required` instead of schema friction.
- Refuse special files and bound report reads, records and directory traversal, so a FIFO or
  growing log cannot bypass the report's input limits. A directory given both as a journal
  input and as `--daemon-log` is still searched for daemon logs.

- Stop the timed session janitor after a host-health refusal instead of retrying the same
  sticky failure every three seconds. Retain display owners and passive diagnostics.
- Read the host-health expiry clock under the state lock so a concurrent fresh observation
  cannot be misclassified as a clock reversal and trip a sticky health fault.
- Wait for two consecutive ColorSync CPU intervals below 25% before changing the display
  graph. A settling refusal retains the display without invalidating it; ordinary use keeps
  the existing 50% hard health limit. Report reconfiguration readiness separately in health
  JSON. Retirement's default total budget is 30 seconds, reserving 10 seconds for removal. Bulk
  retirement shares a 25-second deadline and stops at the first refusal. Pending fallback owners
  stay visible in safety, doctor and shutdown reports without being mislabeled as orphans;
  confirmed retirement is an immediate no-op on
  subsequent calls.
- Recheck display admission after persisting its pending marker; acknowledge a safe
  pre-mutation abort before allowing retries. Bound settling waits by a monotonic deadline
  and a 32-caller limit; saturation returns a transient structured resource limit.

Owner-directed maintenance release with a qualification exception: the full live suite stopped
after 4 of 15 passing cases under sustained ColorSync load (RA-057), and signed-artifact behavior
qualification remains incomplete. See the [release notes](docs/RELEASE_NOTES_1.0.8.md).

## [1.0.7] - 2026-10-04

- Pair ColorSync CPU counters with their actual process observation time so slow follow-up
  launchd queries cannot inflate CPU usage and falsely stop display work.
- Keep the most recently used valid idle display, reducing repeated display creation when
  task sizes change. Skip redundant window-position/size writes when exact live geometry
  already satisfies the request.
- Retain content-free launch failure phase and error category before live cleanup can suspend
  a test. Move an app-free browser refusal check to deterministic coverage, avoiding an
  unnecessary live display cycle.
- Require live XCTest postflight to retain a ready native lifecycle and health circuit, even
  when the independent host helper passes. Preserve the initial unused sampler for cases that
  never create a Stage. Add missing-destination window cleanup coverage and stabilize the
  recording timeout regression's healthy recovery capture.

The WindowServer/ColorSync freeze remains unresolved. One modified-build native workflow passed;
full live and signed-artifact behavior qualification remain incomplete. See the
[release notes](docs/RELEASE_NOTES_1.0.7.md).

## [1.0.6] - 2026-10-03

- Fix host-health admission when ColorSync services are running on demand and absent from the
  process list. Verify idle state and launch counts through launchd; charge a single verified
  new launch its whole CPU total. Hidden relaunches, exits, restarts and invalid data still refuse. Report the unavailable sampler input and allow 15 seconds for startup.
- Add `spaceo safety clear-host-health --operator` to recover the old idle false-unknown latch
  after stopping all owners. Recovery verifies host health, archives the journal and preserves
  creation budgets; pending work and other safety failures cannot be cleared. A stalled
  commit reports an undecided outcome while the lifecycle lock prevents new owners.
- Use Accessibility selection and readback for native `cmd+a`, `type --replace`, and typing
  into a selection. Unsupported replacement refuses before typing; an unconfirmed edit is
  never repeated through synthetic input. Qualification and edits share one deadline, and
  a changed target refuses fallback.
- Create missing parent directories for screenshot file output and identify the directory
  when creation fails.
- Point `doctor --fix` permission guidance at the daemon's reported app or executable rather
  than the terminal running doctor; unknown daemon attribution stays explicit.

The WindowServer/ColorSync freeze (RA-057) remains unresolved. No new live or exact-artifact
behavior qualification is claimed; see [release notes](docs/RELEASE_NOTES_1.0.6.md).

## [1.0.5] - 2026-09-30

Owner-directed release of display-safety safeguards. The WindowServer/ColorSync freeze remains
unresolved and this version has no new live qualification. See the
[release notes](docs/RELEASE_NOTES_1.0.5.md) for validation limits and supported scope.

- Monitor host health during production display use. Memory pressure, active swapping, busy
  ColorSync, recent WindowServer incidents, or stale/unavailable observations stop further
  display work and retain owners; failure persists across restarts. Daemon metadata and doctor
  JSON expose content-free health evidence.
- Keep one idle display for successive tasks and match exclusive reuse by exact dimensions.
  `spaceo pool trim --operator` / `spaceo_pool_trim` explicitly retire idle displays without
  ending active sessions. Limit new display identities to 32 creation attempts per rolling day,
  in addition to the existing shorter limits, including across daemon restarts.
- Require final system health evidence for XCTest, MCP, and performance qualification. System
  service timeouts during the run now fail qualification even when functional assertions pass.

- Refuse live-test admission when recent WindowServer diagnostic reports exist, including
  after a restart. Recheck host health before each live XCTest case and after cleanup, and fail
  qualification when the final health check refuses even if all test assertions passed.

## [1.0.4] - 2026-09-29

- Correct retained-window owner lookup to use the single-window Core Graphics API. Missing,
  mismatched, or invalid owner data still refuses capture and movement instead of guessing.

- Stop Viewer capture when its model is released, including capture startup that completes
  after the owner disappears. Release the model's repeating refresh timer as well.

- Live XCTest, MCP matrix, and performance runs now refuse to start during memory pressure,
  active swapping, sustained ColorSync CPU activity, or unavailable host-health counters.
  A bounded, read-only preflight reports numeric evidence before any workload starts.

- Include the launch phase in Accessibility traversal failures while preserving their stop
  reason, so readiness failures can be distinguished from pre- and post-reveal placement.

- Confirm placed applications are revealed using a fresh, bounded Accessibility visibility
  read. Cached launch state can no longer skip unhiding and leave browser rendering frozen.
  New managed Chrome windows start inset within their tile to accommodate reveal-time placement.
  After reveal, wait up to two seconds for complete AX window discovery before final placement.

- Refuse single-window capture when ScreenCaptureKit reports a different or unknown owning
  process, so a recycled window ID cannot silently select another process’s window.

- Keep default doctor MCP inspection passive. Use `doctor --probe-client-versions` to explicitly
  execute configured commands with `version`; unprobed external versions remain unknown.

- Bound executable fingerprint reads to 64 MiB of regular-file data. Pipes, oversized files,
  and unreadable paths now report unknown identity instead of blocking or reading indefinitely.

- Allow a focused Chromium Viewer animation or scrolling diagnostic while preserving the static
  baseline and recording omitted coverage in performance reports.

- Require changing capture pixels in animated and scrolling live performance checks, in
  addition to Viewer frame delivery, so stale screenshots cannot pass those workloads.

- Preserve macOS error codes from Accessibility window-ID lookup and retry only busy-app
  responses within the existing shared budget. Stale, missing, and duplicate identities still
  refuse discovery rather than producing a partial window list.
- Bound daemon startup-lock contention to three seconds and reject non-file lock paths, so a
  suspended competing starter cannot hang another startup indefinitely. Shutdown cancels a
  pending start before it can publish a stranded socket.
- Preserve multiline instructions and nested arrays when updating Codex TOML registration;
  recognize quoted table keys and refuse ambiguous or unfinished configuration. Doctor ignores
  command examples embedded inside multiline values.
- Bound doctor version-probe output and pipe reads under one monotonic timeout, including when
  a child process keeps stdout open after the configured command exits.

- Bound setup and doctor configuration reads on the opened file, including files that grow
  during a read. Refuse pipes, oversized files, dangling links, and malformed JSON server
  collections without treating existing settings as an empty configuration.
- Charge every busy Accessibility retry to the original deadline and call budget, honor
  cancellation between retries, and reject window lists whose count changes during discovery.
- Keep daemon drain, legacy polling, shutdown requests, and polling sleeps within one restart
  deadline. Do not send a late shutdown request after the wait expires.

- Remove the self-hosted `Live WindowServer tests` workflow. Live qualification runs locally
  only; CI and release jobs stay on GitHub-hosted runners.

## [1.0.3] - 2026-09-28

- Published by explicit owner direction after disclosure of incomplete Viewer pointer evidence
  and the unresolved Chromium soak diagnostic; neither issue is claimed fixed.
- Include the performance improvements below with version-checked installation instructions.
  The unpublished 1.0.2 candidate was superseded; its immutable tag was not moved.

## [1.0.2] - Superseded candidate; never published

- Stop Viewer capture when no console or Mini Monitor consumes frames, and resume when a
  surface returns. Retain selection, preserve shared streams, and retire late capture starts.

- Distinguish unavailable and duplicate Accessibility window identities in discovery failures
  without accepting partial window lists.

- Add opt-in bounded Viewer health telemetry, a calibrated process-resource sampler and a
  supervised candidate performance harness with private reports and explicit rendering checks.

- Add payload-free Instruments intervals for daemon requests, screenshot capture, PNG encoding,
  frame hashing and Viewer surface submission, plus a synthetic CPU/latency/memory benchmark.
  See `docs/PERFORMANCE.md` for GPU profiling and measurement limits.
- Bound logging-settings reads before allocation and refuse special files, preventing oversized
  settings from consuming arbitrary memory or blocking request processing.
- Skip redundant layer-clear transactions when the Viewer or Mini Monitor is already empty,
  and use a fixed shadow path for the moving virtual pointer.

## [1.0.1] - 2026-09-28

- Qualify human Viewer control with Viewer on a physical display. Hosting Viewer inside a SpaceO virtual display is unsupported because intermittent stream staleness remains unresolved; the release owner accepted this limit.

This maintenance release includes the verified installer and privacy hardening below. Public Git
history uses noreply contributor metadata. Its new signed candidate record binds the release
to the rewritten source history; earlier release provenance is not relabeled.

### Added

- One-command install: `curl -fsSL https://raw.githubusercontent.com/ParthJadhav/SpaceO/main/install.sh | bash`.
  The installer checks the release signature, checksum, and notarization before installing the
  CLI and Viewer without `sudo`. It adds `spaceo` to `PATH` and connects Claude Code, Codex,
  Cursor, and Claude Desktop if they are installed. It then offers guided setup. Run it again to
  upgrade, or pass `--uninstall` to remove SpaceO.

### Fixed

- Remove personal signing names from release examples and routine build output. Keep raw
  live-qualification diagnostics and reports private, and check public source files for common
  personal-data disclosures in CI. Publisher signature verification remains pinned.
- `spaceo setup --client codex|cursor|claude-desktop` now refuses to write when the existing
  config file cannot be read as UTF-8. Before, it treated that file as missing and replaced it,
  losing every other setting in it.

## [1.0.0] - 2026-09-27

First public release of SpaceO: a native-app and Chromium release for Apple Silicon. It ships as
a Developer ID-signed, notarized, and stapled DMG containing the `spaceo` CLI, daemon, MCP server,
and SpaceO Viewer, with a signed SHA-256 checksum and a signed candidate provenance record.
Managed Electron launches (including Cursor and VS Code) are refused before startup because they
can take desktop focus; those editors can still connect as MCP clients.

Earlier `v1.1.0`, `v1.1.1`, and `v1.1.2` preview tags were withdrawn and their GitHub prerelease
removed; 1.0.0 is the first supported version. Their changes are consolidated below by
development round, newest first.

### Final qualification round

#### Release qualification fixes

- Let a failed live case retire its displays before latching failure; suspend the owner when
  cleanup cannot be verified. Report pre-send Chromium failures as not executed.
- Install Chromium startup containment before waiting for DevTools. Bound `doctor` journal
  inspection and report both persistent creation-rate windows, including in unrestricted mode.
- Reject focused live runs with empty, skipped, or mismatched results. Suspend the isolated
  live-test child on terminal hangup as well as interrupts and timeouts.
- Keep healthy display mutations from causing false query timeouts, retain display backings
  after failed cleanup preflight, and serve daemon display health from memory without journal I/O.
- Return per-file completion receipts when reopening files in Chromium partially fails, so
  clients can distinguish confirmed opens, unknown delivery and files never sent.
- Surface persistent display-safety latches in daemon health and `doctor`, with blocked readiness
  and recovery guidance. Report the actual wait for the shared creation budget.
- Use verified Space IDs when allocating a display, reject circuit-failed allocations, and use
  one total deadline for display retirement. Reused Chromium file opens now use background
  DevTools targets, with no LaunchServices fallback.

- Coordinate display creation across processes, persist lifecycle failures and creation
  budgets, and bound lifecycle waits even when display IPC stalls. Live tests now require
  reserved-host opt-in, stop after a failure, and have an external supervisor; see
  `docs/DISPLAY_SAFETY.md`.
- Admit mirrored and high-refresh user display configurations. Creation still refuses missing,
  inactive, or unreadable user displays and unowned SpaceO displays.
- Report exhausted Chromium startup deadlines as `launch_failed` after owned-process cleanup,
  preserving cancellation and application-exit errors.
- Create managed Chromium pages in the background through DevTools instead of allowing the
  first browser window to activate the user’s desktop during launch.
- Scope the first DMG to a native-app and Chromium preview. Refuse managed Electron launches
  before startup because Cursor can take desktop focus; MCP clients in those editors remain usable.
- Give the Viewer's menu bar extra a dedicated tilted-rings mark (`Assets/Brand/spaceo-menubar.svg`)
  in place of a shrunken app icon, which rendered as a solid tile as a template image.

#### Open-source preparation

- Finish retired daemon socket cleanup before allowing the same server to restart, avoiding
  an intermittent stale-socket removal failure.

- Fix CLI argument normalization for the hosted Swift 6.2 compiler and align the live
  conformance harness with the current 34-tool MCP catalogue.

- GitHub-hosted Apple Silicon CI and signing, pinned actions, history secret scanning, and
  explicit release-environment checks. Releases remain disabled pending owner approval.
- Developer ID signing and publisher verification for the DMG container as well as its payload.
- Illustrated README, synthetic Viewer screenshot, contribution guide, and Markdown plans.
- Private local workspaces and signing material excluded from source control.

UX round of 2026-09-23 (SPAO-240 – SPAO-271). The plan, evidence and verification for every item
are in [docs/plans/2026-09-23-ux-improvements.md](docs/plans/2026-09-23-ux-improvements.md).

#### Added

- Local diagnostic logging for improvement loops. `spaceo logging enable|disable|status` writes
  owner-only settings that the daemon and MCP servers pick up within five seconds.
  - Every MCP tool call is journaled to `~/Library/Logs/SpaceO/journal/`, one file per connection.
    Each record has redacted arguments, the outcome, the error code and recovery hint, the action
    outcome, timing, the estimated token cost of the result, and loop context (sequence, previous
    tool, identical retry, after-error). At `full`, it also keeps the result text the agent read.
    Typed and clipboard text are never stored; URL queries are dropped; retention and per-file
    caps are bounded.
  - Daemon records now name the client (`cli`, `mcp`, `viewer`), the error code, the recovery
    tool and the shape of the request, never its payload.
  - `scripts/journal-report.mjs` ranks friction: error codes and whether recovery hints were
    followed, retry loops, schema mistakes, re-reads, token and latency hogs, and daemon failures
    from every client. See `docs/IMPROVEMENT_LOOP.md`.
- `spaceo doctor` has a Logging section.
- `spaceo_menu` / `spaceo menu` lists and presses the session app's menu-bar items without
  activating it. The Apple menu, Services, Hide Others and Show All are never offered.
- `spaceo_session_claim` / `spaceo session claim` takes over an abandoned session (for example
  after the agent's MCP client restarted) and keeps its apps. `orphan_grace_seconds` on create
  (30–1800; MCP default 120) sets how long an abandoned session waits.
- Action tools accept `observe` (`none` | `diff` | `full`, default `diff`), so a successful action
  returns fresh element indices. `verbose` and `SPACEO_MCP_VERBOSE=1` restore full receipts.
- `wait_for session_resumed` waits out a human's pause (allowed while paused) and returns the
  operator's note. Element waits and click-by-label accept `match` (exact | contains) and `role`.
- Destroys return a `destroySummary` (reason; apps quit, forced and released; duration; recording
  path or error). `resource_limit` failures carry `retryAfterSeconds` and `holders`.
- New error codes: `resource_limit` (now actually produced), `session_detached`,
  `focus_elsewhere`, `daemon_outdated`. `SessionInfo` gains `exitedApps`, `idleSeconds`,
  `lastOwnerActionAt`, `orphanGraceSeconds` and `graceRemainingSeconds`; windows are marked
  `focused`, `modal` and `defaultTarget`.
- Events `window.escaped`, `window.reparked`, `lease.expiring`, `session.claimed` and
  `session.display_lost`; sessions are revalidated after wake and display reconfiguration.
- CLI: `spaceo help <command>` and short per-command `--help`, `spaceo completions
  zsh|bash|fish`, `session create --export`, `SPACEO_SESSION` / `SPACEO_LEASE` defaults, and exit
  codes by class (2 usage, 3 daemon unavailable or outdated, 4 lease, 5 isolation, 6 wait not met).
- Doctor reports the CLI version and path, every configured MCP client's spaceo binary and version,
  and the installed Viewer. `make install` says when the running daemon is older than the install.
- Viewer: an "Agent needs you" notification (the only class on by default), a hand-raised status,
  waiting count, Dock badge and VoiceOver announcement; a Session menu with shortcuts; Take Control
  from any tile, banner or menu-bar row; a key-destination banner; a stalled-stream indicator; a
  daemon banner (offline, draining, restarted, version mismatch); and an Events filter.

#### Changed

- The Viewer is redesigned around the session, not the plumbing.
  - Two columns by default: sessions on the left and the live screen in the middle. A details
    panel (⌥⌘I) opens on the right with two tabs, Session and Activity.
  - The sidebar is a native list with arrow-key navigation. Each row shows the session's app
    icon, a status dot, and one line saying what it is doing ("Needs you · Enter the 2FA code",
    "Working · Click · Save", "Paused · Safari"). Right-click a row for Take Control, Pause,
    Colour, Copy Session ID and End Session. Physical displays are no longer listed; virtual
    displays sit in their own section.
  - The window title and subtitle name the session and its status. The toolbar has Take Control,
    Pause/Resume, Screenshot, More and Details. Zoom, and the Session/Whole Display switch when a
    display is shared, sit in a slim footer. At Fit, the canvas takes the shape of the agent's
    screen instead of drawing black bars around it.
  - Hovering the canvas says "Click to take control". Taking control shows a card in the middle
    of the screen, and then a bar across the top, naming the keys that give it back (⌃ control,
    ⌘ command, esc) and where your typing goes.
  - While you're in control, dragging a window's title bar or toolbar background moves the
    window, kept inside the session's area. Before, the drag reached the app and nothing moved.
  - Settings is now part of the window (⌘, or the gear in the sidebar), with General, Agents,
    Permissions, SpaceO Service, Virtual Displays and Notifications panes. The separate Settings
    window and the inspector's Health and Infrastructure views are gone.
  - Connecting an agent is one click: Settings ▸ Agents (and the setup guide) show whether
    Claude Code, Codex, Cursor and Claude Desktop are installed and connected, and Connect runs
    `claude mcp add` or writes that tool's MCP config, keeping its other entries.
  - Every missing permission leads to a guide that says which switch to turn on, for which app,
    opens the right System Settings pane, and closes itself when the grant lands. It appears from
    the setup guide, from a black canvas, when Take Control is refused, and for the daemon's own
    permissions from Health.
  - A four-step setup guide replaces "Choose a session": welcome, allow access, connect your
    agent, try it with TextEdit. "SpaceO isn't running" has a Start button, and a launch without
    a daemon shows "Connecting…" instead of flashing the guide first.
  - Virtual displays can be removed from Settings ▸ Virtual Displays or by right-clicking one in
    the sidebar. Removing one ends its sessions after a confirmation.
  - The Mini Monitor has a close button on hover, a right-click menu (Hide, Clicks Pass
    Through, Open Viewer), opens the Viewer on double-click, and appears on the Viewer's screen.
  - New Session opens an app straight into the new session (Safari, TextEdit, Notes, Terminal,
    or any app) instead of an empty desktop.
  - Each problem is stated once, and notices share one card style. "Destroy Session" is now "End
    Session", "Release Input" is "Release Control", and notification settings are in plain words.
- The Viewer redraws much less. Its model uses Swift Observation, so a view updates only when
  something it shows changes. Panning, agent activity and the 2-second poll no longer re-render
  the whole window, and polled values that did not change are not re-published.
- `SpaceO Viewer --background` launches the Viewer without activating it: no menu bar item,
  notifications, Dock badge or saved preferences. `--preview NAME` adds fixture data (no daemon,
  no capture, no Control). `scripts/viewer-snapshots.sh` screenshots every preview scenario
  inside SpaceO sessions, for reviewing Viewer changes without touching the desktop.
- `spaceo pool remove <DISPLAY> --operator` ends every session on a virtual display and removes
  it (daemon command `pool.remove`).

- MCP receipts are compact by default and lead with an honest outcome, for example
  `click: confirmed (accessibility-action)`. An intact isolation verdict is one line.
- `tools/list` shrank from 37.6 KB for 32 tools to about 30 KB for 34; every property is described.
- Tools that omit `session` use the session this MCP connection created, even when other agents
  have sessions. `session_list` marks `[yours]` and redacted sessions.
- MCP errors name MCP tools rather than CLI commands, end with a trace id, and suggest the intended
  argument name. Daemon messages use wording that fits both surfaces; recovery hints carry the
  request's session and window on every failure path.
- Commands that omit `window` target the app's focused window (an alert or sheet) rather than the
  largest one. Screen reads show control state tokens; web reads show input type, checked state
  and selected option.
- `type` and `press_key` without `web` follow the agent's last page click through DevTools.
- AppKit apps launch clean: an untitled document instead of the Open panel, and neither restoring
  nor overwriting the user's saved windows. The overrides are per-process launch arguments only.
- `read_text` reads checkboxes and radio buttons by name instead of their 0/1 state.
- A PARTIAL verdict's cause comes from the daemon's real Accessibility grant.
- CLI `--json` always prints one sorted object with `ok`; global flags may precede the command;
  doctor is grouped into sections with sentence-form blockers. `setup --client claude-code`
  registers at user scope, finds `claude` on `PATH`, and replaces an existing entry.
- Viewer: pasting during Control uses an inline prompt and restores the session clipboard
  afterwards; Reclaim became "Clean Up…" with a confirmation; Resume All skips agents waiting for
  a person; events read as sentences with verdict-based severity.

#### Fixed

- An exclusive session now reuses an idle display of the same size instead of building a new one.
  Creating and ending exclusive sessions in a loop used to fill the display budget with idle
  framebuffers until the idle grace retired them.
- The Viewer no longer reports "cleanup failed" for a session whose apps took more than two
  seconds to quit. Teardown requests now wait up to a minute.
- A click refused before delivery (an index past the end of the snapshot) no longer expires the
  agent's valid indices, and the out-of-range index is a recoverable `stale_snapshot` naming the
  valid range instead of a terminal `bad_request`. Both were found by the first journal report.
- Every app launch failed during qualification with "window count is unavailable": a still-launching app's
  transient `kAXErrorCannotComplete` aborted the launch. Busy answers are retried a bounded number
  of times, presence waits retry provider failures within their budget, and the same transient
  answer no longer fails `verify`.
- Web reads printed the value of unlabeled password, card-number and one-time-code fields.
- An exited or never-launched app was reported as "no windows yet" with a wait that could never
  succeed.
- A second agent's session broke every MCP call that omitted `session`.
- Taking Control of an agent that paused itself did not hold it or hand back the note; pasting
  during Control ended Control; pasted secrets remained readable in the session clipboard.
- `spaceo wait` exited 0 on timeout; `daemon restart` failed against a daemon that predates drain;
  `doctor --fix` suggested a nonexistent `--when-idle` flag; doctor called a busy daemon "not
  running"; `spaceo help click` printed the whole usage.
- Hosts with Accessibility granted were told to grant it on every PARTIAL verdict.
- Recorder finish errors were swallowed on destroy, and detached recovery quit apps without logging.

### Release packaging

#### Fixed

- The release packaging check now reads the `version` field from `spaceo version --json`
  instead of requiring the exact pre-1.1 output, which stopped an earlier candidate.
- Release verification no longer runs Gatekeeper's execute assessment on the bare CLI, which
  rejects every command-line tool; the CLI stays pinned by its designated requirement inside the
  notarized DMG. `docs/INSTALL.md` drops the same command.
- The publication job downloads the candidate into the directory it verifies, and a re-run of
  publication no longer fails on a changed workflow run attempt.

### Viewer, display containment, and live qualification round

#### Changed

- Simplified the Viewer around Take Control and Pause/Resume Agent. Screenshot, maintenance,
  and destructive actions live in More Actions; zoom and Fit/Actual Size are in the status bar.
  The inspector starts collapsed for new preferences, has a visible toggle and section picker,
  and health/review actions reveal it. Saved panel preferences are preserved.
- Reduced sidebar repetition, collapsed display infrastructure, honored session titles in the
  canvas header, and reduced the minimum window size to 900 × 560.

#### Fixed

- Release gate tests enforce the current self-hosted runner and exact toolchain pins, fixing
  stale expectations while retaining rejection of incompatible Xcode and Swift versions.
- AX observation rendering appends components directly and avoids replacement strings for
  ordinary AX roles while preserving unusual Unicode role formatting.
- MCP failures identify a returned session so agents can address partial creation failures
  without an extra session-list lookup; controller leases remain private.

- Daemon request timing uses a monotonic clock, and baseline process metrics are skipped when
  logging is unconfigured. Configured logs retain baselines for unexpected request failures.
- Supplied log timestamp callbacks run outside the logger lock, allowing them to inspect logger
  state without deadlocking; record formatting and file writes remain serialized.

- Unconfigured logs skip request metrics and record construction. Non-finite or out-of-range
  duration telemetry is marked unavailable instead of trapping, and byte deltas handle the
  full unsigned counter range.
- Log rotation atomically replaces its predecessor and stops on failure, preserving the active
  log when rename fails and refusing to recursively delete an unexpected predecessor directory.

- Event and log diagnostic clipping no longer scans an entire oversized grapheme to produce a
  small preview. Logging applies character and byte limits in one bounded pass while preserving
  existing Unicode boundaries, exact-fit values, and truncation markers.

- Busy queued event subscribers yield after 128 delivery decisions so continuously replenished
  replay/live traffic cannot indefinitely starve heartbeat or control work on the same queue.
  Continuations remain coalesced; inline subscriptions retain synchronous delivery behavior.

- Closed event deliveries release writer captures and event-bus backlogs even when the closed
  handle is retained. Unsubscribing releases callback captures outside the bus lock, avoiding
  deadlock when captured owners perform cleanup that calls back into the bus.

- Event stream framing validates contiguous chunks by newline-delimited segment length and
  transfers complete single-frame storage directly to the decoder, reducing per-byte work and
  avoiding an extra frame-sized Data value while preserving byte limits and stream recovery.

- Long-running MCP connections drain Foundation temporaries after each request, avoiding
  cumulative memory growth during repeated JSON parsing and response encoding.
- MCP batch steps reject unknown envelope fields and non-object arguments instead of silently
  ignoring them. Unknown resource and batch tool names use bounded diagnostic previews.

- MCP prompts enforce a 16384-byte limit alongside their existing 4096-character argument
  limit. Unknown fields and incorrect types now produce actionable invalid-parameters errors
  instead of being ignored or misreported as missing; prompt discovery advertises the limits.

- MCP unexpected-argument errors show a bounded, sorted name preview and omitted count instead
  of copying every field name. Unknown tool/method names and stderr previews are byte-bounded,
  Unicode-safe, and escape control characters; ordinary short typo messages remain unchanged.

- Text validation checks byte limits before Unicode character counts, avoiding expensive scans
  of already oversized arguments. Daemon/browser typing validation skips a redundant character
  traversal while preserving the existing character, scalar, and byte limits.

- Transport framing rejects oversized chunks before growing its buffers. MCP drains oversized
  lines without repeatedly copying discarded data and avoids extra buffer growth at valid line
  limits while preserving subsequent messages and malformed-input recovery.

- Cancelling event subscriptions interrupts setup I/O instead of waiting out the connection
  budget. Cancellation before start is terminal. Finished handles release request/callback
  storage, and socket cleanup preserves ownership across setup, cancellation, and reader exit.

- Daemon client exchanges share one timeout across connection, upload, and response reception.
  Nonblocking sockets prevent late fragments from extending that budget; event subscriptions
  share their setup deadline and wait without spinning while idle. Expired writers refuse work.

- MCP input parsing avoids temporary text conversions for ordinary ASCII requests, reducing
  peak memory near the input limit while retaining strict UTF-8 and Unicode whitespace handling.

- Daemon JSON responses avoid unnecessary slash escaping, reducing image payload size and
  preventing slash-heavy images within the 5 MiB image limit from exceeding the 8 MiB frame
  limit solely due to escaping. Frame limits and required JSON escaping remain enforced.

- MCP screenshot validation no longer decodes a full temporary PNG buffer. It checks encoding,
  decoded size, and signature while preserving the original image payload, and rejects malformed
  nonterminal or excess base64 padding that some Foundation versions accept.

- Screenshot `capturedAt` now preserves the backend image-return time through processing and
  saving. It no longer makes delayed frames appear newly captured; freshness and presentation
  remain explicitly unverified. Agent guidance now describes shared browser/stability deadlines.

- Screenshots share a 15-second capture/processing budget and keep at most one pending worker
  after timeout or cancellation. Late workers cannot publish files; session teardown retains
  their resources. PNG annotation and encoding run off the manager actor, file PNGs are capped
  at 64 MiB, native frames are capped at 64 Mi pixels, and geometry is rechecked before output.
  Invalid region sizes and unsupported tile annotations fail
  before capture starts, and empty annotations reuse the original bitmap.

- Stability waits now bound capture and hashing by the remaining wait time, retain at most one
  pending capture worker, and discard late frames. Pending native work keeps its session tile
  reserved with a retryable teardown report; recording captures use the same protection and
  reject frames completed after their deadline.
  Stability probes skip redundant owned-window scans
  while retaining checked foreign-window exclusions and full-resolution frame validation.

- Browser selector and title waits now share their remaining deadline with HTTP discovery,
  command admission, evaluation, and cleanup. HTTP responses accumulate bounded chunks and
  cancel stalled transfers; expired observations cannot become matches. Title observations
  also reject a target binding changed during discovery.

- Watcher movements now inherit sweep deadlines, call limits, and stop requests while retaining
  their own movement ceiling. Unconfirmed movement or unavailable containment remains retryable;
  only observed unchanged refusals suppress retries. Late containment reads cannot clear history.

- Window movement now shares one monotonic budget across mutation and settling, shortens final
  sleeps, and bounds AX geometry fallback reads. Unavailable geometry no longer echoes the
  requested frame. Accessibility deadline accounting avoids clock-boundary underflow and refuses
  provider calls when timeout setup has already exhausted the budget.

- Session re-parking, rollback, and teardown evacuation reuse handles from their checked window
  discovery instead of searching again for every move. Handles are released before verification
  or process waits; cached windows omitted by Accessibility retain a bounded recovery lookup.

- Launch polling now stops on cancellation, uses monotonic deadlines, and bounds DevTools
  marker reads to small regular files with complete port lines. Failed launches await cleanup
  independently of cancellation, rechecking process identity before escalation. Bridge readiness
  starts no provider work after validation consumes its deadline or cancels the request.

- Session cleanup and detached recovery now use monotonic process-exit waits with capped final
  sleeps. Polling compacts the survivor list in place, skips already-confirmed exits, and retains
  entries whose checks could not finish within the wait budget.

- Electron editor pane discovery now pages window and child lists within shared time, node,
  call, and allocation limits. Scroll and selection refuse incomplete discovery instead of
  routing from partial panes. Cyclic/shared subtrees are visited once, the pane cap is strict,
  and pane ordering no longer repeats deduplication.

- App rollback temporarily suspends idle watchers and defers while a sweep is active, preserving
  containment after failure without rebuilding observers. Rollback and teardown rediscover windows
  after evacuation and retain ownership for new dialogs or unconfirmed geometry. Ambiguous cached
  windows cannot disappear on cleanup retries, and evacuation cascades stay on the user display.

- Timed window reads now share a monotonic deadline with discovery, shorten the final sleep,
  reject late observations, and return a successful probe without another full refresh.
  Timeout messages describe an unconfirmed match rather than claiming the app has no window.

- Session refresh now uses one checked discovery budget across owned apps and preserves known
  windows on failure. Reads and target resolution report incomplete discovery; post-action
  receipts retain their results with warnings. Teardown reports discovery failures and keeps
  ownership for retry while still honoring explicit quits of launched apps. The legacy window
  list also uses bounded discovery, and retained-window storage counts toward its budget.

- Watcher moves reuse handles from one checked discovery instead of resolving each window again.
  Sweeps skip title reads without a placement callback, release handles when finished, and avoid
  redundant tracking sets and rebuilding unchanged refusal records.

- Window watchers now use checked, bounded discovery and preserve refusal history when a sweep
  cannot complete. Session audits report bounded sweep diagnostics. Stopped watchers cannot
  restart from late notifications, and active sweeps check stop/deadline before further work.
  Teardown stops watchers before evacuation and retains resources with a retryable incomplete
  report until any in-flight sweep or placement callback returns.

- Launch readiness now checks for one resolved window ID, and `allow_no_windows` uses one checked
  count query, avoiding full window lists, titles, and geometry. Window polling uses a monotonic
  deadline, passes the remaining budget into discovery, caps its final sleep, and rejects late results. Provider
  failures remain errors. Fractional window timeouts no longer display as zero seconds.

- Multi-window placement now completes bounded, paged discovery before moving anything and
  reuses verified AX handles for forward moves and rollback instead of repeatedly enumerating
  every window. Single-window lookup is bounded too. `allow_no_windows` requires a confirmed
  empty discovery result; provider failures no longer take the successful no-window path.

- Capture exclusion discovery now uses checked paging and one resource budget across neighbouring
  sessions, including retained and teardown window identities. Incomplete discovery prevents
  capture. Exclusion-only reads omit titles and merge identities without intermediate combined
  arrays, reducing AX calls and temporary memory while preserving fail-closed overlap checks.

- Wait probes now discover windows in checked pages with one shared time, window-count, call,
  and allocation budget across the session's apps. Failed discovery preserves known windows;
  cached titles retained for containment no longer satisfy a fresh title wait. Legacy placement
  and teardown enumeration remain separate follow-up work.

- Accessibility wait observations now limit traversal and per-call timeouts to the remaining
  wait budget instead of starting a fresh three-second traversal. Root discovery that exhausts
  that budget remains an unmet observation, and partial trees cannot prove element absence.
  Waits also recheck deadlines after preparation before starting browser or capture queries.

- Batch queue admission now shares its time budget, including final authorization. Expired
  queued steps are marked unexecuted. Final queue expiry preserves earlier receipts and warns
  against replaying completed input, without publishing unreauthorized session metadata.
  Cancellation during step admission also reports the step as unexecuted.

- Wait queue admission now shares the condition budget. Expired and cancelled waiters leave
  the queue promptly without releasing the current owner or retaining request state until a
  timer fires. Initial/final admission failure returns `wait_queue_timeout` with recovery guidance
  and no unreauthorized session metadata. Already-running queries remain a separate latency limit.

- Stability waits confirm short and fractional polling intervals promptly instead of rounding
  them up to 250 ms. Their probe watchdog accommodates the extra confirmations during long waits.
- Wait probes that expire in the operation queue skip the observation and report a truthful
  timeout/count. Final authorization and response metadata share one gate entry, and requested
  isolation evidence is retained for the final assertion in standalone and batched waits.

- Recording retention scans completed frame trees with lower allocation overhead and releases
  temporary filesystem metadata after each pass. File sizes are still recounted, links are not
  followed, and unreadable entries now fail explicitly instead of understating disk usage.

- `actions+frames` now captures bounded before/after session-tile images around individual
  actions, including nested launches and batch steps. Capture failures and capacity omissions
  have explicit statuses; frame failures do not change the action outcome. Captures time out
  without accumulating background requests, and actions-only recording never writes images.
- Recording reports and help clarify that opt-in images can contain visible typed text, even
  though text/key payloads are omitted from receipts. Batch responses retain step warnings.

- Nested batch and launch actions receive individual recording receipts without repeatedly
  assembling session metadata or consuming handoff notes. Admission-refused steps report
  `executed: false`; skipped actions are not recorded.
- Failed create-and-open or post-create setup returns the created session and controller lease.
  MCP retains that lease for recovery, and the CLI prints it while preserving failure status.

- Recording errors stop repeated writes and warn the owning agent without changing the command
  outcome. Ordinary preflight/execution failures receive receipts; finalized routes/completion
  and UTF-8 payload lengths are recorded. Text/key response prose is omitted to prevent echoes.
- Failed CLI and MCP responses retain warnings, including recording failures.
- MCP input avoids redundant line-buffer copies and repeated prefix removal for coalesced
  requests. Line limits and recovery after malformed input are preserved.
- Recording reports decode and render one receipt at a time instead of retaining the entire
  sidecar and decoded history alongside the HTML. Output and the 64 MiB input limit are preserved.
- Recording appends avoid rescanning live frame trees, preserve every active recorder during
  pruning, and reserve receipt space before optional frames. Live writers share capacity
  admission; final manifests cannot overrun it, and failed finalization stays a failure on retry.
- Recording reports bound sidecar reads before allocation, reject non-regular/symlink inputs,
  and handle extreme coordinates without integer-conversion crashes.
- In-memory PNG encoding bounds retained output as it is written and discards partial output
  on overflow. Capture rejects incompatible memory/export options before capture, checks pixel
  storage arithmetic, and documents the existing 5 MiB PNG limit and full scale range.
- Event cursors reject invalid input without trapping and accept the full unsigned wire range.
  Failed event subscriptions now exit unsuccessfully so automation can detect and recover.
- MCP discovery reuses its immutable tool catalogue and encoded schema resource, avoiding
  repeated dictionary construction and schema serialization.
- Viewer event handoff uses bounded batches and backpressure instead of a main-actor task per
  response. Replaced streams cannot ingest stale events or reconnect over their replacements.
  Event-history gaps stay visible, and unconfirmed/redacted verdicts no longer clear known breaches.
- Event delivery preserves per-subscriber order during nested publication and replay. Socket
  subscribers use independent delivery queues outside the bus lock; ring overruns produce an
  explicit resync notice instead of silently losing history. Pending storage stays ring-bounded.
- Stream cursors now match polling's exclusive resume semantics. Handshakes and heartbeats do
  not acknowledge unseen events, and JSON event-follow gap notices remain valid JSON. The
  Viewer refreshes its session state on standalone resync notices. Stream shutdown signals
  waiting handlers directly instead of polling every half second.
- Diagnostic field selection keeps bounded scratch storage instead of sorting every key.
  Log records now bound field count and UTF-8 payloads, including oversized single graphemes;
  text clipping avoids temporary strings for each character.
- Admission timeout callbacks no longer retain removed request owners or form timer cycles.
  MCP doctor polling compares build UUIDs before reading the executable for a hash fallback.
- Event streams enforce per-line byte limits even at newline boundaries and report incomplete
  EOF. Incremental framing avoids rescanning partial lines and shifting coalesced buffers.
- Screenshot forwarding reuses validated base64 instead of encoding it again. One-shot
  transport decodes original framed bytes and releases completed request buffers promptly.
- Text reads bound selection previews before browser serialization, and native text reads
  preserve values beyond the outline attribute cap with accurate truncation reporting.
  Copy/cut refuse incomplete selections; append-style paste requires a known complete field
  value. Cut receipts leave deletion unconfirmed when only selection changes are observable.
- Browser JavaScript evaluations request a five-second Chromium execution timeout, including
  viewport reads. Returned remote result/exception handles are released on the original binding;
  primitive results need no cleanup request. Boolean results remain `true`/`false` rather than `1`/`0`.
- Native key delivery also avoids opening the shared pasteboard before rejecting clipboard
  shortcuts. Diagnostic snapshots bound metadata reads and use one worker per complete snapshot,
  avoiding one dispatch/semaphore allocation per value.
- Clipboard policy/diagnostic tests use an in-memory provider, and Viewer event/accessibility
  fixtures omit rendering/drag-service setup, avoiding unrelated clipboard-service stalls.
- Browser key delivery no longer initializes the shared system pasteboard, avoiding an
  unrelated synchronous service wait. Clipboard shortcuts remain rejected before dispatch.
- Native reads track actual label clipping instead of treating ordinary ellipses as missing
  content. Labels such as “Open…” no longer cause false partial-read warnings or block absence waits.
- Web search checks full labels/values beyond their display prefix, normalizes query whitespace,
  and explicitly reports match and 1,000-control scan limits. Empty partial searches no longer
  imply absence; daemon hit counts use structured results.
- MCP and batch receipts retain observation completeness. CLI/MCP batch failures include it,
  and find guidance distinguishes native snapshot indices from live page indices and coordinates.
- Native outlines append directly into a reserved result buffer, and snapshot diffs stream keys
  with index-based matching to reduce temporary allocations. Exact-label targeting stops once ambiguous.
- Native rendering safely clamps indentation and omits unrepresentable coordinates while keeping
  indexed controls available. Nonpositive native find limits now return no results.
- Browser element lookups stop at the requested index and share streaming DOM traversal with
  page reads/searches. Exact-limit page reads and native searches no longer claim omitted results.
- Page observations reject malformed data and JavaScript exceptions instead of reporting empty
  results or invented coordinates. Unavailable page reads/searches mark combined observations incomplete.
- Browser text and element labels no longer split UTF-16 surrogate pairs at clipping boundaries.
- Browser and Electron readiness polling stops on cancellation, uses monotonic deadlines,
  and rejects late successes. Cancelled queued DevTools commands are removed promptly.
- DevTools sends and replies share a ten-second budget and cancel their transport before
  releasing the command slot. Completed callbacks release timeout captures promptly.
- DevTools commands, gestures, element lookup/click, and navigation retain their original
  target/socket instead of following a rebind to another tab. Interrupted gestures attempt
  bounded release cleanup on that same binding while preserving the original error.
- Pixel-stability waits fingerprint every pixel instead of a sparse grid and reject unreadable
  frame data. Hashing streams buffer views without allocating another full-frame bitmap.
- Browser new-tab responses enforce their 64 KiB limit while streaming. Discovery and new-tab
  reads share bounded chunk accumulation and stop transfers on errors or cancellation.
- Batches release the daemon command gate between steps and during waits, rechecking session
  generation, controller authority, pause state, and isolation requirements before proceeding.
  A shared 60-second budget prevents starting further steps indefinitely.
- Batch waits that time out or are cancelled now fail the step; shortened standalone pauses
  report timeout. Wait timing is monotonic, late observations cannot claim success, and
  element disappearance requires a complete snapshot, including static labels.
- Batch receipts retain bounded find observations and snapshot IDs. MCP and CLI errors include
  completed, failed, and skipped step receipts so agents can recover without replaying work.

- Native `read_text` now reads full text values directly within character, traversal, and memory
  budgets instead of returning 480-byte screen-outline labels. It skips geometry/action queries,
  stops after enough text is available, and respects Unicode and separator limits.
- Partial Accessibility snapshots retain only element handles whose nodes fit in the memory budget.
- Accessibility walks skip repeated/cyclic references. Screen reads report omitted descendants
  at the depth limit and preserve clipping warnings even when an incremental diff is empty.
- Incremental screen reads no longer build and discard the full outline before rendering changes.

- Incremental screen reads report reindexed controls with their current targets and reject diff
  bases from another window. Duplicate labels with suffixes and extreme accessibility geometry
  no longer risk a crash during diff generation.
- Accessibility diff history shares normal snapshot arrays and caps retained node/string payloads
  at 8 MiB per session, evicting old entries with the existing full-read fallback. History for
  closed or replaced windows is released when the window list changes.
- MCP input framing scans each byte once while assembling long messages and reuses read scratch
  storage within a message; oversized input is discarded without repeatedly rebuilding a large buffer.
- Event polling reads only the requested ring-buffer page, avoiding whole-history scans and
  temporary arrays when agents poll for small updates or are already caught up.

- Capture delivery retains only the latest pending frame while the UI is busy, avoiding a backlog
  of retained frame buffers. Surfaces render in the generation-checked delivery turn rather than
  scheduling another main-queue hop; unchanged geometry no longer triggers redundant layout.
- Slow, incremental canvas drags no longer accidentally capture input on mouse-up. Display tile
  pause actions no longer nest inside the tile selection button, and the pan hint passes clicks
  through to the canvas.

#### Changed

- CI, the release workflow and the live-test preflight run on the repository-owned Apple Silicon
  runner `spaceo-mac` (Xcode 27.0 / Swift 6.4) instead of billed hosted `macos-15` runners.

### UX round

The 36-item UX round from `docs/plans/2026-09-16-ux-improvements.md`.

#### Added

- Agent ergonomics (SPAO-140, 143, 144, 146, 207–213): `spaceo_open_url` / `spaceo open-url`,
  `spaceo_wait_for` / `spaceo wait` (bounded waits on labels, titles, selectors or pixel
  stability, probing without holding the daemon gate), `spaceo_find`, `spaceo_read_text`,
  incremental `spaceo_read_screen since=` diffs, `spaceo_run_steps` batches with per-step
  receipts, element references on scroll/move/drag with a `resolved_point` receipt, typing
  `replace`/`submit`, key `hold_ms` and `action: down|up` with a held-key watchdog, annotated
  set-of-marks screenshots (`annotate`), idempotent `spaceo_open_app` (reuses a running instance;
  `new_instance` opts out), create-and-open with `app`, exclusive display presets, session
  `title`/`record`, and a machine-readable truncation footer on every screen read.
- Per-session clipboard broker (`spaceo_clipboard_set`/`get`, `spaceo clipboard`): ⌘C/⌘X/⌘V are
  brokered through the session buffer via DevTools, typing or the focused field's value; the
  user's pasteboard is never touched. Refusals are reported as `inserted_via: refused`.
- Structured `recovery` hints on every common error code, delivered as JSON in MCP failures and
  in `--json` output.
- Hand-off between human and agent (SPAO-219): `spaceo_session_pause(reason)`, an operator note on
  release (`session resume --note`), delivered to the agent exactly once as a `HUMAN HANDOFF:`
  line; session titles and colour tags (`session annotate`, `spaceo_session_set_title`) persisted
  in the ledger.
- Daemon event stream (SPAO-214): `events.subscribe` over a long-lived socket connection with a
  4096-event ring, replay and lease-scoped redaction; `spaceo events [--follow]`, `spaceo_events`.
- `spaceo daemon restart --operator` drains the daemon (new sessions refused with
  `daemon_draining`, existing ones keep working) and starts this build; MCP retries creates while
  the daemon drains. `spaceo daemon install|uninstall|status` supervise the daemon with a
  LaunchAgent so grants attach to SpaceO rather than to whichever client started it; the MCP
  server does not spawn a daemon when one is supervised.
- Setup names the responsible app macOS attributes grants to, opens the exact Settings pane and
  waits for the grant on a TTY, remembers passed steps, and `setup --client` writes the MCP
  registration for Claude Code, Codex, Cursor or Claude Desktop after showing a diff.
  `doctor --fix` applies the safe remediations behind a prompt; doctor reports attribution,
  launchd supervision, disk use and orphaned profiles.
- Disk hygiene (SPAO-153): startup and `spaceo clean` remove orphaned browser profiles and
  control roots older than a day that no live or detached record references; an unsupported
  ledger schema is quarantined with a note instead of stopping the daemon.
- Session recording: `session create --record actions|actions+frames` writes per-action receipts
  (never typed text) under Application Support, capped at 500 MB, and `spaceo report` renders an
  HTML timeline.
- One-sentence isolation verdict summaries in the CLI, MCP and Viewer; `--mute-audio` for managed
  Chromium launches; a "quiet agent apps" setup step with Focus guidance.
- MCP `prompts/list`, `prompts/get`, `resources/list`, `resources/read` and `spaceo skill`,
  generated from `docs/playbook/*.md` by `scripts/generate-playbook.mjs`.
- Viewer: no stream restart when a tile moves, persisted preferences, Fit/Actual Size/zoom
  commands, drag-to-pan, agent action overlay and activity sparkline, hand-back note sheet,
  session titles/colours grouped by controller, first-session walkthrough, native notifications
  for the four events a human must know about, Copy from Session and drop-to-open, a menu bar
  extra and mini monitor.

#### Changed

- Screen reads that hit the traversal budget return the partial tree flagged `truncated:
  traversal_budget` instead of failing; the web element cap is reported as `web_cap`.
- `session_paused`, `lease_required`, `daemon_draining`, `web_target_ambiguous` and
  `daemon_busy` are distinct error codes. Permission errors name the responsible app.
- The janitor persists a session only when its durable projection changed (SPAO-151); the socket
  accept loop no longer reads requests on the accept thread (SPAO-152).
- MCP tool count is 32.

#### Fixed

- The full computer-use matrix expects the current MCP tools and continues to the remaining
  suites and final display-cleanup checks when one suite fails.

### Foundation

#### Added

- Transcript-review contract: offline help at every command depth and versioned CLI schema,
  structured readiness/error codes, optional strict isolation/window assertions, unique AX
  snapshot and window-geometry receipts, and exact-label Accessibility selection.
- Explicit preserve/fit/cover placement, no-initial-window launch/adoption, bounded window waits,
  launch argument forwarding and timed drags. MCP adds adoption, placement, pause/resume, scoped
  keep-apps release, automatic lease renewal and memory-only screenshot delivery.
- Bounded synthetic presentation fixture and evidence classifier that separate GPU completion,
  callback timestamps, capture freshness and unverified display cadence. See
  [the workflow contract](docs/TRANSCRIPT_WORKFLOWS.md) for integration and live acceptance.

- The empty Viewer now offers a prominent New Session action and Command–Shift–N shortcut.

- `make signed` creates Developer ID signed local CLI and Viewer artifacts at stable paths for
  repeatable permission-bearing development. It rejects ad-hoc fallback and CLI identity drift.

- Setup, update-check, and troubleshooting guides (`docs/SETUP.md`, `docs/UPDATING.md`,
  `docs/TROUBLESHOOTING.md`), plus a quick start, documentation index, and short troubleshooting
  table in the README.

- MIT open-source license.
- Responsible-disclosure, security-boundary, support, and release-governance policies.
- Guided first-run setup, permission checks, daemon startup, self-test, and MCP client
  configuration through `spaceo setup`.
- A durable, owner-only daemon event and metrics log with bounded diagnostic fields, per-request
  trace IDs, rotation, and a local summary tool. MCP tool failures are also echoed to the host's
  retained stderr log.
- A semantic `spaceo_select_text` action for VS Code-family editors, plus effect-confirmed editor
  typing and scrolling.
- Branded SpaceO Viewer artwork and application icon.
- Separate safe and live test runners: `make test` excludes `IntegrationTests`, `make test-live`
  runs them against the real WindowServer with no opt-in environment variables.
- Fail-closed Developer ID DMG packaging, notarization, stapling, checksum signing, and
  distribution verification automation.
- Installation, upgrade, rollback, and uninstall guidance for verified release artifacts.
- Explicit Chromium target listing/attachment in the CLI and MCP surface.
- Viewer session creation, confirmed destruction, recovery cleanup, recent agent-action status,
  and pause/resume arbitration when a person takes Control.

#### Changed

- `spaceo doctor` now compares the current CLI with the running daemon's executable image and
  reports the daemon's version, build UUID, digest, permissions, and restart requirement. MCP
  clients warn about stale or unidentifiable daemon images.
- Named `session destroy --operator` can reclaim an abandoned session immediately; non-operator
  failures state the automatic reclamation boundary and the operator recovery command.
- The computer-use qualification matrix now retains complete failure detail, verifies physical
  display topology and final zero-display cleanup, and waits for a cold Electron editor's usable
  window instead of assuming its first transient window is ready.
- The computer-use matrix now covers sliders, modifier-extended multi-selects, and context actions,
  reports a parity percentage in its structured output, and is published by the live workflow.
- Controller leases now fence cross-agent access, not just named-session mutations (SPAO-147).
  Session-scoped reads — `windows`, `ax`, `screenshot`, `verify` — require the session's
  `--lease`; `session.list` remains open to every client but redacts other controllers' app and
  window detail (marked `redacted` in JSON) unless the caller's lease or declared owner covers
  the session, or the caller passes `--operator`. `session.destroy --all` and `daemon.stop`
  proceed only when every live session is covered by the caller's lease or with the explicit
  `--operator` flag; `pool.configure` always requires `--operator`. `session.create` over the
  socket now requires a controller owner (the CLI and MCP server already send one), so a raw
  client can no longer mint a session that everyone may mutate lease-free. The Viewer and the
  daemon's own SIGTERM/SIGINT shutdown act with operator scope. This is coordination between
  cooperating clients sharing one daemon, not a security boundary: the uid remains the trust
  line, and the flags are deliberate confirmations rather than credentials.

#### Fixed

- Preserve normal window sizes and remove the 40-point overflow for display-sized panels across
  initial placement, watchers and re-parking. Report requested/observed explicit placement bounds.
- Report adoption/repark isolation and pause on known breaches; launch no longer blindly restores
  an earlier foreground app. Inspection commands no longer request a placement sweep.
- CLI daemon stop waits for the identified process to exit; `daemon wait` supports bounded startup
  readiness polling. Doctor exposes client/daemon permission mismatch separately from host health.
- Enforce practical default allocation budgets and checked arithmetic, including failed-attempt
  rate limits. Deliberate unrestricted daemon startup is explicitly reported.

- Viewer Pause/Resume stays disabled during Human Control and its pending transitions, preventing
  an agent from being resumed while the human is still driving the same display. Taking Control
  also waits for pending manual Pause/Resume requests. The Control
  menu advertises the working local escape, and view-only displays no longer offer capture input.

- Guided setup now supplies the required controller identity, uses a unique test session and
  private temporary capture, validates the PNG, and fails if session cleanup is unconfirmed.
  Its report distinguishes skipped tests and checks the actual daemon's build and permissions.
- Setup's MCP configuration correctly escapes executable paths for shell, TOML, and JSON.
  Doctor no longer treats an unknown daemon image or missing daemon health as a passing check.
- Failed display retirement remains visible for cleanup but its invalidated display cannot be
  reused by a new session. Pool reports snapshot occupancy under the lock, and aggregate
  framebuffer arithmetic fails with a structured error before it can overflow.
- Viewer Control stops on failed admission, rechecks permissions after delayed pause replies,
  and waits for earlier pause/resume transitions before accepting another takeover. Slow polls
  are coalesced; replies predating a completed mutation cannot discard new session leases.
  Failed takeover also reports rollback failures and identifies sessions that may remain paused.
  A daemon connection timeout now attempts to release Viewer-owned pauses and reports an
  unconfirmed resume instead of assuming the daemon exited and discarded its pause state.
- The computer-use matrix rejects JSON-RPC errors, missing screenshot evidence, and incomplete
  isolation coverage. Early MCP exit and shutdown are handled without hanging, fixtures are
  private and unique per run, and raw failure text is excluded from structured step labels.
- Setup and troubleshooting distinguish preview support, prerequisite checks, live session
  testing, and isolation qualification; log-sharing guidance accounts for sensitive error text.

- `SIGTERM`/`SIGINT` and `daemon stop` no longer refuse while a named session teardown is in
  flight; they wait for it (bounded) instead, so a supervisor's stop is not escalated to
  `SIGKILL`. The daemon's signal handler also exits when a previous daemon's detached recovery
  records are still inside their grace period, leaving those records on disk for the next daemon
  and saying so; the interactive `spaceo daemon stop` keeps asking the operator to wait.
- `session.create` for a different name is accepted while another session tears down; only the
  name being torn down is refused (as "already exists"). The janitor keeps reaping exited apps
  and recovering detached records during a teardown and no longer aborts its whole reclamation
  pass on one failed session.
- A pause set by the human operator (Viewer, or `--operator`) can no longer be cleared by the
  agent's own lease, and `run` is refused into a paused tile.
- `session.list`, heartbeats, and janitor passes no longer overwrite a `--keep-apps` cleanup
  intent in the durable record with "terminate", so crash recovery honours it.
- A neighbouring session's tile screenshot excludes the pre-teardown windows and processes of a
  session that is tearing down instead of failing for the length of the teardown.
- A DevTools send failure retires the dead WebSocket so the next attach starts clean.
- Session ids are bounded to 128 characters / 512 UTF-8 bytes; destroying a name that is neither
  live nor detached says "no session named" rather than "no detached session named".
- The daemon line-buffers stdout, so its startup and recovery lines reach a log file or the MCP
  startup-diagnostics file as they are written rather than at exit. The MCP server stops waiting
  as soon as a spawned daemon exits over a stale non-socket path instead of polling for 10 s.
- Viewer: releasing Control (or losing it to a stream restart, selection change, permission
  loss, session end, or disconnect) always resumes the sessions it paused; a pause round-trip
  that completes after Control was released hands input back instead of re-enabling it; and a
  refused heartbeat for a Viewer-owned session drops that lease instead of reading as a daemon
  disconnect that empties the navigator every poll.

- Shared clipboard shortcuts now fail closed consistently: Command-C, Command-X, and Command-V
  cannot overwrite or disclose the user's pasteboard through either native or Chromium input.
- Chromium input no longer silently degrades when target attachment is ambiguous or unavailable;
  every web command verifies its exact bound target first.
- Destroying one live session no longer holds the process-wide command gate during process-exit
  waits, so other sessions remain responsive.
- Isolation reports use the public Accessibility focused-application attribute as explicitly
  inferred keyboard/text-route evidence when available, while retaining a partial verdict when it
  is unavailable.

- Native `type` and `key` now refuse before sending when a multi-window application would route
  the keystroke to a different or unidentifiable window. Type read-back is scoped to the requested
  window instead of attributing another document's text to a successful command.
- Tile captures exclude windows owned by neighbouring sessions, including windows created during
  the AX-to-ScreenCaptureKit race, and fail closed when an overlapping foreign window cannot be
  resolved. Oversized or unmovable windows can no longer leak another agent's pixels into a tile
  screenshot (SPAO-148).
- A transient or partial Accessibility enumeration no longer erases live windows that the
  WindowServer still attributes to the session's process; containment, audit, and teardown retain
  those windows with current geometry and re-check ownership before acting.
- Whole-display Viewer captures are named for the display rather than the previously selected
  session, and app reaping now leaves a durable lifecycle record.
- Viewer packaging now includes the canonical icon and brand mark, and CI verifies the complete
  ad-hoc-signed bundle as well as the standalone release binaries.
- A `spaceo daemon stop` that reports incomplete teardown no longer disables the daemon. It
  previously latched shutdown before running teardown, so every later command — including `ping`,
  `session list`, and cleanup retries — was refused and the janitor stayed stopped, leaving
  `kill -9` (which abandons the surviving apps and displays) as the only exit. Shutdown state and
  the janitor are now restored on every failed stop; a successful stop remains terminal.
- Turning Viewer Control off, or switching the streamed display, no longer freezes the Viewer
  window. Both transitions waited on the input queue, so they inherited the worst case of whatever
  was still being delivered — Accessibility hit-testing has a one-second timeout per candidate
  window under the pointer, plus focus-settle and pointer-pacing delays. Clicking a point stacked
  with several windows and then pressing the Control-Command-Escape exit chord could beachball the
  UI for seconds, with no frames painted and an unresponsive toolbar, at the one moment that
  escape hatch has to work. The cleanup is now scheduled onto the input queue instead of awaited;
  held keys and buttons are still released and queued input is still cancelled, because the gate
  epoch already invalidates the backlog synchronously.
- A request that arrives in pieces is no longer answered with `malformed message`. The daemon's
  framing treated a receive timeout and a mid-connection hangup as the end of a line, so a client
  that paused between writes for longer than the two-second socket timeout had its half-message
  decoded and rejected — and the request never ran, at an effective deadline shorter than the
  advertised one. A line is now a line only once its newline actually arrives; a stall waits out
  the caller's deadline instead. Symmetrically, a response too large for the socket buffer going
  to a slow reader is written to completion rather than abandoned mid-body, which used to reach
  the CLI and MCP clients as a JSON decode error rather than as the transport stall it was.

#### Security

- Public release requires qualification of the exact signed artifact and explicit
  approval after all security and display-safety gates pass.
- Release packaging fails closed outside `arm64`.

## Release-notes process

Every user-visible pull request should update `[Unreleased]` under `Added`, `Changed`,
`Deprecated`, `Removed`, `Fixed`, or `Security`. Release notes describe observable behavior and
migration or rollback implications; they are not generated solely from commit titles.

For an approved release:

1. confirm the target version matches `VERSION` and `SpaceOVersion.current`;
2. move the accumulated entries into `## [MAJOR.MINOR.PATCH] - YYYY-MM-DD`;
3. leave a new empty `[Unreleased]` section;
4. link the notes from the GitHub release and retain the qualification record; and
5. if a security issue is under embargo, add the public detail only when coordinated disclosure
   permits it.

Do not call an artifact supported, publish its tag, or mark a signing/notarization ticket complete
until the exact public artifact has passed the release policy.
