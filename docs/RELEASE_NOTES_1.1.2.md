# SpaceO 1.1.2

This maintenance update makes two display problems easier to understand. Display, input and
session behavior is unchanged.

- **See where the pointer can leave your desktop.** An agent's screen extends the desktop even
  when you can't see it, so the pointer can wander onto it. `spaceo doctor` now lists each edge
  your displays share with a SpaceO display. The JSON output has the same data under
  `displays.pointerCrossings`. The check only reads the current arrangement.
- **Clearer advice when a screen can't be created.** The error now points to `spaceo doctor`. The
  agent playbook separates a safety refusal from a full pool, so agents no longer end running
  sessions to make room when that would not help.

## Validation and limits

The release source passed the deterministic suite, the optimized warnings-as-errors build, the MCP
smoke check and the release-security tests. The new report was checked on a Mac without a SpaceO
display, where it correctly lists nothing, and with simulated layouts.

The live suite, the computer-use matrix and hands-on testing of the signed app were not run for
this version. The release was prepared from an agent session on a desktop in use, where they must
not run. The [1.1.1 testing limits](RELEASE_NOTES_1.1.1.md#multiple-monitors-and-testing-limits)
still apply.

## Updating and rollback

Install the CLI and Viewer together. Finish active tasks, then use **Restart** in the Viewer or run
`spaceo daemon restart --operator`. Restart your MCP clients and check `spaceo doctor`. Version
1.1.1 remains available for rollback.

See the [update guide](https://github.com/ParthJadhav/SpaceO/blob/v1.1.2/docs/UPDATING.md).
