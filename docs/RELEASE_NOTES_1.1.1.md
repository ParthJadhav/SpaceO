# SpaceO 1.1.1

SpaceO gives AI agents their own screens on your Mac. Keep working on your desktop while they
use real apps, and step in when a task needs you.

Version 1.1.0 was tagged but not published. This release carries its changes and three fixes.

## See who needs you

- **Needs You** collects requests from every agent. Select a task to see what the agent is
  waiting for, then use **Take Control**. Press **Control-Command-Escape** to hand it back.
- Watch a whole shared screen or focus on one task. Zoom, switch views and open **Details**
  from the floating bar below the picture.
- The Viewer uses Liquid Glass on macOS 26 and later and a frosted appearance on older Macs.
  Turn on **Reduce transparency** in macOS for solid controls.
- Use **Connect an Agent** in the sidebar to set up another AI tool.
- The Viewer uses less text throughout. Banners, Settings, the setup guide, confirmations
  and tooltips are shorter.

## Recover from the Viewer

- A refused action stays at the top of the window until you dismiss it or it no longer
  applies. **Remove Display** could previously be confirmed and appear to do nothing.
- When SpaceO blocks display changes, the Viewer shows **SpaceO needs recovery** with the
  reason. **Recover** stops SpaceO, clears the block once the Mac is ready and starts the
  Viewer's version.
- If SpaceO cannot stop because it still holds a screen, the sheet offers **End SpaceO**.
  It asks you to confirm, checks the Mac again and then ends the process. macOS removes
  the screen and may briefly rearrange your windows.
- When the running SpaceO is older than the Viewer, **Restart** updates it once sessions
  finish.

## Run several agents with fewer interruptions

- An agent can keep its session alive while another screen connects or closes. A late cleanup
  request can no longer release a screen tile that another task has started using.
- Each agent's session list now limits window discovery and task details to its own sessions.
  Operators can still see every session. Apps continue to run as your logged-in Mac user.
- SpaceO checks for disconnected clients and expired requests before starting queued work.
  An action already in progress can finish. Check the app before retrying a click or payment.
- Most empty screens can close after 15 seconds. SpaceO keeps the last one available for
  reuse for up to five minutes when safe. Temporary memory pressure while idle can clear
  after fresh checks. Run `spaceo doctor --sample-health` to see what is holding things up.
- A burst of reads from swap no longer leaves an empty screen attached and SpaceO unable
  to quit. With a verified screen and no swap-outs, SpaceO pauses until two quiet intervals
  pass, then resumes cleanup. Swap-outs and memory pressure still block.

## Multiple monitors and testing limits

If macOS inserts a virtual screen between physical monitors, the first attempt can still
shift a monitor. For one specific layout change, SpaceO now tries to remove the new screen
and confirm the original arrangement. It refuses the session and avoids repeating that
attempt on the same layout in the running daemon. If restoration cannot be verified, display
work stays blocked.

The live desktop suite, computer-use matrix and hands-on testing of the signed app were
not run for this version. A local build of the Viewer recovered one blocked 1.0.9 daemon,
removed an empty screen and restarted an older daemon on one Mac. Real monitor
restoration, Sidecar, long-uptime memory pressure, recovery with running sessions, live
Viewer control and the swap pause on real paging still need hardware confirmation. The
multi-agent tests use simulated displays. Use Viewer on a physical display. Managed
Electron app launches remain unsupported.

## Updating and rollback

Install the CLI and Viewer together. Finish active tasks, then use **Restart** in the Viewer
or run `spaceo daemon restart --operator`. Restart your MCP clients and check `spaceo doctor`.
Existing safety blocks remain in place.

See the [update guide](https://github.com/ParthJadhav/SpaceO/blob/v1.1.1/docs/UPDATING.md).
For rollback, use [1.0.11](https://github.com/ParthJadhav/SpaceO/releases/tag/v1.0.11) and
follow the [installation guide](https://github.com/ParthJadhav/SpaceO/blob/v1.1.1/docs/INSTALL.md).
