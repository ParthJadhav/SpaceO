import XCTest
@testable import SpaceOKit
@testable import SpaceOViewer

/// The Viewer never shows a daemon or transport error as written: those are for a terminal.
final class ViewerErrorTextTests: XCTestCase {
    func testAMissingDaemonIsOneLineWithoutTheSocketOrACommand() {
        let error = Transport.TransportError.notRunning("/var/folders/xx/T/spaceo-501.sock")
        XCTAssertTrue(error.localizedDescription.contains("spaceo daemon"),
                      "the terminal wording still names the command")
        XCTAssertEqual(ViewerErrorText.brief(error), "SpaceO isn't running.")
        XCTAssertEqual(ViewerErrorText.brief(error.localizedDescription), "SpaceO isn't running.",
                       "the same words when the error arrives as text")
        XCTAssertNil(ViewerErrorText.connection(error),
                     "under a title that already says it, the line is dropped")
    }

    func testTransportFailuresHaveTheirOwnWords() {
        typealias Failure = Transport.TransportError
        XCTAssertEqual(ViewerErrorText.brief(Failure.socketFailed("connect: errno 13")),
                       "Couldn't reach SpaceO.")
        XCTAssertEqual(ViewerErrorText.connection(Failure.socketFailed("x")),
                       "Couldn't reach SpaceO.")
        XCTAssertEqual(ViewerErrorText.brief(Failure.busy("64 in flight")),
                       "SpaceO is busy. Try again.")
        XCTAssertEqual(ViewerErrorText.brief(Failure.malformed("no newline")),
                       "SpaceO sent an unreadable reply.")
        XCTAssertEqual(ViewerErrorText.brief(Failure.alreadyRunning("/tmp/s.sock")),
                       "SpaceO is already running.")
    }

    func testAgentAndTerminalAdviceIsDropped() {
        XCTAssertEqual(ViewerErrorText.brief(SpaceOError.accessibilityDenied),
                       "Accessibility access is needed.")
        XCTAssertEqual(ViewerErrorText.brief(SpaceOError.screenRecordingDenied),
                       "Screen Recording access is needed.")
        XCTAssertEqual(ViewerErrorText.brief(SpaceOError.daemonDraining),
                       "SpaceO is restarting. Try again shortly.")
        XCTAssertEqual(ViewerErrorText.brief(SpaceOError.daemonStopping),
                       "SpaceO is shutting down.")
        XCTAssertEqual(ViewerErrorText.brief(SpaceOError.commandQueueExpired),
                       "SpaceO didn't answer in time.")
        XCTAssertEqual(ViewerErrorText.brief(SpaceOError.unavailable(capability: "CGVirtualDisplay")),
                       "Not available on this Mac.")
        XCTAssertEqual(
            ViewerErrorText.brief(SpaceOError.elementNotPressable(role: "AXGroup", actions: [])),
            "That element is not pressable: AXGroup exposes no press action (available: none).")
    }

    func testAnUnknownReasonKeepsItsFirstSentence() {
        XCTAssertEqual(ViewerErrorText.brief("lease expired"), "Lease expired.")
        XCTAssertEqual(ViewerErrorText.brief(SpaceOError.launchFailed("no application named 'Foo'")),
                       "Launch failed: no application named 'Foo'.")
        XCTAssertEqual(
            ViewerErrorText.brief("session busy; retry in 3 s. Then read the screen again."),
            "Session busy.")
        XCTAssertEqual(ViewerErrorText.brief("first line\n  second line of advice"), "First line.")
        XCTAssertEqual(ViewerErrorText.brief("Is it running?"), "Is it running?")
    }

    func testAClauseFollowsTheViewersOwnWords() {
        XCTAssertEqual(
            ViewerErrorText.clause("teardown incomplete: display 6 was not retired"),
            "teardown incomplete: display 6 was not retired",
            "a daemon stop that could not retire a display is not a session cleanup")
        XCTAssertEqual(ViewerErrorText.clause("host health refused: memory_pressure.\n  advice"),
                       "host health refused: memory_pressure")
        XCTAssertEqual(ViewerErrorText.clause(""), "")
        XCTAssertLessThanOrEqual(
            ViewerErrorText.clause(String(repeating: "word ", count: 200)).count,
            ViewerErrorText.maximumLength)
    }

    func testALongReasonIsCut() {
        let long = "the application " + String(repeating: "really ", count: 40) + "refused"
        let brief = ViewerErrorText.brief(long)
        XCTAssertEqual(brief.count, ViewerErrorText.maximumLength)
        XCTAssertTrue(brief.hasSuffix("…"))
        XCTAssertFalse(brief.hasSuffix(" …"))
    }

    func testAMissingReasonSaysSo() {
        XCTAssertEqual(ViewerErrorText.brief("pool.remove failed"), "SpaceO gave no reason.")
        XCTAssertEqual(ViewerErrorText.brief("session.control failed"), "SpaceO gave no reason.")
        XCTAssertEqual(ViewerErrorText.brief(""), "SpaceO gave no reason.")
        XCTAssertEqual(ViewerErrorText.brief("the launch failed"), "The launch failed.",
                       "only a bare command name is a placeholder")
    }

    func testADisplaySafetyRefusalLosesItsWrapper() {
        let refusal = "display lifecycle circuit is open: teardown not verified; "
            + "see docs/DISPLAY_SAFETY.md"
        XCTAssertEqual(ViewerErrorText.brief(refusal), "Teardown not verified.")
    }

    func testAnIncompleteCleanupSaysWhatToDo() {
        let report = "teardown incomplete; SpaceO kept ownership so cleanup can be retried.\n"
            + "  Processes still alive: TextEdit pid 4242 (started 1)."
        XCTAssertEqual(ViewerErrorText.brief(report),
                       "Cleanup didn't finish. Close open dialogs, then retry.")
    }

    func testSeveralSessionsShareOneLine() {
        let lease = SpaceOError.badRequest("lease expired")
        XCTAssertEqual(ViewerErrorText.summary(of: []), "")
        XCTAssertEqual(ViewerErrorText.summary(of: [("alpha", lease)]), "alpha: Lease expired.")
        XCTAssertEqual(
            ViewerErrorText.summary(of: [("alpha", lease), ("beta", SpaceOError.daemonStopping)]),
            "2 sessions. alpha: Lease expired.")
    }

    func testALeftBehindSessionExplainsItselfInAFewWords() {
        for code in ["interrupted_mutation", "cleanup_only", "restart_grace_not_elapsed",
                     "imprecise_process_identity", "launched_process_survived",
                     "cleanup_complete"] {
            let text = ViewerErrorText.recoveryBlocker(code: code, message: "unused")
            XCTAssertLessThanOrEqual(text.count, 28, code)
            XCTAssertNotEqual(text, "Unused.", code)
        }
        XCTAssertEqual(
            ViewerErrorText.recoveryBlocker(code: "new_code", message: "a newer daemon's reason"),
            "A newer daemon's reason.")
    }

    @MainActor
    func testADisconnectedViewerShowsNoSocketPath() {
        let model = ViewerModel(automaticRefresh: false, accessibilityAnnouncement: { _ in })
        let start = Date()
        model.applyControlPlaneFailure(Transport.TransportError.notRunning("/tmp/x.sock"), now: start)
        model.applyControlPlaneFailure(
            Transport.TransportError.notRunning("/tmp/x.sock"), now: start.addingTimeInterval(6))
        XCTAssertEqual(model.connectivity, .disconnected)
        XCTAssertNil(model.daemonError)
        XCTAssertEqual(model.healthAlerts.first?.detail, "")
        XCTAssertFalse(model.events.contains { $0.detail.contains("sock") })

        model.applyControlPlaneFailure(
            Transport.TransportError.socketFailed("errno 13"), now: start.addingTimeInterval(7))
        XCTAssertEqual(model.daemonError, "Couldn't reach SpaceO.")
    }

    @MainActor
    func testARefusedActionIsShownInOneLine() {
        let model = ViewerModel(automaticRefresh: false, accessibilityAnnouncement: { _ in })
        model.recordControlPlaneActionFailure("Paste failed", error: SpaceOError.accessibilityDenied)
        XCTAssertEqual(model.actionFailure?.detail, "Accessibility access is needed.")
        XCTAssertTrue(model.actionFailure?.daemonText.contains("System Settings") == true,
                      "the daemon's own words stay one hover away")
        model.recordControlPlaneActionFailure(
            "Paste failed", reason: "Lease expired. The agent may be able to read the text.")
        XCTAssertEqual(model.actionFailure?.detail,
                       "Lease expired. The agent may be able to read the text.",
                       "a reason already in the Viewer's words is shown as written")
    }
}
