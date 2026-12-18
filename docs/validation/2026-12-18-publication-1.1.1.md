# SpaceO 1.1.1 publication record

SpaceO [1.1.1](https://github.com/ParthJadhav/SpaceO/releases/tag/v1.1.1) was published as
latest, non-draft and non-prerelease on December 18, 2026 (15:33 UTC). Its public notes match the
committed [release notes](../RELEASE_NOTES_1.1.1.md), including the qualification exception.

## Owner decision and limits

The owner instructed: "fix and test all issues. Once done create a release". The
[policy](../RELEASE_POLICY.md#current-status) and
[preparation record](2026-12-18-release-1.1.1.md) record this as GO for 1.1.1. The exception
covers:
- the missing full live suite and computer-use matrix on the release source;
- missing signed-artifact behavior qualification;
- the paths the preparation record lists as covered by deterministic tests only.

It is conditional on all source, signing, notarization, provenance and distribution checks. The
exception applies only to 1.1.1.

## Immutable candidate

| Field | Value |
|---|---|
| Source on `main` | `4ebf88cb2465564f5d4b6033378bb6c3092c6f47` |
| Release preparation | [PR #78](https://github.com/ParthJadhav/SpaceO/pull/78) |
| Included PRs | [#75](https://github.com/ParthJadhav/SpaceO/pull/75), [#76](https://github.com/ParthJadhav/SpaceO/pull/76), [#77](https://github.com/ParthJadhav/SpaceO/pull/77), [#78](https://github.com/ParthJadhav/SpaceO/pull/78) |
| Annotated tag | `v1.1.1` |
| Tag object | `d76ce00b267cbde625b03e5086e80ebda1db7900` |
| Candidate/publication workflow | [50325500752](https://github.com/ParthJadhav/SpaceO/actions/runs/50325500752); candidate attempt 1, publication attempt 1, successful |
| Actions artifact ID | `17239753220` |
| Artifact archive SHA-256 | `59972d3942ae11539bfd9b4494aef4e3f898695d4cf33e62b25622fc0ad361bb` |
| DMG | `SpaceO-1.1.1-macOS-arm64.dmg` |
| DMG bytes | `14380669` |
| DMG SHA-256 | `a3253602883b83b8d9ebfb414b35badab5be7eba69b43b65b083fc0352d71709` |
| GitHub release ID | `488099466` |

## Verification

- **Local release gates** passed on the release source; see the
  [preparation record](2026-12-18-release-1.1.1.md#isolated-verification).
- **CI before tagging.** [PR CI](https://github.com/ParthJadhav/SpaceO/actions/runs/50322136623)
  and [merged-source CI](https://github.com/ParthJadhav/SpaceO/actions/runs/50324011207) passed on
  pinned Xcode 26.3. Codex review of #78 raised three findings on the first revision. All
  three were fixed, and its review of the merged revision reported none.
- **Candidate.** The first attempt built, tested, signed, notarized and stapled the source with
  no stapler retry needed, under the protected `release` approval.
- **Independent verification.** The archive was downloaded by immutable artifact ID. Its SHA-256
  matched GitHub's digest and it held the five expected files. `verify-candidate` from a detached
  checkout of the tag then authenticated:
  - candidate provenance (commit, tag object, run and attempt);
  - publisher and checksum signatures;
  - notarization staples;
  - Gatekeeper and fresh-mount distribution on arm64 macOS 27.3 (26C60).

  No Viewer or session was launched.
- **Publication.** The protected `release-publication` approval named the exact source, tag
  object, artifact ID and digest, and the exception. The publication job reverified the retained
  candidate and published it without rebuilding. Neither protected environment was bypassed.
- **Public downloads.** All five assets were downloaded through unauthenticated public release
  URLs, and each was byte-identical to the retained candidate. `verify-candidate` passed again
  on the public bytes. The latest-release status and the published notes were checked.
- **Installer.** The public `install.sh` at `v1.1.1` installed 1.1.1 into a temporary home,
  binary and application directory with `--no-setup --no-clients --no-modify-path`. The installed
  CLI reported 1.1.1, and the installed Viewer reported 1.1.1 and passed strict signature and
  Gatekeeper checks. The MCP smoke check (35 tools) passed against the installed CLI on a
  throwaway socket, and no process from it remained. The temporary install was then removed.
- Source, merge and annotated-tag metadata use GitHub noreply identities. Version 1.0.11 remains
  available for rollback. Version 1.1.0 stays tagged and unpublished.
- **Development Mac.** The same public installer then updated the owner's CLI and the Viewer
  in `/Applications` to 1.1.1, as the owner had asked for a local install. With no session
  running, `spaceo daemon restart --operator` replaced the daemon. `spaceo doctor` reported
  CLI, daemon, MCP client and Viewer at 1.1.1, display lifecycle `ready` and no SpaceO display.
  No signed-Viewer behavior was exercised.

No screenshots, Accessibility content or credentials are committed.
