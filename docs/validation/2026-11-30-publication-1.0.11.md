# SpaceO 1.0.11 publication record

SpaceO [1.0.11](https://github.com/ParthJadhav/SpaceO/releases/tag/v1.0.11) was published as
latest, non-draft and non-prerelease on November 30, 2026 (09:08 UTC). Its public notes match the
committed [release notes](../RELEASE_NOTES_1.0.11.md), including the qualification exception.

## Owner decision and limits

The owner directed that the fix for [#71](https://github.com/ParthJadhav/SpaceO/issues/71) be
tested, merged and deployed through the existing authorized release process. The
[policy](../RELEASE_POLICY.md#current-status) and
[preparation record](2026-11-30-release-1.0.11.md) record this as GO for 1.0.11. The exception
covers:
- the missing full live suite and computer-use matrix on the release source;
- missing signed-artifact behavior qualification;
- no run with a Sidecar display or on a long-uptime host with swap in use.

It is conditional on all source, signing, notarization, provenance and distribution checks. The
exception applies only to 1.0.11.

## Immutable candidate

| Field | Value |
|---|---|
| Source on `main` | `926b4462b3521ff3b3876645eac06036f681505f` |
| Release preparation | [PR #73](https://github.com/ParthJadhav/SpaceO/pull/73) |
| Included PRs | [#72](https://github.com/ParthJadhav/SpaceO/pull/72) |
| Annotated tag | `v1.0.11` |
| Tag object | `66982eb1cda9af5a98c6b3bc912562e9566031df` |
| Candidate/publication workflow | [46385902393](https://github.com/ParthJadhav/SpaceO/actions/runs/46385902393); candidate attempt 1, publication attempt 1, successful |
| Actions artifact ID | `15361461450` |
| Artifact archive SHA-256 | `cdf5f6f160ecccabde2273644d764be32eab619ab02e510f22bfc5a65523750c` |
| DMG | `SpaceO-1.0.11-macOS-arm64.dmg` |
| DMG bytes | `13887999` |
| DMG SHA-256 | `19f36dec4df44a47ce82803354b620abe8d342f8c21e680b2cfcc843ced18be6` |
| GitHub release ID | `463125314` |

## Verification

- **Local release gates** passed on the release source; see the
  [preparation record](2026-11-30-release-1.0.11.md#deterministic-evidence).
- **CI before tagging.** [PR CI](https://github.com/ParthJadhav/SpaceO/actions/runs/46383708548)
  and [merged-source CI](https://github.com/ParthJadhav/SpaceO/actions/runs/46384926749) passed on
  pinned Xcode 26.3. Codex review of #72 and #73 reported no findings.
- **Candidate.** The first attempt built, tested, signed, notarized and stapled the source with
  no stapler retry needed, under the protected `release` approval.
- **Independent verification.** The archive was downloaded by immutable artifact ID. Its SHA-256
  matched GitHub's digest and it held the five expected files. `verify-candidate` from a detached
  checkout of the tag then authenticated:
  - candidate provenance (commit, tag object, run and attempt);
  - publisher and checksum signatures;
  - notarization staples;
  - Gatekeeper and fresh-mount distribution on arm64 macOS 27.2 (26B5091g).

  No Viewer or session was launched.
- **Publication.** The protected `release-publication` approval named the exact source, tag
  object, artifact ID and digest, and the exception. The publication job reverified the retained
  candidate and published it without rebuilding. Neither protected environment was bypassed.
- **Public downloads.** All five assets were downloaded through unauthenticated public release
  URLs, and each was byte-identical to the retained candidate. `verify-candidate` passed again
  on the public bytes. The latest-release status and the published notes were checked.
- **Installer.** The public `install.sh` at `v1.0.11` installed 1.0.11 into a temporary home,
  binary and application directory with `--no-setup --no-clients --no-modify-path`. The installed
  CLI reported 1.0.11, and the installed Viewer reported 1.0.11 and passed strict signature and
  Gatekeeper checks. The MCP smoke check (35 tools) passed against the installed CLI on a
  throwaway socket, and no process from it remained. The temporary install was then removed.
- Source, merge and annotated-tag metadata use GitHub noreply identities. Version 1.0.10 remains
  available for rollback.
- **Development Mac.** Its installed CLI, LaunchAgent and running daemon were not changed.
  Updating it is a separate host change for the owner.

No screenshots, Accessibility content or credentials are committed.
