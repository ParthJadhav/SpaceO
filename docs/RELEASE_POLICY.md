# Release policy

This policy separates implemented release automation from evidence that a particular artifact is
safe and approved for public use. A successful source build, local ad-hoc signature, CI run, or
notarization submission alone is not a release.

## Distribution model

SpaceO's supported distribution is a versioned disk image outside the Mac App Store. Each public
release must contain:

- the `spaceo` CLI, daemon, and MCP server;
- `SpaceO Viewer.app`;
- a SHA-256 checksum sidecar; and
- a detached SpaceO publisher signature over that checksum.

The DMG must itself carry a Developer ID Application signature. The CLI and Viewer must use hardened-runtime Developer ID Application signatures with secure
timestamps. The Viewer and DMG must be notarized and stapled, and the mounted payload must pass
the repository's exact publisher requirements and Gatekeeper assessments. The expected publisher
is pinned in the installer and [verification instructions](INSTALL.md).

SpaceO is not distributed through or supported by the Mac App Store. Its private-API use,
background CLI/daemon model, and Accessibility and Screen Recording requirements are incompatible
with treating an App Store build as an equivalent artifact. An App Store Connect API key used
for Apple's notarization service does not make the resulting Developer ID DMG a Mac App Store
release.

## Platform and architecture

| Dimension | Public support policy | Current evidence |
|---|---|---|
| macOS | macOS 14 or later, subject to runtime capability checks and per-release qualification | `Package.swift` sets macOS 14 as the deployment target |
| Architecture | `arm64` for the first public release | The recorded live qualification is macOS 27 build 26A5368g on Apple Silicon |
| Intel | Not currently supported for public release | Release packaging fails closed outside `arm64`; no equivalent implementation or live qualification is recorded |
| Private APIs | Discovered independently at runtime; no OS-build allowlist | `spaceo doctor` reports availability; a resolved symbol is not by itself compatibility evidence |

A validation record is evidence, not a permanent host allowlist. Conversely, runtime discovery
does not make an untested host a supported release target. Expanding support to another
architecture requires its own build, signed-artifact verification, live qualification,
support-policy update, and maintainer approval. A universal DMG may be introduced only after both
slices and the combined artifact are independently verified.

## Required artifact qualification

The release owner selected a **native-app and Chromium** scope on 2026-09-24.
For the 1.0.1 privacy maintenance release, human Viewer control is qualified only
with Viewer on a physical display and the target application on a SpaceO virtual display.
Running Viewer inside a SpaceO virtual display is excluded: qualification observed intermittent
stream staleness in that nested arrangement, and no runtime fix is claimed. The owner explicitly accepted this disclosed scope and approved publication on September 28, 2026. This limitation is also recorded in the release
notes, README, installation, and setup guidance.

Managed Electron launches are outside this scope and must return
`unsupported_target` before starting a process. The full computer-use matrix must exercise
native and Chromium behavior and verify Electron refusal; refusal is an enforced product
limit, not a skipped renderer qualification. Electron support requires separate live
qualification before this limit can be removed. On 2026-09-27 the owner directed publishing
1.0.0 with this scope as a full (non-prerelease) GitHub release.
All signing, notarization, isolation, cleanup, and owner approval gates below still apply.

Before public approval, exercise the exact Developer ID-signed, notarized, and stapled candidate
obtained through the intended distribution path, not binaries left in `.build`. By explicit owner
direction on 2026-09-05, the implementer may perform this qualification in the owner-authorized
existing graphical login. A separate tester, clean Mac, or clean login is not required.
That desktop must be reserved for testing while the run is in progress; follow
[DISPLAY_SAFETY.md](DISPLAY_SAFETY.md).

Record existing applications, sessions, display topology, and permission state before testing;
preserve unrelated user state and verify it afterward. Do not switch users, log out, or change
display settings during a run. An interrupted run is not evidence: retain it, inspect and recover
the host before deciding whether another run is appropriate. Never automatically rerun it. Label the
result as implementer qualification on an existing login, not independent or fresh-user research.

The retained record must identify the commit and immutable tag candidate, version, artifact
SHA-256, macOS version/build, architecture, hardware class, display topology, TCC state, tester,
date, and results. At minimum it must show:

1. publisher signature, checksum, notarization staple, Gatekeeper, embedded version, and DMG
   verification using `make verify-distribution`;
2. a clean `spaceo doctor` before mutation, including physical and SpaceO display inventory;
3. CLI/MCP session creation, native app placement, Accessibility enumeration, direct input,
   capture, and truthful isolation reporting;
4. Viewer stream and control behavior, including the documented local escape path;
5. session destruction, daemon shutdown, app ownership behavior, and recovery where applicable;
6. no remaining SpaceO virtual display or daemon, and continued normal local display, pointer,
   keyboard, and focus behavior; and
7. rollback to the previous supported release or, for the first release, clean uninstall.

A skip, unknown required safety result, unexplained diagnostic, user-display disturbance, or
missing required result blocks public approval until resolved. Existing records under `docs/validation/` do not qualify a new artifact automatically.
The qualifier must download the immutable candidate produced by the workflow, verify
its candidate record and distribution, complete the intended-distribution checks above, and
retain or immutably link that result before approving publication.

## Live-test evidence

The live WindowServer suite is deliberately **not** an automated gate: commit `43a39d6`
(RELEASE_AUDIT Round 9) removed the commit-bound live record, the packaging dependency, and the
host-attestation opt-ins by owner decision, and neither CI nor `scripts/release.sh` runs or
verifies a live suite. What remains is an evidence requirement at approval time, checked by the
release owner rather than by automation: successful, fully-run (no-skip) executions of both the
live suite and the computer-use matrix — retained `make test-live-full` and
`make computer-use-check-full` logs from an Apple Silicon (`arm64`) host on the pinned toolchain —
against the release commit or a commit whose display/input behavior is unchanged since that run.
The release owner reviews that evidence at go/no-go; a missing, skipped, or failing live run
blocks approval exactly like any other unmet gate below.

## Public-release approval gates

The release owner must record a go/no-go decision only after all of the following are true:

- the intended commit is on the default branch and the immutable `vMAJOR.MINOR.PATCH` tag matches
  `VERSION` and `SpaceOVersion.current`;
- CI, optimized build, release security-policy tests, and MCP smoke pass, and the live-test
  evidence described above exists for the candidate;
- no open critical/high display-safety, input-safety, data-loss, security, signing, or
  distribution finding is accepted for the release;
- `CHANGELOG.md`, installation guidance, supported-platform policy, and known limitations match
  the candidate;
- Developer ID signing, notarization, stapling, checksum signing, exact-publisher verification,
  Gatekeeper assessment, and fresh-mount verification pass for the exact candidate;
- artifact qualification passes and its evidence is committed or linked immutably;
- rollback/uninstall artifacts and instructions are available; and
- the release owner explicitly approves publication after reviewing the evidence.

Tag creation starts candidate construction; it is not permission to publish. The credentialed
`candidate` job signs, notarizes, staples, verifies, and uploads one immutable GitHub Actions
artifact. That bundle contains the DMG, its signed checksum, and a Developer-ID-signed candidate
record binding their digests to the exact commit, tag object, workflow repository, run, and
attempt. Live-test evidence travels outside the bundle, as described above.

The separate `publication` job is gated by the protected `release-publication` environment and
must require an authorized reviewer in repository settings. It starts only after the candidate
artifact exists, downloads that artifact by immutable artifact ID, authenticates and repeats its
distribution verification, rechecks that the remote tag has not moved, and publishes those exact
files without rebuilding or using signing/notarization credentials. The existing `release`
environment may independently protect candidate signing credentials. For the retained 1.0.1
candidate, `publish-retained.yml` supplies the same post-artifact reviewer gate and pins the
original artifact, digest, source, tag object, and provenance. Its protected-main invocation
publishes the completed scope notes atomically with the five verified assets; it receives no
signing secrets. The publication environment permits `main` and release tags, while the signing
environment remains tag-only. Environment protection and
secrets are repository configuration, not claims made by this repository.

A maintainer must not bypass a failed gate by uploading locally built artifacts, rebuilding after
approval, or instructing users to disable Gatekeeper or SIP.

## Current status

Version `1.1.2` is [published as latest](https://github.com/ParthJadhav/SpaceO/releases/tag/v1.1.2)
as an **owner-directed release with a qualification exception**. On December 22, 2026 the owner
instructed: **"Go ahead and create releases for all the changes we have merged"**. After the signed
candidate was verified and the missing runs were listed, they instructed: **"Make it public"**. The
exception covers the missing full live suite, computer-use matrix and signed-artifact behavior
qualification. It does not relabel any missing run as passed or approve a runtime safety bypass.
See the [1.1.2 notes](RELEASE_NOTES_1.1.2.md) and
[preparation record](validation/2026-12-22-release-1.1.2.md). The exact signed candidate and all
five unauthenticated public downloads passed provenance and distribution verification; see the
[publication record](validation/2026-12-22-publication-1.1.2.md).

Version `1.1.1` remains [published for rollback](https://github.com/ParthJadhav/SpaceO/releases/tag/v1.1.1)
as an **owner-directed release with a qualification exception**. On December 18, 2026 the
owner instructed: **"fix and test all issues. Once done create a release"**. This is recorded as GO to construct and publish 1.1.1 from remote `main`,
conditional on passing source, CI, signing, notarization, immutable-candidate and distribution
checks. It carries the [Viewer redesign](https://github.com/ParthJadhav/SpaceO/pull/76),
[multi-agent fixes](https://github.com/ParthJadhav/SpaceO/pull/75), the
[swap-in pause](https://github.com/ParthJadhav/SpaceO/pull/77) and
[Viewer recovery](https://github.com/ParthJadhav/SpaceO/pull/78). The exception covers the
missing full live suite and computer-use matrix on the release source and missing
signed-artifact behavior qualification; the desktop was in use and not reserved. Targeted
live checks of the Viewer recovery ran on the owner's Mac with an ad hoc build and are
recorded as such, not as qualification. It does not relabel any missing run as passed or
approve a runtime safety bypass. See the [1.1.1 notes](RELEASE_NOTES_1.1.1.md) and
[preparation record](validation/2026-12-18-release-1.1.1.md). The exact signed candidate and all five
unauthenticated public downloads passed provenance and distribution verification through the
normal protected approvals; see the [publication record](validation/2026-12-18-publication-1.1.1.md).

Version `1.1.0` was tagged at `7842c35` and never published. Its candidate run was cancelled
after an installed 1.0.9 daemon latched during live-test preparation. The tag stays; see its
[preparation record](validation/2026-12-17-release-1.1.0.md).

Version `1.0.11` is [published as latest](https://github.com/ParthJadhav/SpaceO/releases/tag/v1.0.11)
as an **owner-directed maintenance release with a qualification
exception**. On November 30, 2026 the owner directed that the fix for
[#71](https://github.com/ParthJadhav/SpaceO/issues/71) be tested, merged and deployed through the
existing authorized release process. This is recorded as GO to construct and publish 1.0.11 from
remote `main`, conditional on passing source, CI, signing, notarization, immutable-candidate and
distribution checks. The release carries [#72](https://github.com/ParthJadhav/SpaceO/pull/72):
swap-ins alone are tolerated up to a bounded per-sample allowance, and an active display without
any CoreGraphics mode (reported for Sidecar) is admitted beside a moded display. The exception
covers the missing full live suite and computer-use matrix on the release source, missing
signed-artifact behavior qualification, and no Sidecar or long-uptime swap hardware run; the
release was prepared from an agent session on the owner's active desktop, where those runs are
not permitted. It does not relabel any of them as passed or approve a runtime safety bypass. See
the [1.0.11 notes](RELEASE_NOTES_1.0.11.md) and
[preparation record](validation/2026-11-30-release-1.0.11.md). The exact signed candidate and all five
unauthenticated public downloads passed provenance and distribution verification through the
normal protected approvals; see the [publication record](validation/2026-11-30-publication-1.0.11.md).

Version `1.0.10` remains [published for rollback](https://github.com/ParthJadhav/SpaceO/releases/tag/v1.0.10)
as an **owner-directed maintenance release with a qualification exception**. On November 8, 2026, after the untangle refactor ([#67](https://github.com/ParthJadhav/SpaceO/pull/67))
merged, the owner instructed: **"merge, deploy and create a new version"**. This is recorded as GO
to construct and publish 1.0.10 from remote `main`, conditional on passing source, CI, signing,
notarization, immutable-candidate and distribution checks. The release carries the retired
WindowServer-report admission check ([#62](https://github.com/ParthJadhav/SpaceO/pull/62)) and the
behavior-preserving refactor (#67). The exception covers the missing full live suite and
computer-use matrix on the release source, and missing signed-artifact behavior qualification;
the release was prepared from an agent session on the owner's active desktop, where those runs
are not permitted. The normal-admission run recorded for RA-057 used a source build before #67.
It does not relabel any of them as passed or approve a runtime safety bypass. See the
[1.0.10 notes](RELEASE_NOTES_1.0.10.md) and
[preparation record](validation/2026-11-08-release-1.0.10.md). The exact signed candidate and all five
unauthenticated public downloads passed provenance and distribution verification through the
normal protected approvals; see the [publication record](validation/2026-11-08-publication-1.0.10.md).

Version `1.0.9` remains [published for rollback](https://github.com/ParthJadhav/SpaceO/releases/tag/v1.0.9)
as an **owner-directed maintenance release with a qualification exception**. On October 16, 2026, after the RA-057 fix merged and the owner was told that no
release contained it and that the host cleanup had not been run, the owner granted
administrator access on this Mac and instructed: **"do everything which is needed"** and
**"do not log out though"**. This is recorded as GO to apply the cleanup on this Mac and to
construct and publish 1.0.9, conditional on passing source, CI, signing, notarization,
immutable-candidate and distribution checks. The exception covers live checks that ran under the
testing-host override because normal admission refused display creation for the rest of the boot
after the 01:13 WindowServer watchdog report, the missing full live suite and computer-use matrix,
missing signed-artifact behavior qualification, and RA-057 remaining open until a normal-admission
run. It does not relabel them as passed or approve a runtime safety bypass. See the
[1.0.9 notes](RELEASE_NOTES_1.0.9.md) and
[preparation record](validation/2026-10-16-release-1.0.9.md). The exact signed candidate and all five
unauthenticated public downloads passed provenance and distribution verification through the
normal protected approvals; see the [publication record](validation/2026-10-16-publication-1.0.9.md).

After publication, by owner direction, [#62](https://github.com/ParthJadhav/SpaceO/pull/62) retired
the WindowServer-report admission check in source; 1.0.9 still has it. A normal-admission run on
the cleaned development Mac then met RA-057's closing condition, recorded in the
[normal-admission runs](validation/2026-10-16-colorsync-display-identities.md#normal-admission-runs-after-the-report-gate-was-retired).
That run used a source build, not the signed 1.0.9 artifact. It does not close 1.0.9's other
gaps: the full live suite, the computer-use matrix and signed-artifact behavior qualification
remain missing.

Version `1.0.8` remains [published for rollback](https://github.com/ParthJadhav/SpaceO/releases/tag/v1.0.8)
as an **owner-directed maintenance release with a qualification exception**. On October 15, 2026, after the open issues and pull requests were handled and two
newly found issues were filed, the owner instructed: **"Fix the issues which came up as well and
release the new version. Do everything autonomously"**. This is recorded as GO to construct and
publish 1.0.8, conditional on passing source, CI, signing, notarization, immutable-candidate and
distribution checks. The exception covers the incomplete full live suite (stopped after 4 of 15
passing cases under sustained ColorSync load), the computer-use matrix not repeated on the exact
release source, missing signed-artifact behavior qualification, and open RA-057. It does not
relabel them as passed or approve a runtime safety bypass. See the
[1.0.8 notes](RELEASE_NOTES_1.0.8.md) and
[preparation record](validation/2026-10-16-release-1.0.8.md). The exact signed candidate and all five
unauthenticated public downloads passed provenance and distribution verification through the
normal protected approvals; see the [publication record](validation/2026-10-16-publication-1.0.8.md).

Version `1.0.7` remains [published for rollback](https://github.com/ParthJadhav/SpaceO/releases/tag/v1.0.7)
as an **owner-directed maintenance release with a qualification exception**. After the fixes
merged and the owner was told that the earlier ColorSync spike
remains open and no new release had been published, the owner instructed: **"Create a new release"**.
This is recorded as GO to construct and publish 1.0.7, conditional on passing source, CI, signing,
notarization, immutable-candidate and distribution checks. The exception covers the missing full
live suite, computer-use matrix, new exact-artifact behavior qualification and open RA-057. It
does not relabel them as passed or approve a runtime safety bypass. A focused native workflow
passed under private historical-admission/page-in waivers; that is modified-build evidence, not
qualification of the signed candidate. Runtime refusal, owner retention and protected publication
remain intact. The exception applies only to 1.0.7; future versions retain the default gates.
See the [1.0.7 notes](RELEASE_NOTES_1.0.7.md) and
[preparation record](validation/2026-10-04-release-1.0.7.md). The exact signed candidate and all
five unauthenticated public downloads passed provenance and distribution verification through
the normal protected approvals; see the [publication record](validation/2026-10-04-publication-1.0.7.md).

Version `1.0.6` remains [published for rollback](https://github.com/ParthJadhav/SpaceO/releases/tag/v1.0.6)
as an **owner-directed maintenance release with a qualification exception**. On October 3, 2026 the owner requested fixes for the open user issues, a new release,
deployment and issue replies, and authorized testing this computer without follow-up questions.
That release-specific direction is recorded as GO to construct and publish 1.0.6 with the missing
new live/artifact behavior qualification and open RA-057 disclosed, conditional on passing source,
CI, signing, notarization, immutable-candidate and distribution checks. Read-only host admission
refused a recent WindowServer diagnostic; no live workload followed it. No safety finding or missing
qualification is relabeled as passed. The exception applies only to 1.0.6 and does not bypass
runtime refusal, owner retention, signing or protected publication. See the
[1.0.6 notes](RELEASE_NOTES_1.0.6.md) and
[issue-fix record](validation/2026-10-03-user-issues-1.0.6.md). The exact signed candidate and all
five unauthenticated public downloads passed provenance and distribution verification through
the normal protected approvals; see the [publication record](validation/2026-10-03-release-1.0.6.md).

Version `1.0.5` remains [published for rollback](https://github.com/ParthJadhav/SpaceO/releases/tag/v1.0.5)
as an **owner-directed release with a qualification exception**. After reviewing the implemented
safeguards, 1,701-test verification summary, and the explicit statement that the macOS root cause
remained unresolved and installation/release
were held pending another test Mac, the release owner instructed: **"do a release"**.
That instruction is recorded as GO to construct and publish 1.0.5 with those limitations
disclosed, conditional on the ordinary source, signing, notarization and distribution checks.
This exception covers the missing new live/artifact behavior qualification and the open
RA-057 display-safety finding. It does not turn either into a pass or resolve the incident.
No new stress test is authorized on the affected Mac. All runtime refusal, signing, immutable
tag and protected-environment controls remain intact. The exception applies only to 1.0.5;
future releases retain the default gates above. The exact signed candidate and all five public
downloads passed provenance and distribution verification. See the [1.0.5 notes](RELEASE_NOTES_1.0.5.md)
and [publication record](validation/2026-09-30-release-1.0.5.md).

Version `1.0.4` is **on hold and unpublished** after the
[September 29 freeze investigation](validation/2026-09-29-freeze-investigation.md).
Its signed candidate was constructed, but the waiting publication workflow was canceled.
The tag is immutable; passing test assertions did not establish a healthy host, and neither a
restart nor a quiet counter sample supplies the missing qualification.

Complete freeze-prevention qualification still requires a separately reserved test Mac.
Do not resume stress or display-churn tests on the affected daily-use Mac.
Retain preflight and postflight health results plus bounded system-service timeout evidence for
the entire XCTest, MCP and performance workload. A functional pass with unhealthy or unavailable
system evidence fails qualification. The source hardening does not qualify the existing 1.0.4
artifact, and the immutable candidate/tag must not be moved to include it.

Version `1.0.3` remains [available as a previous release](https://github.com/ParthJadhav/SpaceO/releases/tag/v1.0.3), published
by explicit release-owner direction after the qualification gaps were reported. The owner made a
release-specific exception for incomplete physical Viewer pointer evidence and the unresolved
Chromium soak diagnostic; neither is recorded as passing or fixed. The same five signed assets
and immutable tag were retained through the initial publication, withdrawal and owner-authorized
republication. See the [1.0.3 record](validation/2026-09-28-release-1.0.3.md) for the decision,
passing checks, known limitations and public-download verification. Version 1.0.1 remains
available for rollback; 1.0.2 was never published. This exception does not weaken runtime safety
controls or change the default qualification requirements for future releases.

### Previous 1.0.1 qualification

Version `1.0.1` is [published](https://github.com/ParthJadhav/SpaceO/releases/tag/v1.0.1) and its
public downloads are verified. The owner accepted the physical-display Viewer scope and approved
publication on September 28, 2026, then explicitly confirmed normal local pointer, keyboard, and
app focus behavior. Protected publication [36397664909](https://github.com/ParthJadhav/SpaceO/actions/runs/36397664909)
published the original qualified bytes with the scope disclosure present at first availability.
All five unauthenticated public downloads matched the candidate; signatures, provenance,
notarization, Gatekeeper, fresh-mount verification, and private-prefix installation passed.

The old signed release stayed available until verification completed. Its release, tag, and
candidate artifact were then retired as authorized for privacy cleanup, with private recovery
copies retained and exact tag protections restored. The immutable `v1.0.1` tag did not move.

Display, input, and session implementation is unchanged from the September 26 live qualification.
Relative to pre-migration main, only the embedded version changes in runtime source; relative to
1.0.0, the candidate also includes the existing unreadable-MCP-configuration fix. Exact-artifact
verification, the full live suite, and the full computer-use matrix passed. Interactive Viewer
qualification also passed after normal owner unlock, with Viewer on the built-in display and
the synthetic target on a virtual display. The retained record documents the inspected nested
automation limitations and final cleanup. Results are retained under
`docs/validation/2026-09-28-privacy-release.md`. The owner-approved scope, protected publication, and public-download verification are recorded
there; the unsupported nested Viewer arrangement remains explicitly excluded.

Publisher name and Team ID remain public code-signing metadata. GitHub retains read-only PR refs
and cached historical views independently of branch rewrites; source cleanup cannot promise
removal from those views or from third-party clones.
