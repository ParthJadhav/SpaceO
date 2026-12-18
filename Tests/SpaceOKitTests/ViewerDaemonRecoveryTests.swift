import XCTest
@testable import SpaceOKit
@testable import SpaceOViewer

/// A daemon that has stopped changing displays, the refusals it gives, and the recovery the
/// Viewer offers. No test here starts a process, sends a signal, or touches a display.
final class ViewerDaemonRecoveryTests: XCTestCase {

    private static let latchReason = "display safety circuit is open: host health: "
        + "swap_activity; stop live work and inspect docs/DISPLAY_SAFETY.md before recovery"

    private func daemon(
        version: String = "1.1.0",
        safety: DisplaySafetyStatus? = nil,
        health: DisplayHostHealthReport? = nil,
        supervised: Bool? = nil,
        instance: UUID = UUID()
    ) -> DaemonRuntimeInfo {
        var info = DaemonRuntimeInfo(
            version: version, executableSHA256: nil, pid: 50_269, instanceID: instance,
            startedAt: Date(), supervisedByLaunchd: supervised, displaySafety: safety)
        info.hostHealth = health
        return info
    }

    private func latched(version: String = "1.0.9", instance: UUID = UUID()) -> DaemonRuntimeInfo {
        daemon(version: version,
               safety: DisplaySafetyStatus(state: .blocked, reason: Self.latchReason),
               health: DisplayHostHealthReport(state: .blocked, reasons: ["swap_activity"],
                                               memoryPressure: 1, swapinsDelta: 5_572,
                                               swapoutsDelta: 0),
               instance: instance)
    }

    private func condition(
        _ daemon: DaemonRuntimeInfo, sessions: Int = 0, displays: Int = 1
    ) -> ViewerDaemonCondition {
        .evaluate(daemon: daemon, liveSessions: sessions, virtualDisplays: displays,
                  viewerVersion: "1.1.0")
    }

    private func pool(_ daemon: DaemonRuntimeInfo, displays: [UInt32] = [6]) -> Response {
        var response = Response(ok: true)
        response.daemon = daemon
        response.displays = displays.map {
            DisplayPool.DisplayReport(displayID: $0, x: 0, y: 0, width: 1_920, height: 1_080,
                                      capacity: 1, used: 0, spaces: [])
        }
        return response
    }

    // MARK: - Reading the daemon's state

    func testSafetyIsReadFromWhatTheDaemonReports() {
        XCTAssertEqual(ViewerDisplaySafety.evaluate(nil), .ready)
        XCTAssertEqual(ViewerDisplaySafety.evaluate(daemon()), .ready,
                       "a daemon too old to report safety has not refused anything")
        XCTAssertEqual(ViewerDisplaySafety.evaluate(latched()),
                       .blocked(reason: Self.latchReason))

        let paused = daemon(health: DisplayHostHealthReport(
            state: .blocked, reasons: ["swap_activity"], temporaryRefusal: true))
        XCTAssertEqual(ViewerDisplaySafety.evaluate(paused), .paused(reasons: ["swap_activity"]))

        let hardFault = daemon(health: DisplayHostHealthReport(
            state: .blocked, reasons: ["memory_pressure"]))
        XCTAssertEqual(ViewerDisplaySafety.evaluate(hardFault),
                       .blocked(reason: "host health: memory_pressure"))

        let long = daemon(safety: DisplaySafetyStatus(
            state: .blocked, reason: String(repeating: "x", count: 5_000)))
        XCTAssertEqual(ViewerDisplaySafety.evaluate(long).daemonReason?.count,
                       ViewerDisplaySafety.maximumReasonLength)
    }

    func testOnlyAHostHealthLatchIsClearedByTheViewer() {
        XCTAssertTrue(ViewerDisplaySafety.evaluate(latched()).isHostHealthLatch)
        let other = daemon(safety: DisplaySafetyStatus(
            state: .blocked, reason: "display safety circuit is open: teardown not verified"))
        XCTAssertFalse(ViewerDisplaySafety.evaluate(other).isHostHealthLatch)
        XCTAssertFalse(ViewerDisplaySafety.ready.isHostHealthLatch)
    }

    func testAStoppedOutdatedDaemonIsExplainedInOneBanner() {
        let banners = ViewerWorkspaceBanner.banners(
            connectivity: .connected, daemon: latched(), daemonRestarted: false,
            viewerVersion: "1.1.0")
        XCTAssertEqual(banners.map(\.kind), [.blocked],
                       "the version notice must not sit beside, and bury, the reason")
        XCTAssertEqual(banners.first?.text, "SpaceO needs recovery")
        XCTAssertEqual(banners.first?.detail,
                       "Blocked after heavy memory swapping. Restart to update from 1.0.9.")
    }

    func testOutdatedAndPausedDaemonsGetTheirOwnBanners() {
        let outdated = ViewerWorkspaceBanner.banners(
            connectivity: .connected, daemon: daemon(version: "1.0.9"), daemonRestarted: false,
            viewerVersion: "1.1.0")
        XCTAssertEqual(outdated.map(\.kind), [.outdated])
        XCTAssertEqual(outdated.first?.text, "Restart to finish updating")
        XCTAssertEqual(outdated.first?.detail, "Running 1.0.9; this Viewer is 1.1.0.")

        let paused = ViewerWorkspaceBanner.banners(
            connectivity: .connected,
            daemon: daemon(health: DisplayHostHealthReport(
                state: .blocked, reasons: ["swap_activity"], temporaryRefusal: true)),
            daemonRestarted: false, viewerVersion: "1.1.0")
        XCTAssertEqual(paused.map(\.kind), [.paused])
        XCTAssertEqual(paused.first?.detail,
                       "Paused after heavy memory swapping. Resumes on its own.")
    }

    // MARK: - The field report

    /// Viewer 1.1.0 against a 1.0.9 daemon that had latched on swap activity. Remove Display
    /// was confirmed twice; the daemon refused both times and the Viewer showed nothing.
    @MainActor
    func testARefusedRemovalSurvivesTheNextSuccessfulPoll() async throws {
        let running = latched()
        let display = DisplayEntry(id: 6, bounds: CGRect(x: 0, y: 0, width: 1_920, height: 1_080),
                                   isSpaceO: true, isActive: true, name: "Stage")
        let model = ViewerModel(
            automaticRefresh: false,
            initialDisplays: [display], initialSelectedID: 6,
            initialPermissions: PermissionState(screenRecording: true, accessibility: true),
            daemonTransport: { [self] request in
                switch request.cmd {
                case "pool.remove":
                    return .failure(SpaceOError.stageCreationFailed(Self.latchReason))
                case "pool":
                    return self.pool(running)
                default:
                    return Response(ok: true)
                }
            },
            accessibilityAnnouncement: { _ in })
        // The first poll had not landed when the person asked, so the removal was sent.
        model.perform(.removeDisplay(6))
        try await waitUntil { model.actionFailure != nil }
        XCTAssertEqual(model.actionFailure?.title, "Couldn't remove Virtual Display 1")
        XCTAssertEqual(model.actionFailure?.subject, .removeDisplay(6))

        // Two seconds later the status poll succeeds. This is what erased the error.
        model.applyControlPlane(sessions: [], poolResponse: pool(running))
        model.applyControlPlane(sessions: [], poolResponse: pool(running))
        let failure = try XCTUnwrap(model.actionFailure, "a successful poll is not a resolution")
        XCTAssertTrue(failure.detail.contains("swap_activity"), failure.detail)

        let condition = model.daemonCondition
        XCTAssertEqual(failure.remedy(for: condition), .recover)
        XCTAssertTrue(failure.message(for: condition).contains("update from 1.0.9"))
        XCTAssertEqual(model.workspaceBanners.map(\.kind), [.blocked])
        XCTAssertTrue(model.healthAlerts.contains { $0.id == "display-safety"
            && $0.action == .recoverDaemon })

        // Once the display is really gone there is nothing left to report.
        model.applyControlPlane(sessions: [], poolResponse: pool(running, displays: []))
        XCTAssertNil(model.actionFailure)
    }

    @MainActor
    func testRemovalAgainstAStoppedDaemonOffersRecoveryInsteadOfAskingToConfirm() {
        let model = ViewerModel(automaticRefresh: false, accessibilityAnnouncement: { _ in })
        model.recoveryEnvironment = RecordingEnvironment().environment
        model.applyControlPlane(sessions: [], poolResponse: pool(latched()))
        model.request(.removeDisplay(6))
        XCTAssertNil(model.pendingConfirmation,
                     "confirming an action the daemon already refuses ends in an error")
        XCTAssertTrue(model.recoveryPresented)
        XCTAssertEqual(model.activeSheet, .recovery)
        model.dismissSheet(.recovery)
        XCTAssertFalse(model.recoveryPresented)
    }

    @MainActor
    func testRemovalStillAsksFirstWhenTheDaemonIsHealthyOrOnlyPaused() {
        let model = ViewerModel(automaticRefresh: false, accessibilityAnnouncement: { _ in })
        model.applyControlPlane(sessions: [], poolResponse: pool(daemon()))
        model.request(.removeDisplay(6))
        XCTAssertEqual(model.pendingConfirmation, .removeDisplay(6))
        model.cancelPendingAction()

        let paused = daemon(health: DisplayHostHealthReport(
            state: .blocked, reasons: ["swap_activity"], temporaryRefusal: true))
        model.applyControlPlane(sessions: [], poolResponse: pool(paused))
        model.request(.removeDisplay(6))
        XCTAssertEqual(model.pendingConfirmation, .removeDisplay(6))
        XCTAssertFalse(model.recoveryPresented)
    }

    @MainActor
    func testAPausedRefusalCanBeRetriedAndDismissed() {
        let model = ViewerModel(automaticRefresh: false, accessibilityAnnouncement: { _ in })
        let paused = daemon(health: DisplayHostHealthReport(
            state: .blocked, reasons: ["swap_activity"], temporaryRefusal: true))
        model.applyControlPlane(sessions: [], poolResponse: pool(paused))
        model.recordControlPlaneActionFailure(
            "Couldn't remove Virtual Display 1",
            error: SpaceOError.stageCreationFailed("host health refused: swap_activity"),
            subject: .removeDisplay(6))
        let failure = model.actionFailure
        XCTAssertEqual(failure?.remedy(for: model.daemonCondition), .retry)
        XCTAssertTrue(failure?.message(for: model.daemonCondition)
            .contains("Resumes on its own") == true)

        model.retryActionFailure()
        XCTAssertNil(model.actionFailure)
        XCTAssertEqual(model.pendingConfirmation, .removeDisplay(6), "a retry still asks first")

        model.recordControlPlaneActionFailure(
            "Pause All failed", error: SpaceOError.badRequest("lease expired"))
        XCTAssertEqual(model.actionFailure?.remedy(for: model.daemonCondition), ViewerActionFailure.Remedy.none)
        XCTAssertEqual(model.actionFailure?.message(for: model.daemonCondition), "lease expired",
                       "an unrelated refusal keeps the daemon's own words")
        model.dismissActionFailure()
        XCTAssertNil(model.actionFailure)
    }

    @MainActor
    func testASessionRefusalClearsWhenTheSessionIsGone() {
        let model = ViewerModel(automaticRefresh: false, accessibilityAnnouncement: { _ in })
        model.recordControlPlaneActionFailure(
            "Session cleanup failed", error: SpaceOError.badRequest("busy"), sessionID: "gone")
        XCTAssertEqual(model.actionFailure?.subject, .session("gone"))
        model.applyControlPlane(sessions: [], poolResponse: pool(daemon()))
        XCTAssertNil(model.actionFailure)
    }

    // MARK: - Recovery steps

    /// Records every effect a recovery asks for and answers from a script.
    private final class RecordingEnvironment: @unchecked Sendable {
        private let lock = NSLock()
        private var recorded: [String] = []
        var helperResults: [String: ViewerHelperResult] = [:]
        var health = DisplayHostHealthReport(state: .ready, reasons: [])
        var identity: ProcessIdentity? = ProcessIdentity(pid: 50_269, startedAtMicroseconds: 1)
        /// How many liveness checks report alive before the process is gone. `Int.max` never
        /// exits on SIGTERM; it exits once SIGKILL is recorded.
        var aliveChecksBeforeExit = 0
        var exitsOnlyOnKill = false
        var displaysOnline = [1, 1, 0]
        var statusAfter: DaemonRuntimeInfo?
        /// What the daemon answers once the journal has been read, when that differs.
        var statusAfterJournalRead: DaemonRuntimeInfo?
        /// What the journal file holds; the last entry repeats.
        var journal = [DisplaySafetyStatus(state: .ready)]
        private var journalReads = 0

        var calls: [String] { lock.withLock { recorded } }
        private func record(_ call: String) { lock.withLock { recorded.append(call) } }

        var environment: ViewerRecoveryEnvironment {
            ViewerRecoveryEnvironment(
                runHelper: { [self] arguments in
                    let key = arguments.prefix(2).joined(separator: " ")
                    record("helper " + arguments.joined(separator: " "))
                    return helperResults[key] ?? ViewerHelperResult(exitStatus: 0, output: "")
                },
                sampleHostHealth: { [self] in record("sample"); return health },
                daemonProcess: { [self] _, _ in identity },
                isAlive: { [self] _ in
                    lock.withLock {
                        if exitsOnlyOnKill { return !recorded.contains("signal 9") }
                        if aliveChecksBeforeExit > 0 {
                            aliveChecksBeforeExit -= 1
                            return true
                        }
                        return false
                    }
                },
                signal: { [self] _, signal in record("signal \(signal)"); return true },
                spaceODisplaysOnline: { [self] in
                    lock.withLock { displaysOnline.isEmpty ? 0 : displaysOnline.removeFirst() }
                },
                daemonStatus: { [self] in
                    lock.withLock { journalReads > 0 ? statusAfterJournalRead ?? statusAfter
                        : statusAfter }
                },
                journalSafety: { [self] in
                    lock.withLock {
                        recorded.append("journal")
                        journalReads += 1
                        return journal.count > 1 ? journal.removeFirst() : journal[0]
                    }
                },
                sleep: { _ in })
        }
    }

    private func run(_ recorder: RecordingEnvironment) -> (ViewerDaemonRecovery, () -> [String]) {
        let lines = LockedLines()
        let recovery = ViewerDaemonRecovery(environment: recorder.environment) { lines.append($0) }
        return (recovery, { lines.values })
    }

    private final class LockedLines: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [String] = []
        func append(_ line: String) { lock.withLock { stored.append(line) } }
        var values: [String] { lock.withLock { stored } }
    }

    func testAnOutdatedHealthyDaemonIsRestartedWithoutEndingAnything() {
        let recorder = RecordingEnvironment()
        recorder.statusAfter = daemon()
        let (recovery, _) = run(recorder)
        let outcome = recovery.restart(condition(daemon(version: "1.0.9"), sessions: 2))
        XCTAssertEqual(outcome,
                       .recovered("SpaceO 1.1.0 is running."))
        XCTAssertEqual(recorder.calls,
                       ["helper daemon restart --operator --json --timeout 900", "journal"],
                       "a drain waits for the running sessions; nothing is stopped or signalled")
    }

    func testAStoppedDaemonThatRefusesToStopIsLeftRunning() {
        let recorder = RecordingEnvironment()
        recorder.helperResults["daemon stop"] = ViewerHelperResult(
            exitStatus: 1,
            output: #"{"ok":false,"error":"teardown incomplete: display 6 was not retired"}"#)
        let (recovery, _) = run(recorder)
        let outcome = recovery.restart(condition(latched()))
        XCTAssertEqual(outcome, .refused(
            "SpaceO wouldn't stop: teardown incomplete: display 6 was not retired",
            canEndProcess: true))
        XCTAssertEqual(recorder.calls, ["helper daemon stop --operator --json"],
                       "a refusal never escalates by itself: no signal, no clear, no start")
    }

    func testEndingTheProcessIsNotOfferedWhenThereIsNoDisplayToStrand() {
        let recorder = RecordingEnvironment()
        recorder.helperResults["daemon stop"] = ViewerHelperResult(
            exitStatus: 1, output: "error: detached recovery records are inside their grace")
        let (recovery, _) = run(recorder)
        let outcome = recovery.restart(condition(latched(), displays: 0))
        XCTAssertEqual(outcome, .refused(
            "SpaceO wouldn't stop: detached recovery records are inside their grace",
            canEndProcess: false))
    }

    func testAStoppedDaemonWithNoDisplayIsStoppedClearedAndStarted() {
        let recorder = RecordingEnvironment()
        recorder.statusAfter = daemon()
        let (recovery, lines) = run(recorder)
        let outcome = recovery.restart(condition(latched(version: "1.1.0"), displays: 0))
        XCTAssertTrue(outcome.isSuccess)
        XCTAssertEqual(recorder.calls, [
            "helper daemon stop --operator --json",
            "helper safety clear-host-health --operator --json",
            "helper daemon restart --operator --json",
            "journal",
        ])
        XCTAssertEqual(lines().last, "Starting SpaceO…")
    }

    func testEndingTheProcessTriesTerminateBeforeKillThenRecovers() {
        let recorder = RecordingEnvironment()
        recorder.exitsOnlyOnKill = true
        recorder.statusAfter = daemon()
        let (recovery, _) = run(recorder)
        let outcome = recovery.endProcess(condition(latched()))
        XCTAssertTrue(outcome.isSuccess, outcome.message)
        XCTAssertEqual(recorder.calls, [
            "sample",
            "signal 15",
            "signal 9",
            "helper safety clear-host-health --operator --json",
            "helper daemon restart --operator --json",
            "journal",
        ])
    }

    func testEndingTheProcessStopsAtTerminateWhenThatIsEnough() {
        let recorder = RecordingEnvironment()
        recorder.aliveChecksBeforeExit = 2
        recorder.statusAfter = daemon()
        let (recovery, _) = run(recorder)
        XCTAssertTrue(recovery.endProcess(condition(latched())).isSuccess)
        XCTAssertFalse(recorder.calls.contains("signal 9"))
        XCTAssertTrue(recorder.calls.contains("signal 15"))
    }

    func testNothingIsEndedWhileThisMacHasNotSettled() {
        let recorder = RecordingEnvironment()
        recorder.health = DisplayHostHealthReport(state: .blocked, reasons: ["memory_pressure"])
        let (recovery, _) = run(recorder)
        let outcome = recovery.endProcess(condition(latched()))
        XCTAssertEqual(outcome, .failed(
            "This Mac is busy (memory_pressure). Nothing was ended."))
        XCTAssertEqual(recorder.calls, ["sample"], "no signal was sent")
    }

    func testNothingIsEndedWhenTheProcessCannotBeIdentifiedExactly() {
        let recorder = RecordingEnvironment()
        recorder.identity = nil
        let (recovery, _) = run(recorder)
        guard case .failed = recovery.endProcess(condition(latched())) else {
            return XCTFail("an unidentified process must not be signalled")
        }
        XCTAssertEqual(recorder.calls, [])
    }

    func testAProcessThatSurvivesKillIsReportedAndNothingElseChanges() {
        let recorder = RecordingEnvironment()
        recorder.aliveChecksBeforeExit = .max
        let (recovery, _) = run(recorder)
        guard case let .failed(message) = recovery.endProcess(condition(latched())) else {
            return XCTFail("expected a failure")
        }
        XCTAssertTrue(message.contains("didn't exit"), message)
        XCTAssertEqual(recorder.calls, ["sample", "signal 15", "signal 9"])
    }

    func testASupervisedDaemonIsNotRacedForItsJournal() {
        let recorder = RecordingEnvironment()
        recorder.statusAfter = latched(version: "1.1.0")
        let (recovery, _) = run(recorder)
        var supervised = condition(latched())
        supervised.supervisedByLaunchd = true
        let outcome = recovery.endProcess(supervised)
        guard case let .stillBlocked(message) = outcome else {
            return XCTFail("expected the latch to remain: \(outcome)")
        }
        XCTAssertTrue(message.contains("launchd restarted SpaceO"), message)
        XCTAssertFalse(recorder.calls.contains { $0.contains("clear-host-health") })
    }

    func testARefusedClearIsReportedWithTheHelpersReason() {
        let recorder = RecordingEnvironment()
        recorder.helperResults["safety clear-host-health"] = ViewerHelperResult(
            exitStatus: 1, output: #"{"ok":false,"error":"host health refused: memory_pressure"}"#)
        recorder.statusAfter = latched(version: "1.1.0")
        let (recovery, _) = run(recorder)
        let outcome = recovery.restart(condition(latched(version: "1.1.0"), displays: 0))
        guard case let .stillBlocked(message) = outcome else {
            return XCTFail("expected still blocked: \(outcome)")
        }
        XCTAssertTrue(message.contains("Couldn't clear it: host health refused: "
            + "memory_pressure"), message)
    }

    func testAFaultTheViewerCannotClearIsNotCleared() {
        let recorder = RecordingEnvironment()
        let other = daemon(safety: DisplaySafetyStatus(
            state: .blocked, reason: "display safety circuit is open: teardown not verified"))
        recorder.statusAfter = other
        let (recovery, _) = run(recorder)
        let outcome = recovery.restart(condition(other, displays: 0))
        guard case .stillBlocked = outcome else { return XCTFail("expected still blocked") }
        XCTAssertFalse(recorder.calls.contains { $0.contains("clear-host-health") })
    }

    func testAFreshDaemonsSilenceDoesNotHideALatchLaunchdLeftOnDisk() {
        let recorder = RecordingEnvironment()
        recorder.statusAfter = daemon(supervised: true)
        recorder.journal = [DisplaySafetyStatus(state: .blocked, reason: Self.latchReason)]
        let (recovery, _) = run(recorder)
        var supervised = condition(latched(version: "1.1.0"))
        supervised.supervisedByLaunchd = true
        let outcome = recovery.endProcess(supervised)
        XCTAssertEqual(outcome, .stillBlocked(
            "SpaceO 1.1.0 still blocks display changes (Heavy memory swapping). "
                + "Couldn't clear it: launchd restarted SpaceO first"))
    }

    func testAFreshDaemonsSilenceDoesNotHideAClearThatWasRefused() {
        let recorder = RecordingEnvironment()
        recorder.helperResults["safety clear-host-health"] = ViewerHelperResult(
            exitStatus: 1, output: #"{"ok":false,"error":"host health refused: memory_pressure"}"#)
        recorder.statusAfter = daemon()
        recorder.journal = [DisplaySafetyStatus(state: .blocked, reason: Self.latchReason)]
        let (recovery, _) = run(recorder)
        let outcome = recovery.restart(condition(latched(version: "1.1.0"), displays: 0))
        guard case let .stillBlocked(message) = outcome else {
            return XCTFail("the journal is still latched: \(outcome)")
        }
        XCTAssertTrue(message.contains("Couldn't clear it: host health refused: "
            + "memory_pressure"), message)
    }

    func testAFreshDaemonsSilenceDoesNotHideAFaultTheViewerCannotClear() {
        let recorder = RecordingEnvironment()
        recorder.statusAfter = daemon()
        recorder.journal = [DisplaySafetyStatus(
            state: .blocked, reason: "display safety circuit is open: teardown not verified")]
        let (recovery, _) = run(recorder)
        let stuck = daemon(safety: DisplaySafetyStatus(
            state: .blocked, reason: "display safety circuit is open: teardown not verified"))
        let outcome = recovery.restart(condition(stuck, displays: 0))
        XCTAssertEqual(outcome, .stillBlocked(
            "SpaceO 1.1.0 still blocks display changes (teardown not verified)."))
        XCTAssertFalse(recorder.calls.contains { $0.contains("clear-host-health") })
    }

    func testAJournalThatCannotBeReadAfterABlockIsNotCalledRecovered() {
        let recorder = RecordingEnvironment()
        recorder.statusAfter = daemon()
        recorder.journal = [DisplaySafetyStatus(state: .unknown, reason: "cannot open")]
        let (recovery, _) = run(recorder)
        let outcome = recovery.restart(condition(latched(version: "1.1.0"), displays: 0))
        XCTAssertEqual(outcome, .stillBlocked(
            "SpaceO 1.1.0 is running, but the block wasn't confirmed cleared."))
        XCTAssertEqual(recorder.calls.filter { $0 == "journal" }.count,
                       ViewerDaemonRecovery.journalReadAttempts, "asked again, a bounded number of times")
    }

    func testAJournalReadThatSettlesIsBelieved() {
        let recorder = RecordingEnvironment()
        recorder.statusAfter = daemon()
        recorder.journal = [DisplaySafetyStatus(state: .unknown), DisplaySafetyStatus(state: .ready)]
        let (recovery, _) = run(recorder)
        let outcome = recovery.restart(condition(latched(version: "1.1.0"), displays: 0))
        XCTAssertEqual(outcome, .recovered("SpaceO 1.1.0 is running."))
    }

    func testAnUnreadableJournalDoesNotFailAnUpdateThatWasNeverBlocked() {
        let recorder = RecordingEnvironment()
        recorder.statusAfter = daemon()
        recorder.journal = [DisplaySafetyStatus(state: .unknown)]
        let (recovery, _) = run(recorder)
        let outcome = recovery.restart(condition(daemon(version: "1.0.9"), displays: 0))
        XCTAssertEqual(outcome, .recovered("SpaceO 1.1.0 is running."))
        XCTAssertEqual(recorder.calls.filter { $0 == "journal" }.count, 1)
    }

    func testADaemonThatHasReadTheJournalSpeaksForIt() {
        // The new daemon is already creating a display: the pending marker is its own work.
        let recorder = RecordingEnvironment()
        recorder.statusAfter = daemon()
        recorder.statusAfterJournalRead = daemon(safety: DisplaySafetyStatus(state: .ready))
        recorder.journal = [DisplaySafetyStatus(
            state: .blocked, reason: "a display mutation or live case is pending or was interrupted")]
        let (recovery, _) = run(recorder)
        let outcome = recovery.restart(condition(daemon(version: "1.0.9"), sessions: 1))
        XCTAssertEqual(outcome, .recovered("SpaceO 1.1.0 is running."))

        let reporting = RecordingEnvironment()
        reporting.statusAfter = daemon(safety: DisplaySafetyStatus(state: .ready))
        reporting.journal = [DisplaySafetyStatus(state: .blocked, reason: "pending")]
        let (second, _) = run(reporting)
        XCTAssertTrue(second.restart(condition(daemon(version: "1.0.9"))).isSuccess)
        XCTAssertFalse(reporting.calls.contains("journal"), "its own report needs no file read")
    }

    func testAnUpdateThatCameBackAsAnotherVersionIsNotCalledDone() {
        let recorder = RecordingEnvironment()
        recorder.statusAfter = daemon(version: "1.0.9", supervised: true)
        let (recovery, _) = run(recorder)
        var supervised = condition(daemon(version: "1.0.9", supervised: true))
        supervised.supervisedByLaunchd = true
        XCTAssertEqual(recovery.restart(supervised), .failed(
            "SpaceO restarted as 1.0.9, not 1.1.0. Update the spaceo that launchd starts."))

        let detached = RecordingEnvironment()
        detached.statusAfter = daemon(version: "1.0.10")
        let (second, _) = run(detached)
        XCTAssertEqual(second.restart(condition(daemon(version: "1.0.9"))), .failed(
            "SpaceO restarted as 1.0.10, not 1.1.0."))
    }

    // MARK: - Policy and words

    func testEndingTheProcessNeedsARefusalAnIdentityAndASettledMac() {
        let stuck = condition(latched())
        XCTAssertEqual(ViewerEndProcessPolicy.blockers(
            condition: stuck, hostHealth: .settled, refusedToStop: true), [])
        XCTAssertEqual(ViewerEndProcessPolicy.blockers(
            condition: stuck, hostHealth: .settled, refusedToStop: false).count, 1)
        XCTAssertEqual(ViewerEndProcessPolicy.blockers(
            condition: stuck, hostHealth: .sampling, refusedToStop: true).count, 1)
        XCTAssertEqual(ViewerEndProcessPolicy.blockers(
            condition: stuck, hostHealth: .unknown, refusedToStop: true).count, 1)
        let unsettled = ViewerEndProcessPolicy.blockers(
            condition: stuck, hostHealth: .unsettled("memory_pressure"), refusedToStop: true)
        XCTAssertEqual(unsettled.count, 1)
        XCTAssertTrue(unsettled[0].contains("memory_pressure"))
        var anonymous = stuck
        anonymous.pid = nil
        XCTAssertEqual(ViewerEndProcessPolicy.blockers(
            condition: anonymous, hostHealth: .settled, refusedToStop: true).count, 1)
    }

    func testTheConfirmationSaysWhatHappensToDisplaysAndSessions() {
        let idle = ViewerEndProcessPolicy.confirmationMessage(condition: condition(latched()))
        XCTAssertTrue(idle.contains("its virtual display"), idle)
        XCTAssertFalse(idle.contains("desktop"), idle)
        let busy = ViewerEndProcessPolicy.confirmationMessage(
            condition: condition(latched(), sessions: 2, displays: 2))
        XCTAssertTrue(busy.contains("its 2 virtual displays"), busy)
        XCTAssertTrue(busy.contains("Windows from 2 sessions"), busy)
        XCTAssertTrue(busy.contains("move to your desktop"), busy)
    }

    func testARefusalToStopIsRememberedUntilSpaceOIsBack() {
        let stuck = UUID()
        var state = ViewerRecoveryState()
        XCTAssertFalse(state.canEndProcess(daemon: stuck))
        state.finish(.refused("no", canEndProcess: false), daemon: stuck)
        XCTAssertFalse(state.canEndProcess(daemon: stuck),
                       "nothing is stranded, so there is nothing to end")
        state.finish(.refused("no", canEndProcess: true), daemon: stuck)
        XCTAssertTrue(state.canEndProcess(daemon: stuck))
        state.finish(.failed("this Mac has not settled"), daemon: stuck)
        XCTAssertTrue(state.canEndProcess(daemon: stuck),
                      "an attempt that ended nothing keeps the offer")
        state.phase = .running
        XCTAssertFalse(state.canEndProcess(daemon: stuck))
        state.finish(.stillBlocked("back, still stopped"), daemon: stuck)
        XCTAssertFalse(state.canEndProcess(daemon: stuck), "a new daemon has not refused anything")
        state.finish(.refused("no", canEndProcess: true), daemon: stuck)
        state.finish(.recovered("ok"), daemon: stuck)
        XCTAssertFalse(state.canEndProcess(daemon: stuck))
    }

    func testARefusalBelongsToTheDaemonThatRefused() {
        let stuck = UUID()
        var state = ViewerRecoveryState()
        state.finish(.refused("no", canEndProcess: true), daemon: stuck)
        XCTAssertFalse(state.canEndProcess(daemon: UUID()),
                       "a daemon that replaced it has refused nothing")
        XCTAssertFalse(state.canEndProcess(daemon: nil), "no daemon answers")
        XCTAssertTrue(state.canEndProcess(daemon: stuck))

        var unidentified = ViewerRecoveryState()
        unidentified.finish(.refused("no", canEndProcess: true), daemon: nil)
        XCTAssertFalse(unidentified.canEndProcess(daemon: nil),
                       "a refusal from a daemon nobody identified offers nothing")
    }

    func testThePlanIsSaidBeforeItRuns() {
        XCTAssertEqual(condition(daemon(version: "1.0.9")).plan, .restartWhenIdle)
        XCTAssertEqual(condition(daemon(version: "1.0.9")).planSummary, "Restarts into 1.1.0.")
        XCTAssertEqual(condition(daemon(version: "1.0.9"), sessions: 1).planSummary,
                       "Restarts into 1.1.0 once 1 session finishes.")
        XCTAssertEqual(condition(latched()).plan, .replaceBlockedDaemon)
        XCTAssertEqual(condition(latched(), sessions: 3).planSummary,
                       "Ends 3 sessions, then restarts into 1.1.0.")
        XCTAssertEqual(condition(latched()).safety.shortReason, "Heavy memory swapping")
        XCTAssertEqual(
            ViewerDisplaySafety.concise(
                "could not create the agent display: display safety circuit is open: host "
                    + "health: swap_activity; stop live work and inspect docs/DISPLAY_SAFETY.md "
                    + "before recovery"),
            "host health: swap_activity",
            "the stop refusal seen on the December 18 daemon, without its wrapper")
        XCTAssertEqual(ViewerDisplaySafety.concise("teardown incomplete; retry"),
                       "teardown incomplete; retry", "other refusals are shown whole")
        XCTAssertFalse(condition(daemon()).needsRecovery)
    }

    func testHelperOutputIsSummarisedFromItsLastJSONLine() {
        let json = ViewerHelperResult(exitStatus: 1, output: """
          stopping the daemon
        {"ok":false,"error":"first"}
        {"ok":false,"error":"the daemon refused","errorCode":"daemon_restart_incomplete"}

        """)
        XCTAssertEqual(json.summary, "the daemon refused")
        XCTAssertEqual(ViewerHelperResult(exitStatus: 1, output: "error: no daemon\n").summary,
                       "no daemon")
        XCTAssertEqual(ViewerHelperResult(exitStatus: 0, output: "").summary, "")
        let long = ViewerHelperResult(
            exitStatus: 1, output: String(repeating: "y", count: 5_000))
        XCTAssertEqual(long.summary.count, ViewerActionFailure.maximumDetailLength)
    }

    func testAHelperRunKeepsItsStatusAndOutputAndIsBounded() {
        let shell = URL(fileURLWithPath: "/bin/sh")
        let refused = ViewerRecoveryEnvironment.run(
            shell, arguments: ["-c", #"echo progress >&2; echo '{"ok":false,"error":"refused"}'; exit 3"#],
            allowance: 10)
        XCTAssertEqual(refused.exitStatus, 3)
        XCTAssertEqual(refused.summary, "refused")
        XCTAssertTrue(refused.output.contains("progress"), "stderr is kept with stdout")

        // A child that outlives the helper must not hold the read open.
        let detached = ViewerRecoveryEnvironment.run(
            shell, arguments: ["-c", "(sleep 3 &) ; echo started"], allowance: 10)
        XCTAssertEqual(detached, ViewerHelperResult(exitStatus: 0, output: "started\n"))

        let stuck = ViewerRecoveryEnvironment.run(
            shell, arguments: ["-c", "sleep 30"], allowance: 0.2)
        XCTAssertEqual(stuck.exitStatus, 124)
        XCTAssertFalse(stuck.succeeded)

        let missing = ViewerRecoveryEnvironment.run(
            URL(fileURLWithPath: "/nonexistent/spaceo"), arguments: [], allowance: 1)
        XCTAssertEqual(missing.exitStatus, 126)
    }

    // MARK: - Model

    @MainActor
    func testEndingTheProcessIsRefusedUntilEveryBlockerHasCleared() {
        let recorder = RecordingEnvironment()
        let model = ViewerModel(automaticRefresh: false, accessibilityAnnouncement: { _ in })
        model.recoveryEnvironment = recorder.environment
        model.applyControlPlane(sessions: [], poolResponse: pool(latched()))

        model.recovery.hostHealth = .settled
        model.endDaemonProcess()
        XCTAssertFalse(model.recovery.isRunning, "the daemon has not refused to stop yet")

        model.recovery.finish(.refused("would not stop", canEndProcess: true),
                              daemon: model.daemonCondition.instanceID)
        model.recovery.hostHealth = .unsettled("memory_pressure")
        XCTAssertFalse(model.endProcessBlockers.isEmpty)
        model.endDaemonProcess()
        XCTAssertFalse(model.recovery.isRunning)
        XCTAssertEqual(recorder.calls, [], "nothing ran")
    }

    @MainActor
    func testADaemonThatReplacedTheOneThatRefusedIsNeverEnded() {
        let recorder = RecordingEnvironment()
        let model = ViewerModel(automaticRefresh: false, accessibilityAnnouncement: { _ in })
        model.recoveryEnvironment = recorder.environment
        let stuck = UUID()
        model.applyControlPlane(sessions: [], poolResponse: pool(latched(instance: stuck)))
        model.recovery.finish(.refused("would not stop", canEndProcess: true),
                              daemon: model.daemonCondition.instanceID)
        model.recovery.hostHealth = .settled
        XCTAssertEqual(model.endProcessBlockers, [], "the daemon that refused may be ended")

        // Another client restarts SpaceO while the sheet is open; the new one is latched too.
        model.applyControlPlane(sessions: [], poolResponse: pool(latched(instance: UUID())))
        XCTAssertFalse(model.recovery.canEndProcess(daemon: model.daemonCondition.instanceID))
        XCTAssertFalse(model.endProcessBlockers.isEmpty)
        model.endDaemonProcess()
        XCTAssertFalse(model.recovery.isRunning)
        XCTAssertEqual(recorder.calls, [], "the replacement was not sampled, signalled or stopped")
    }

    @MainActor
    func testAConfirmedRecoveryRunsOffTheMainActorAndReportsItsOutcome() async throws {
        let recorder = RecordingEnvironment()
        let replacement = daemon(version: SpaceOVersion.current)
        recorder.statusAfter = replacement
        let instance = UUID()
        let model = ViewerModel(
            automaticRefresh: false,
            daemonTransport: { [self] request in
                request.cmd == "pool" ? self.pool(replacement, displays: []) : Response(ok: true)
            },
            accessibilityAnnouncement: { _ in })
        model.recoveryEnvironment = recorder.environment
        model.applyControlPlane(
            sessions: [], poolResponse: pool(daemon(version: "1.0.9", instance: instance)))
        model.presentRecovery()
        model.runRecovery()
        XCTAssertTrue(model.recovery.isRunning)
        model.runRecovery()
        try await waitUntil { model.recovery.outcome != nil }
        XCTAssertEqual(model.recovery.outcome?.isSuccess, true)
        XCTAssertEqual(recorder.calls.filter { $0.hasPrefix("helper") }.count, 1,
                       "a second press while running starts nothing")
        try await waitUntil { model.infrastructure.daemon?.version == SpaceOVersion.current }
        XCTAssertFalse(model.workspaceBanners.contains { $0.kind == .restarted },
                       "a restart the person asked for is not announced as a surprise")
        XCTAssertTrue(model.recoveryPresented, "the sheet stays to show the result")
    }

    @MainActor
    private func waitUntil(
        timeout: TimeInterval = 5, _ condition: @MainActor () -> Bool
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else { return XCTFail("condition not reached in time") }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }
}
