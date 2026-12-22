# SpaceO 1.1.2 publication record

SpaceO [1.1.2](https://github.com/ParthJadhav/SpaceO/releases/tag/v1.1.2) was published as
latest, non-draft and non-prerelease on December 22, 2026 (21:34 UTC). Its public notes match the
committed [release notes](../RELEASE_NOTES_1.1.2.md), including the missing qualification.

## Owner decision and limits

The owner approved signing first. After the signed candidate was verified, they were told which
tests had not run and instructed: "Make it public". This is recorded as GO for 1.1.2 with a
qualification exception, which covers:

- the missing full live suite and computer-use matrix on the release source;
- missing signed-artifact behavior qualification;
- the pointer-crossing report on a Mac with an active SpaceO display, covered by deterministic
  tests only.

It does not relabel any missing run as passed or approve a runtime safety bypass. The exception
applies only to 1.1.2.

The owner gave both approvals in chat. Their coding agent submitted them to the protected
`release` and `release-publication` environments from the owner's account, and each approval
comment says so. Neither environment was bypassed.

## Immutable candidate

| Field | Value |
|---|---|
| Source on `main` | `ccf2a58397059ac0aeb9b507f5b0d48359477ff6` |
| Release preparation | [PR #84](https://github.com/ParthJadhav/SpaceO/pull/84) |
| Included PRs | [#82](https://github.com/ParthJadhav/SpaceO/pull/82), [#83](https://github.com/ParthJadhav/SpaceO/pull/83), [#84](https://github.com/ParthJadhav/SpaceO/pull/84) |
| Annotated tag | `v1.1.2` |
| Tag object | `12f2d5a98f67733cd7b5b4fd35f629169fc0a1b2` |
| Candidate/publication workflow | [51059603563](https://github.com/ParthJadhav/SpaceO/actions/runs/51059603563); attempt 1, successful |
| Actions artifact ID | `17576002321` |
| Artifact archive SHA-256 | `0a239d88682b7e8de0b8e7eb8e7575ebb9f11d4f2d3984d010fb0a863dad6129` |
| DMG | `SpaceO-1.1.2-macOS-arm64.dmg` |
| DMG bytes | `14395270` |
| DMG SHA-256 | `ff581449fb1826dce31ffae47a737830e5e76b29a6a3e629ab830fd10669cc6f` |
| GitHub release ID | `493570331` |

## Verification

- **Local release gates** passed on the release source; see the
  [preparation record](2026-12-22-release-1.1.2.md#deterministic-evidence).
- **CI before tagging.** [PR CI](https://github.com/ParthJadhav/SpaceO/actions/runs/51056378057)
  and [merged-source CI](https://github.com/ParthJadhav/SpaceO/actions/runs/51057865561) passed.
  Codex review of #84 reported no findings.
- **Independent verification.** Before publication, `verify-candidate` from a detached checkout of
  the tag authenticated the downloaded candidate's provenance, signatures, notarization staples
  and distribution on arm64 macOS 27.3 (26C60).
- **Public downloads.** All five assets were downloaded through unauthenticated public release
  URLs, and each was byte-identical to that candidate. `verify-candidate` passed again on the
  public bytes. The latest-release status and the published notes were checked.
- **Installer.** The public `install.sh` at `v1.1.2` installed 1.1.2 into a temporary home, binary
  and application directory with `--no-setup --no-clients --no-modify-path`. The CLI and Viewer
  reported 1.1.2, and the Viewer passed strict signature and Gatekeeper checks. The temporary
  install was then removed. The MCP smoke check was not repeated on the installed CLI.
- The owner's installed CLI and running daemon were left untouched. No Viewer or session was
  launched.
- Source, merge and annotated-tag metadata use GitHub noreply identities. Version 1.1.1 remains
  available for rollback.
