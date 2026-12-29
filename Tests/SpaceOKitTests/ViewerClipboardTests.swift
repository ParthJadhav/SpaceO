import AppKit
import CoreGraphics
import CoreMedia
import XCTest
@testable import SpaceOKit
@testable import SpaceOViewer

/// SPAO-160. Copy out of, drop into, and paste into an agent's session — each an explicit user
/// action, each brokered by the daemon. The general pasteboard is never touched here: the model's
/// pasteboard seams are recorders.
@MainActor
final class ViewerClipboardTests: XCTestCase {

    private final class RequestRecorder: @unchecked Sendable {
        private let lock = NSLock()
        private var storage: [Request] = []
        func append(_ request: Request) { lock.withLock { storage.append(request) } }
        var requests: [Request] { lock.withLock { storage } }
    }

    private final class PasteboardRecorder: @unchecked Sendable {
        private let lock = NSLock()
        private var writtenValues: [String] = []
        var readValue: String?
        func write(_ value: String) { lock.withLock { writtenValues.append(value) } }
        var written: [String] { lock.withLock { writtenValues } }
    }

    private func session(id: String = "agent", apps: [String] = [], width: Int = 100) throws -> SessionInfo {
        let appsJSON = apps.enumerated().map {
            "{\"pid\":\($0.offset + 100),\"name\":\"\($0.element)\",\"startedByUs\":true}"
        }.joined(separator: ",")
        let windows = apps.indices.map { index in
            let size = index == 0 ? 90 : 40
            return """
            {"windowID":\(41 + index),"pid":\(100 + index),"title":"Document",
             "x":0,"y":0,"width":\(size),"height":\(size),"onStage":true,"spaces":[]}
            """
        }.joined(separator: ",")
        let json = """
        {
          "id":"\(id)","displayID":7,"x":0,"y":0,"width":\(width),"height":100,
          "tileIndex":0,"tileCapacity":1,"exclusiveDisplay":true,
          "spaces":[],"hasOwnSpace":true,"apps":[\(appsJSON)],"windows":[\(windows)],
          "createdAt":"2026-07-30T00:00:00Z","teardownPending":false,"runtimeAttached":true
        }
        """
        return try Wire.decoder.decode(SessionInfo.self, from: Data(json.utf8))
    }

    /// Selecting a session restarts the stream, so these tests use an engine that comes up at
    /// once; Control needs a live stream and nothing here touches ScreenCaptureKit.
    private final class ImmediateStreamSession: ViewerDisplayStreamSession, @unchecked Sendable {
        func stop() async {}
        func updateCrop(_ sourceRect: CGRect?) async throws {}
    }

    private final class ImmediateStreamEngine: ViewerDisplayStreaming, @unchecked Sendable {
        func start(
            displayID: CGDirectDisplayID, pointSize: CGSize, sourceRect: CGRect?,
            onFrame: @escaping @Sendable (CMSampleBuffer) -> Void,
            onStopped: @escaping @Sendable (Error?) -> Void
        ) async throws -> any ViewerDisplayStreamSession {
            ImmediateStreamSession()
        }
    }

    private func makeModel(
        frontProvider: ViewerModel.FrontWindowProvider? = nil,
        focusedProvider: ViewerModel.FocusedWindowProvider? = nil,
        session: SessionInfo,
        recorder: RequestRecorder,
        pasteboard: PasteboardRecorder,
        validatesPaste: Bool = true,
        respond: @escaping @Sendable (Request) -> Response = { _ in .success() }
    ) -> ViewerModel {
        let display = DisplayEntry(id: 7, bounds: CGRect(x: 0, y: 0, width: 100, height: 100),
                                   isSpaceO: true, isActive: true, name: "Stage")
        let front = session.windows.first.map {
            SpaceOKit.WindowRef(windowID: $0.windowID, pid: $0.pid, title: $0.title,
                               frame: CGRect(x: 0, y: 0, width: $0.width, height: $0.height))
        }
        let model = ViewerModel(
            automaticRefresh: false,
            initialDisplays: [display], initialSelectedID: 7,
            initialPermissions: PermissionState(screenRecording: true, accessibility: true),
            initialSessions: [session],
            streamEngine: ImmediateStreamEngine(),
            daemonTransport: { request in
                recorder.append(request)
                // The poll that follows a mutation must keep the session in the inventory;
                // an empty list would deselect it and release Control.
                if request.cmd == "session.list" {
                    var response = Response(ok: true)
                    response.sessions = [session]
                    return response
                }
                var response = respond(request)
                if validatesPaste, request.cmd == "clipboard.get", response.ok {
                    response.validatedPasteWindow = request.window
                    response.validatedPastePID = request.pid
                }
                return response
            },
            accessibilityAnnouncement: { _ in },
            pasteboardWriter: { pasteboard.write($0) },
            pasteboardReader: { pasteboard.readValue },
            frontWindowProvider: frontProvider ?? { _ in front },
            focusedWindowProvider: focusedProvider,
            appNameProvider: { _ in nil })
        model.addFrameSink("fixture") { _ in }
        model.selectSession(session.id)
        return model
    }

    private func takeControl(_ model: ViewerModel) async throws {
        try await waitUntil { model.streamRunning }
        model.beginHumanControl()
        try await waitUntil { model.interactionEnabled }
        // Taking control also refreshes the inventory in the background. Let that land first, or a
        // late reply replaces the sessions a test applies and adds requests it did not make.
        try await waitUntil { model.connectivity == .connected }
    }

    // MARK: - Copy from Session

    func testCopyFromSessionReadsTheBrokerAndWritesThePasteboardOnce() async throws {
        let recorder = RequestRecorder()
        let pasteboard = PasteboardRecorder()
        let model = makeModel(session: try session(), recorder: recorder, pasteboard: pasteboard) {
            var response = Response(ok: true)
            if $0.cmd == "clipboard.get" { response.value = "error: ECONNREFUSED" }
            return response
        }

        model.copyFromSession()
        try await waitUntil { pasteboard.written == ["error: ECONNREFUSED"] }

        let get = try XCTUnwrap(recorder.requests.first { $0.cmd == "clipboard.get" })
        XCTAssertEqual(get.session, "agent")
        XCTAssertEqual(get.operatorScope, true)
        XCTAssertTrue(model.events.contains { $0.title == "Copied from session" })
    }

    func testCopyWithoutASelectionSendsNothingAndWritesNothing() async throws {
        let recorder = RequestRecorder()
        let pasteboard = PasteboardRecorder()
        let model = ViewerModel(
            automaticRefresh: false,
            daemonTransport: { request in recorder.append(request); return .success() },
            accessibilityAnnouncement: { _ in },
            pasteboardWriter: { pasteboard.write($0) },
            pasteboardReader: { pasteboard.readValue })
        model.copyFromSession()
        try await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertTrue(recorder.requests.isEmpty)
        XCTAssertTrue(pasteboard.written.isEmpty)
        XCTAssertTrue(model.note?.isWarning == true)
    }

    func testEmptySessionClipboardNeverWritesThePasteboard() async throws {
        let recorder = RequestRecorder()
        let pasteboard = PasteboardRecorder()
        let model = makeModel(session: try session(), recorder: recorder, pasteboard: pasteboard)
        model.copyFromSession()
        try await waitUntil { model.note?.text.contains("empty") == true }
        XCTAssertTrue(pasteboard.written.isEmpty)
    }

    // MARK: - Drop to open

    func testDroppedFilesAskFirstThenRunTheChosenAppWithThePaths() async throws {
        let recorder = RequestRecorder()
        let pasteboard = PasteboardRecorder()
        let model = makeModel(session: try session(apps: ["Preview", "Safari"]),
                              recorder: recorder, pasteboard: pasteboard)
        let files = [URL(fileURLWithPath: "/tmp/notes.txt"), URL(fileURLWithPath: "/tmp/spec.pdf")]

        model.requestOpenFiles(files + [URL(string: "https://example.com")!])
        let drop = try XCTUnwrap(model.pendingFileDrop)
        XCTAssertEqual(drop.defaultApp, "Preview", "defaults to the session's first app")
        XCTAssertEqual(drop.files, files, "only file URLs are offered")
        XCTAssertTrue(recorder.requests.isEmpty, "nothing is sent before the person confirms")

        model.confirmOpenFiles(drop, app: "TextEdit")
        XCTAssertNil(model.pendingFileDrop)
        try await waitUntil { recorder.requests.contains { $0.cmd == "run" } }
        let run = try XCTUnwrap(recorder.requests.first { $0.cmd == "run" })
        XCTAssertEqual(run.session, "agent")
        XCTAssertEqual(run.app, "TextEdit")
        XCTAssertEqual(run.files, ["/tmp/notes.txt", "/tmp/spec.pdf"])
        XCTAssertEqual(run.operatorScope, true)
    }

    func testDropWithNoAppsDefaultsToTextEditAndCancelSendsNothing() async throws {
        let recorder = RequestRecorder()
        let pasteboard = PasteboardRecorder()
        let model = makeModel(session: try session(), recorder: recorder, pasteboard: pasteboard)
        model.requestOpenFiles([URL(fileURLWithPath: "/tmp/a.txt")])
        XCTAssertEqual(model.pendingFileDrop?.defaultApp, "TextEdit")
        model.cancelOpenFiles()
        XCTAssertNil(model.pendingFileDrop)
        try await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertTrue(recorder.requests.isEmpty)
    }

    // MARK: - ⌘V while Control is active

    func testDisplayControlConsumesPasteWithoutASelectedSession() async throws {
        let recorder = RequestRecorder()
        let model = makeModel(session: try session(apps: ["Editor"]),
                              recorder: recorder, pasteboard: PasteboardRecorder())
        model.selectDisplay(7)
        try await takeControl(model)
        XCTAssertNil(model.selectedSession)
        model.keyTargetChanged(.init(windowID: 99, pid: 999, title: "", frame: .zero))
        model.note = nil
        let intercept = try XCTUnwrap(model.input.keyInterceptor)
        XCTAssertTrue(intercept(true, 9, [.command]))
        XCTAssertTrue(intercept(false, 9, [.command]))
        try await waitUntil { model.note?.isWarning == true }
        XCTAssertNil(model.pendingPasteConfirmation)
        XCTAssertFalse(recorder.requests.contains { $0.cmd == "clipboard.get" || $0.cmd == "key" })
    }

    func testUnpinnedPasteFollowsFrontWindowBeforeAndAfterConfirmation() async throws {
        let recorder = RequestRecorder()
        let pasteboard = PasteboardRecorder()
        pasteboard.readValue = "text"
        let large = SpaceOKit.WindowRef(windowID: 41, pid: 100, title: "Large", frame: .zero)
        let small = SpaceOKit.WindowRef(windowID: 42, pid: 101, title: "Small", frame: .zero)
        var front: SpaceOKit.WindowRef? = large
        let model = makeModel(frontProvider: { _ in front },
                              session: try session(apps: ["Large", "Small"]),
                              recorder: recorder, pasteboard: pasteboard)
        try await takeControl(model)
        let intercept = try XCTUnwrap(model.input.keyInterceptor)
        XCTAssertEqual(model.keyDestination?.windowID, 41)
        front = small
        XCTAssertTrue(intercept(true, 9, [.command]))
        try await waitUntil { model.pendingPasteConfirmation != nil }
        XCTAssertEqual(model.pendingPasteConfirmation?.windowID, 42)
        let first = try XCTUnwrap(model.pendingPasteConfirmation)
        front = large
        XCTAssertTrue(intercept(true, 9, [.command]))
        try await waitUntil { model.pendingPasteConfirmation?.id != first.id }
        XCTAssertEqual(model.pendingPasteConfirmation?.windowID, 41)
        XCTAssertFalse(model.pasteConfirmedSessions.contains("agent"))
        XCTAssertFalse(recorder.requests.contains { $0.cmd == "clipboard.get" })
        XCTAssertTrue(intercept(true, 9, [.command]))
        try await waitUntil { model.note?.text == "Pasted into agent." }
        front = nil
        XCTAssertTrue(intercept(true, 9, [.command]))
        try await waitUntil { model.note?.isWarning == true }
        front = small
        XCTAssertTrue(intercept(true, 9, [.command]))
        try await waitUntil { recorder.requests.filter { $0.cmd == "key" }.count == 2 }
        XCTAssertEqual(recorder.requests.filter { $0.cmd == "key" }.map(\.window), [41, 42])
    }

    func testQueuedUnpinnedShortcutsRequireConfirmationForTheNewFrontWindow() async throws {
        let recorder = RequestRecorder()
        let pasteboard = PasteboardRecorder()
        pasteboard.readValue = "text"
        var front = SpaceOKit.WindowRef(windowID: 41, pid: 100, title: "Large", frame: .zero)
        let model = makeModel(frontProvider: { _ in front },
                              session: try session(apps: ["Large", "Small"]),
                              recorder: recorder, pasteboard: pasteboard)
        try await takeControl(model)
        let intercept = try XCTUnwrap(model.input.keyInterceptor)
        XCTAssertTrue(intercept(true, 9, [.command]))
        front = .init(windowID: 42, pid: 101, title: "Small", frame: .zero)
        XCTAssertTrue(intercept(true, 9, [.command]))
        let drained = expectation(description: "Both shortcuts processed")
        model.input.afterPendingInput { drained.fulfill() }
        await fulfillment(of: [drained], timeout: 10)
        XCTAssertEqual(model.pendingPasteConfirmation?.windowID, 42)
        XCTAssertFalse(model.pasteConfirmedSessions.contains("agent"))
        XCTAssertFalse(recorder.requests.contains { $0.cmd == "clipboard.get" })
        XCTAssertTrue(intercept(true, 9, [.command]))
        try await waitUntil { model.note?.text == "Pasted into agent." }
        XCTAssertEqual(recorder.requests.filter { $0.cmd == "key" }.map(\.window), [42])
    }

    func testLongViewerPasteUsesOneCheckedEditAtTheCaretOrRefusesBeforeWriting() throws {
        for count in [300, 2_000] {
            let text = String(repeating: "x", count: count)
            var value = "ab"
            var writes = 0
            var checks = 0
            let driver = NativeTextInput.Driver(
                canSelect: true, canInsert: true, value: { value },
                selection: { CFRange(location: 1, length: 0) },
                select: { _ in XCTFail("Must preserve the caret") },
                insert: { writes += 1; value = "a" + $0 + "b" })
            XCTAssertThrowsError(try NativeTextInput.paste(text, driver: driver) {
                throw SpaceOError.badRequest("window moved")
            })
            XCTAssertEqual(writes, 0)
            XCTAssertThrowsError(try NativeTextInput.paste(text, driver: nil) {})
            try NativeTextInput.paste(text, driver: driver) { checks += 1 }
            XCTAssertEqual(checks, 1)
            XCTAssertEqual(writes, 1)
            XCTAssertEqual(value, "a" + text + "b")
        }
    }

    func testPasteChecksFocusAfterSlowContainment() throws {
        var focus: CGWindowID = 41
        XCTAssertThrowsError(try SessionManager.checkViewerPaste(
            windowID: 41, deadline: .now + .seconds(20),
            validate: { focus = 42 }, focusedWindow: { focus }
        )) { error in
            guard case SpaceOError.focusElsewhere(42, _) = error else {
                return XCTFail("Expected focus refusal, got \(error)")
            }
        }
    }

    /// Some apps never report a focused window. With one window the keys have nowhere else to go.
    func testPasteReachesTheOnlyWindowOfAnAppThatDoesNotReportFocus() throws {
        func paste(focused: CGWindowID?, windows: @escaping () throws -> [CGWindowID]) throws -> [String] {
            var posted: [String] = []
            let finished = try InputRouter.paste("user\npass", deadline: .now + .seconds(60), checkDestination: {
                try SessionManager.checkViewerPaste(
                    windowID: 41, deadline: .now + .seconds(60), validate: {},
                    focusedWindow: { focused }, appWindows: windows)
            }, post: { posted.append($0) })
            XCTAssertTrue(finished)
            return posted
        }
        XCTAssertEqual(try paste(focused: nil, windows: { [41] }), ["user", "\n", "pass"])
        for windows: [CGWindowID] in [[41, 42], [42], []] {
            XCTAssertThrowsError(try paste(focused: nil, windows: { windows }), "\(windows)")
        }
        XCTAssertThrowsError(try paste(focused: nil, windows: { throw SpaceOError.badRequest("unreadable") }))
        // A different reported window is refused even when only the target is listed.
        XCTAssertThrowsError(try paste(focused: 42, windows: { [41] }))
    }

    func testPasteStopsWhenAnAppWithUnknownFocusOpensAnotherWindow() throws {
        var posted = 0
        XCTAssertThrowsError(try InputRouter.paste("a\nb", deadline: .now + .seconds(60), checkDestination: {
            try SessionManager.checkViewerPaste(
                windowID: 41, deadline: .now + .seconds(60), validate: {},
                focusedWindow: { nil }, appWindows: { posted == 0 ? [41] : [41, 42] })
        }, post: { _ in posted += 1 }))
        XCTAssertEqual(posted, 1)
    }

    func testPasteStopsWhenFocusLookupUsesRemainingDeliveryTime() throws {
        var now = ContinuousClock.now
        let deadline = now + .milliseconds(150)
        func check() throws {
            try SessionManager.checkViewerPaste(
                windowID: 41, deadline: deadline, now: { now },
                validate: {}, focusedWindow: {
                    now += .milliseconds(100)
                    return 41
                })
        }
        XCTAssertNoThrow(try check())
        XCTAssertThrowsError(try check())
        XCTAssertThrowsError(try check())
        XCTAssertEqual(now, deadline + .milliseconds(50), "No lookup after expiry")
    }

    /// Delivers `text` through the real destination check with a simulated clock.
    private func simulatePaste(_ text: String, lookup: Duration, loseFocusAfter: Int? = nil)
        throws -> (finished: Bool, posted: [String], elapsed: Duration) {
        let start = ContinuousClock.now
        let deadline = start + .seconds(3)
        var now = start
        var posted: [String] = []
        let finished = try InputRouter.paste(text, deadline: deadline, now: { now }, checkDestination: {
            try SessionManager.checkViewerPaste(
                windowID: 41, deadline: deadline, now: { now }, validate: {}, focusedWindow: {
                    now += lookup
                    return loseFocusAfter.map { posted.count >= $0 } == true ? 42 : 41
                })
        }, post: {
            posted.append($0)
            now += .milliseconds($0 == "\n" ? 45 : 11)
        })
        return (finished, posted, now - start)
    }

    func testPasteFinishesWithSlowFocusLookupsWithoutAnEditableFieldAPI() throws {
        // A secure field has no Accessibility edit, so typing must carry the whole password.
        for length in [20, 21, 32, 33, 128] {
            let text = String((0..<length).map { Character(Unicode.Scalar(UInt8(33 + $0 % 90))) })
            let result = try simulatePaste(text, lookup: .milliseconds(100))
            XCTAssertTrue(result.finished, "\(length) characters")
            XCTAssertEqual(result.posted.joined(), text)
            XCTAssertLessThan(result.elapsed, .seconds(3))
        }
        let long = String(repeating: "x", count: 300)
        XCTAssertEqual(try simulatePaste(long, lookup: .milliseconds(40)).posted.joined(), long)
    }

    func testPasteThatCannotFinishInTimeTypesNothing() throws {
        for (count, lookup) in [(300, 100), (2_000, 40), (8_000, 1), (33, 1_100)] {
            let result = try simulatePaste(String(repeating: "x", count: count),
                                           lookup: .milliseconds(lookup))
            XCTAssertFalse(result.finished, "\(count) characters at \(lookup) ms")
            XCTAssertEqual(result.posted, [])
        }
    }

    func testPasteStopsBeforeTheNextEventWhenFocusMoves() throws {
        XCTAssertThrowsError(try simulatePaste("secret", lookup: .milliseconds(1), loseFocusAfter: 0))
        var posted = 0
        XCTAssertThrowsError(try InputRouter.paste(
            String(repeating: "x", count: 60), deadline: .now + .seconds(60),
            checkDestination: { if posted == 1 { throw SpaceOError.badRequest("moved") } },
            post: { _ in posted += 1 }))
        XCTAssertEqual(posted, 1)
    }

    func testPasteChunksKeepTextAndSendControlCharactersAlone() throws {
        let text = "user\tpass\r\n" + String(repeating: "🙂", count: 11) + "é\n\nend"
        let chunks = InputRouter.pasteChunks(for: text)
        XCTAssertEqual(chunks, ["user", "\t", "pass", "\n", String(repeating: "🙂", count: 10),
                                "🙂é", "\n", "\n", "end"])
        XCTAssertTrue(chunks.allSatisfy { $0.utf16.count <= 20 })
        XCTAssertEqual(InputRouter.pasteChunks(for: ""), [])
    }

    func testQueuedConfirmationExpiresFromShortcutTime() async throws {
        let recorder = RequestRecorder()
        let pasteboard = PasteboardRecorder()
        pasteboard.readValue = "text"
        let model = makeModel(session: try session(apps: ["Editor"]),
                              recorder: recorder, pasteboard: pasteboard)
        try await takeControl(model)
        let intercept = try XCTUnwrap(model.input.keyInterceptor)
        XCTAssertTrue(intercept(true, 9, [.command]))
        // The main actor has not yielded to the queued destination callback yet.
        let latestExpiry = Date().addingTimeInterval(ViewerModel.pasteConfirmationLifetime)
        try await waitUntil { model.pendingViewerPrompt }
        let first = try XCTUnwrap(model.pendingPasteConfirmation)
        XCTAssertLessThanOrEqual(first.expires, latestExpiry)
        XCTAssertTrue(model.requestBrokeredPaste(now: latestExpiry.addingTimeInterval(0.000001)))
        XCTAssertNotEqual(model.pendingPasteConfirmation?.id, first.id)
        XCTAssertFalse(model.pasteConfirmedSessions.contains("agent"))
    }

    func testQueuedPasteUsesClipboardAtShortcut() async throws {
        let recorder = RequestRecorder()
        let pasteboard = PasteboardRecorder()
        let model = makeModel(session: try session(apps: ["Editor"]),
                              recorder: recorder, pasteboard: pasteboard)
        try await takeControl(model)
        model.pasteConfirmedSessions.insert("agent")
        pasteboard.readValue = "A"
        let intercept = try XCTUnwrap(model.input.keyInterceptor)
        XCTAssertTrue(intercept(true, 9, [.command]))
        pasteboard.readValue = "B"
        try await waitUntil { model.note?.text == "Pasted into agent." }
        XCTAssertEqual(recorder.requests.filter { $0.cmd == "clipboard.set" }.map(\.text), ["A", ""])
    }

    func testQueuedPasteExpiresOnControlReleaseButStagedPasteRestores() async throws {
        let recorder = RequestRecorder()
        let pasteboard = PasteboardRecorder()
        let resume = DispatchSemaphore(value: 0)
        let model = makeModel(session: try session(apps: ["Editor"]),
                              recorder: recorder, pasteboard: pasteboard) { request in
            if request.text == "A" { _ = resume.wait(timeout: .now() + 3) }
            var response = Response(ok: true)
            if request.cmd == "clipboard.get" { response.value = "original" }
            return response
        }
        try await takeControl(model)
        model.pasteConfirmedSessions.insert("agent")
        pasteboard.readValue = "A"
        XCTAssertTrue(model.requestBrokeredPaste())
        try await waitUntil { recorder.requests.contains { $0.text == "A" } }
        pasteboard.readValue = "B"
        XCTAssertTrue(model.requestBrokeredPaste())
        model.endHumanControl()
        model.completeHandoff(note: nil)
        try await waitUntil { model.canChangeAgentPause }
        try await takeControl(model)
        resume.signal()
        pasteboard.readValue = "C"
        XCTAssertTrue(model.requestBrokeredPaste())
        try await waitUntil { recorder.requests.filter { $0.text == "original" }.count == 2 }
        XCTAssertEqual(recorder.requests.filter { $0.cmd == "clipboard.get" }.count, 2)
        XCTAssertEqual(recorder.requests.filter { $0.cmd == "key" }.map(\.window), [41])
        XCTAssertEqual(recorder.requests.compactMap(\.text), ["A", "original", "C", "original"])
    }

    func testLiveCropResetsPasteConfirmationToFrontWindow() async throws {
        let recorder = RequestRecorder()
        let apps = ["Large", "Small"]
        let model = makeModel(session: try session(apps: apps),
                              recorder: recorder, pasteboard: PasteboardRecorder())
        try await takeControl(model)
        model.keyTargetChanged(.init(windowID: 42, pid: 101, title: "", frame: .zero))
        XCTAssertTrue(model.requestBrokeredPaste())
        XCTAssertEqual(model.pendingPasteConfirmation?.windowID, 42)
        model.applyControlPlane(sessions: [try session(apps: apps, width: 95)],
                                poolResponse: Response(ok: true))
        XCTAssertTrue(model.interactionEnabled)
        XCTAssertNotNil(model.tileMovedAt)
        let intercept = try XCTUnwrap(model.input.keyInterceptor)
        XCTAssertTrue(intercept(true, 9, [.command]))
        try await waitUntil { model.pendingPasteConfirmation?.windowID == 41 }
        XCTAssertFalse(model.pasteConfirmedSessions.contains("agent"))
        XCTAssertFalse(recorder.requests.contains { $0.cmd == "clipboard.get" })
    }

    func testPasteFollowsKeyboardWindowAndRequiresNewConfirmationAfterSwitch() async throws {
        let recorder = RequestRecorder()
        let pasteboard = PasteboardRecorder()
        pasteboard.readValue = "text"
        let model = makeModel(session: try session(apps: ["Large", "Small"]),
                              recorder: recorder, pasteboard: pasteboard)
        try await takeControl(model)
        let large = try XCTUnwrap(model.keyDestination)
        XCTAssertTrue(model.requestBrokeredPaste())
        let first = try XCTUnwrap(model.pendingPasteConfirmation)
        model.keyTargetChanged(.init(windowID: 42, pid: 101, title: "Small",
                                     frame: CGRect(x: 0, y: 0, width: 40, height: 40)))
        XCTAssertTrue(model.requestBrokeredPaste())
        let second = try XCTUnwrap(model.pendingPasteConfirmation)
        XCTAssertNotEqual(second.id, first.id)
        XCTAssertTrue(model.note?.isWarning == true)
        XCTAssertFalse(recorder.requests.contains { $0.cmd == "clipboard.get" })
        XCTAssertTrue(model.requestBrokeredPaste())
        try await waitUntil { model.note?.text == "Pasted into agent." }
        model.keyDestination = large
        XCTAssertTrue(model.requestBrokeredPaste())
        try await waitUntil { recorder.requests.filter { $0.cmd == "key" }.count == 2 }
        XCTAssertEqual(recorder.requests.filter { $0.cmd == "key" }.map(\.window), [42, 41])
    }

    /// Two documents, 41 and 43, of the app with pid 100.
    private func twoDocumentSession() throws -> SessionInfo {
        var session = try session(apps: ["Editor"])
        var second = try XCTUnwrap(session.windows.first)
        second.windowID = 43
        session.windows.append(second)
        return session
    }

    /// ⌘N, ⌘` and a new tab move the app's focus without a click for Viewer to follow.
    func testPasteAsksAgainWhenTheAppMovesItsOwnFocusDuringConfirmation() async throws {
        for clicked in [true, false] {
            let recorder = RequestRecorder()
            let pasteboard = PasteboardRecorder()
            pasteboard.readValue = "text"
            var focused: CGWindowID = 41
            let model = makeModel(focusedProvider: { .init(windowID: focused, pid: $0, title: "", frame: .zero) },
                                  session: try twoDocumentSession(),
                                  recorder: recorder, pasteboard: pasteboard)
            try await takeControl(model)
            if clicked {
                let click = try XCTUnwrap(model.input.onKeyTargetChange)
                click(.init(windowID: 41, pid: 100, title: "A", frame: .zero))
            }
            let intercept = try XCTUnwrap(model.input.keyInterceptor)
            XCTAssertTrue(intercept(true, 9, [.command]))
            try await waitUntil { model.pendingPasteConfirmation?.windowID == 41 }

            focused = 43
            XCTAssertTrue(intercept(true, 9, [.command]))
            try await waitUntil { model.pendingPasteConfirmation?.windowID != 41 }
            XCTAssertEqual(model.pendingPasteConfirmation?.windowID, 43)
            XCTAssertFalse(model.pasteConfirmedSessions.contains("agent"))
            XCTAssertFalse(recorder.requests.contains { $0.cmd == "clipboard.get" || $0.cmd == "key" })

            XCTAssertTrue(intercept(true, 9, [.command]))
            try await waitUntil { model.note?.text == "Pasted into agent." }
            // Once confirmed, later pastes keep following the app.
            focused = 41
            XCTAssertTrue(intercept(true, 9, [.command]))
            try await waitUntil { recorder.requests.filter { $0.cmd == "key" }.count == 2 }
            XCTAssertEqual(recorder.requests.filter { $0.cmd == "key" }.map(\.window), [43, 41])
        }
    }

    func testPasteWaitsForANewDocumentToJoinTheSessionInsteadOfUsingTheClickedOne() async throws {
        let recorder = RequestRecorder()
        let pasteboard = PasteboardRecorder()
        pasteboard.readValue = "text"
        let model = makeModel(focusedProvider: { .init(windowID: 43, pid: $0, title: "B", frame: .zero) },
                              session: try session(apps: ["Editor"]),
                              recorder: recorder, pasteboard: pasteboard)
        try await takeControl(model)
        model.pasteConfirmedSessions.insert("agent")
        let click = try XCTUnwrap(model.input.onKeyTargetChange)
        click(.init(windowID: 41, pid: 100, title: "A", frame: .zero))
        let intercept = try XCTUnwrap(model.input.keyInterceptor)
        model.note = nil
        XCTAssertTrue(intercept(true, 9, [.command]))
        try await waitUntil { model.note != nil }
        XCTAssertTrue(model.note?.text.hasPrefix("Paste blocked") == true, model.note?.text ?? "")
        XCTAssertFalse(recorder.requests.contains { $0.cmd == "clipboard.get" })

        model.applyControlPlane(sessions: [try twoDocumentSession()], poolResponse: .success())
        XCTAssertTrue(intercept(true, 9, [.command]))
        try await waitUntil { model.note?.text == "Pasted into agent." }
        XCTAssertEqual(recorder.requests.filter { $0.cmd == "key" }.map(\.window), [43])
    }

    func testSecondWindowPasteWaitsForFirstWindowRestore() async throws {
        let recorder = RequestRecorder()
        let pasteboard = PasteboardRecorder()
        let secondRead = DispatchSemaphore(value: 0)
        let model = makeModel(session: try session(apps: ["Large", "Small"]),
                              recorder: recorder, pasteboard: pasteboard) { request in
            if request.cmd == "clipboard.set", request.text == "A" {
                // Hold the first paste mid-transaction so an independent task could overtake it.
                _ = secondRead.wait(timeout: .now() + 0.3)
            }
            if request.cmd == "clipboard.get", request.window == 41 { secondRead.signal() }
            var response = Response(ok: true)
            if request.cmd == "clipboard.get" { response.value = "original" }
            return response
        }
        try await takeControl(model)
        model.pasteConfirmedSessions.insert("agent")
        let large = try XCTUnwrap(model.keyDestination)
        model.keyTargetChanged(.init(windowID: 42, pid: 101, title: "Small", frame: .zero))
        pasteboard.readValue = "A"
        XCTAssertTrue(model.requestBrokeredPaste())
        try await waitUntil { recorder.requests.contains { $0.text == "A" } }
        model.keyDestination = large
        pasteboard.readValue = "B"
        XCTAssertTrue(model.requestBrokeredPaste())
        try await waitUntil { recorder.requests.filter { $0.text == "original" }.count == 2 }
        let requests = recorder.requests.filter { $0.cmd.hasPrefix("clipboard.") || $0.cmd == "key" }
        let transaction = ["clipboard.get", "clipboard.set", "key", "clipboard.set"]
        XCTAssertEqual(requests.map(\.cmd), transaction + transaction)
        XCTAssertEqual(requests.map(\.window), [42, 42, 42, nil, 41, 41, 41, nil])
        XCTAssertEqual(requests.compactMap(\.text), ["A", "original", "B", "original"])
    }

    func testLegacyDaemonCannotReceivePasteTextWithoutValidatingTheWindow() async throws {
        let recorder = RequestRecorder()
        let pasteboard = PasteboardRecorder()
        pasteboard.readValue = "private"
        let model = makeModel(session: try session(apps: ["Large", "Small"]),
                              recorder: recorder, pasteboard: pasteboard, validatesPaste: false)
        try await takeControl(model)
        let clicked = try XCTUnwrap(model.input.onKeyTargetChange)
        clicked(.init(windowID: 42, pid: 101, title: "Small", frame: .zero))
        XCTAssertTrue(model.requestBrokeredPaste())
        XCTAssertTrue(model.requestBrokeredPaste())
        try await waitUntil { model.actionFailure != nil || model.note?.text == "Pasted into agent." }
        XCTAssertEqual(recorder.requests.filter { $0.cmd == "clipboard.get" }.map(\.window), [42])
        XCTAssertFalse(recorder.requests.contains { $0.text != nil || $0.cmd == "key" })
        XCTAssertNotNil(model.actionFailure)
        XCTAssertTrue(model.interactionEnabled)
    }

    func testPasteChecksLiveDestinationBeforeStagingAndRecovers() async throws {
        let recorder = RequestRecorder()
        let pasteboard = PasteboardRecorder()
        pasteboard.readValue = "secret"
        let model = makeModel(session: try session(apps: ["Large", "Small"]),
                              recorder: recorder, pasteboard: pasteboard) { request in
            // The small window left the tile after the last session.list.
            if request.cmd == "clipboard.get", request.window == 42, request.pid == 101 {
                return .failure(SpaceOError.badRequest("outside the session"))
            }
            return .success()
        }
        try await takeControl(model)
        model.pasteConfirmedSessions.insert("agent")
        let clicked = try XCTUnwrap(model.input.onKeyTargetChange)
        clicked(.init(windowID: 42, pid: 101, title: "Small", frame: .zero))
        XCTAssertTrue(model.requestBrokeredPaste())
        try await waitUntil { model.actionFailure != nil || model.note?.text == "Pasted into agent." }
        XCTAssertTrue(model.actionFailure?.detail.contains("outside the session") == true)
        XCTAssertFalse(recorder.requests.contains { $0.cmd == "clipboard.set" || $0.cmd == "key" })

        clicked(.init(windowID: 41, pid: 100, title: "Large", frame: .zero))
        XCTAssertTrue(model.requestBrokeredPaste())
        try await waitUntil { recorder.requests.contains { $0.cmd == "clipboard.set" && $0.text == "" } }
        let delivery = recorder.requests.filter { $0.cmd == "key" || $0.cmd == "clipboard.set" }
        XCTAssertEqual(delivery.map(\.window), [41, 41, nil])
        XCTAssertEqual(delivery.map(\.pid), [100, 100, nil])
    }

    func testImmediatePasteRestoresAfterStaleWindowAndRecoversOnNewTarget() async throws {
        let recorder = RequestRecorder()
        let pasteboard = PasteboardRecorder()
        pasteboard.readValue = "text"
        let model = makeModel(session: try session(apps: ["Large", "Small"]),
                              recorder: recorder, pasteboard: pasteboard) { request in
            if request.cmd == "key", request.window == 42 {
                return .failure(SpaceOError.badRequest("window closed"))
            }
            var response = Response(ok: true)
            if request.cmd == "clipboard.get" { response.value = "original" }
            return response
        }
        try await takeControl(model)
        model.pasteConfirmedSessions.insert("agent")
        let intercept = try XCTUnwrap(model.input.keyInterceptor)
        let clicked = try XCTUnwrap(model.input.onKeyTargetChange)
        // The input queue has posted the click notification, but main is still handling input.
        DispatchQueue.main.async {
            clicked(.init(windowID: 42, pid: 101, title: "Small", frame: .zero))
        }
        XCTAssertTrue(intercept(true, 9, [.command]))
        try await waitUntil { model.actionFailure?.detail.contains("window closed") == true }
        XCTAssertEqual(recorder.requests.filter { $0.cmd == "key" }.map(\.window), [42])
        XCTAssertEqual(recorder.requests.filter { $0.cmd == "clipboard.set" }.map(\.text),
                       ["text", "original"])

        clicked(.init(windowID: 41, pid: 100, title: "Large", frame: .zero))
        XCTAssertTrue(intercept(true, 9, [.command]))
        try await waitUntil { model.note?.text == "Pasted into agent." }
        XCTAssertEqual(recorder.requests.filter { $0.cmd == "key" }.map(\.window), [42, 41])
    }

    func testPinnedPasteRecoversWhenNewAppAppearsInSessionRefresh() async throws {
        let recorder = RequestRecorder()
        let pasteboard = PasteboardRecorder()
        pasteboard.readValue = "text"
        let model = makeModel(session: try session(apps: ["Large"]),
                              recorder: recorder, pasteboard: pasteboard)
        try await takeControl(model)
        let intercept = try XCTUnwrap(model.input.keyInterceptor)
        let clicked = try XCTUnwrap(model.input.onKeyTargetChange)
        clicked(.init(windowID: 42, pid: 101, title: "Small", frame: .zero))
        XCTAssertTrue(intercept(true, 9, [.command]))
        XCTAssertTrue(intercept(false, 9, [.command]))
        try await waitUntil { model.note?.text.hasPrefix("Paste blocked") == true }
        XCTAssertNil(model.pendingPasteConfirmation)
        XCTAssertFalse(recorder.requests.contains { $0.cmd == "clipboard.get" })

        model.applyControlPlane(sessions: [try session(apps: ["Large", "Small"])],
                                poolResponse: .success())
        XCTAssertTrue(intercept(true, 9, [.command]))
        try await waitUntil { model.pendingPasteConfirmation?.windowID == 42 }
        XCTAssertTrue(intercept(true, 9, [.command]))
        try await waitUntil { model.note?.text == "Pasted into agent." }
        XCTAssertEqual(recorder.requests.filter { $0.cmd == "key" }.map(\.window), [42])
    }

    func testPasteRefusesMissingForeignAndMismatchedWindowsBeforeStaging() async throws {
        let recorder = RequestRecorder()
        let pasteboard = PasteboardRecorder()
        pasteboard.readValue = "text"
        let model = makeModel(session: try session(apps: ["Large", "Small"]),
                              recorder: recorder, pasteboard: pasteboard)
        try await takeControl(model)
        model.pasteConfirmedSessions.insert("agent")
        model.keyDestination = nil
        for (id, pid) in [(0, 0), (42, 999), (42, 100), (99, 101)] {
            if id != 0 {
                model.keyTargetChanged(.init(windowID: UInt32(id), pid: Int32(pid),
                                             title: "", frame: .zero))
            }
            model.note = nil
            XCTAssertTrue(model.requestBrokeredPaste())
            XCTAssertTrue(model.note?.isWarning == true)
            XCTAssertNil(model.pendingPasteConfirmation)
        }
        XCTAssertFalse(recorder.requests.contains { $0.cmd == "clipboard.get" })
    }

    func testBrokeredPasteAsksInlineOnceThenRestoresTheBrokerAfterPressingCommandV() async throws {
        let recorder = RequestRecorder()
        let pasteboard = PasteboardRecorder()
        pasteboard.readValue = "hunter2-one-time-code"
        let model = makeModel(session: try session(apps: ["Editor"]),
                              recorder: recorder, pasteboard: pasteboard) {
            var response = Response(ok: true)
            if $0.cmd == "clipboard.get" { response.value = "agent's own copy" }
            return response
        }
        try await takeControl(model)
        let before = recorder.requests.count

        // First ⌘V: an inline prompt on the canvas, no sheet, nothing sent.
        XCTAssertTrue(model.requestBrokeredPaste())
        let pending = try XCTUnwrap(model.pendingPasteConfirmation)
        XCTAssertEqual(pending.sessionID, "agent")
        XCTAssertTrue(pending.prompt.contains("Press ⌘V again to paste into agent"))
        XCTAssertNil(model.activeSheet, "the confirmation is not a sheet")
        XCTAssertTrue(model.interactionEnabled)
        XCTAssertEqual(recorder.requests.count, before, "nothing is sent before the confirmation")

        // Second ⌘V is the answer.
        XCTAssertTrue(model.requestBrokeredPaste())
        XCTAssertNil(model.pendingPasteConfirmation)
        let brokeredCommands = ["clipboard.get", "clipboard.set", "key"]
        try await waitUntil {
            recorder.requests.filter { brokeredCommands.contains($0.cmd) }.count == 4
        }
        let brokered = recorder.requests.filter { brokeredCommands.contains($0.cmd) }
        XCTAssertEqual(brokered.map(\.cmd), ["clipboard.get", "clipboard.set", "key", "clipboard.set"])
        XCTAssertTrue(brokered.allSatisfy { $0.session == "agent" && $0.operatorScope == true })
        XCTAssertEqual(brokered[1].text, "hunter2-one-time-code")
        XCTAssertEqual(brokered[2].key, "cmd+v")
        XCTAssertEqual(brokered[2].window, 41)
        XCTAssertEqual(brokered[3].text, "agent's own copy",
                       "the broker gets back what it held; the pasted secret is not left behind")
        try await waitUntil { model.note?.text == "Pasted into agent." }

        // Later pastes into the same session: no prompt, straight through, still restored.
        pasteboard.readValue = "second"
        XCTAssertTrue(model.requestBrokeredPaste())
        XCTAssertNil(model.pendingPasteConfirmation)
        try await waitUntil {
            recorder.requests.filter { $0.cmd == "clipboard.set" }.map(\.text) == [
                "hunter2-one-time-code", "agent's own copy", "second", "agent's own copy",
            ]
        }
    }

    func testAnEmptyBrokerIsRestoredToEmptyAndAFailedKeyStillRestores() async throws {
        let recorder = RequestRecorder()
        let pasteboard = PasteboardRecorder()
        pasteboard.readValue = "secret"
        let model = makeModel(session: try session(apps: ["Editor"]),
                              recorder: recorder, pasteboard: pasteboard) {
            // clipboard.get on an empty broker: ok, no value.
            if $0.cmd == "key" { return .failure(SpaceOError.badRequest("no focused element")) }
            return Response(ok: true)
        }
        try await takeControl(model)
        model.pasteConfirmedSessions.insert("agent")
        XCTAssertTrue(model.requestBrokeredPaste())
        try await waitUntil { model.events.contains { $0.title == "Paste failed" } }
        let sets = recorder.requests.filter { $0.cmd == "clipboard.set" }.map(\.text)
        XCTAssertEqual(sets, ["secret", ""], "restored to empty even though the key press failed")
        XCTAssertTrue(model.actionFailure?.detail.contains("no focused element") == true)
    }

    func testAPasteIsNotStagedWhenTheBrokerCannotBeReadFirst() async throws {
        let recorder = RequestRecorder()
        let pasteboard = PasteboardRecorder()
        pasteboard.readValue = "secret"
        let model = makeModel(session: try session(apps: ["Editor"]),
                              recorder: recorder, pasteboard: pasteboard) {
            if $0.cmd == "clipboard.get" { return .failure(SpaceOError.badRequest("unreadable")) }
            return Response(ok: true)
        }
        try await takeControl(model)
        model.pasteConfirmedSessions.insert("agent")
        XCTAssertTrue(model.requestBrokeredPaste())
        try await waitUntil { model.events.contains { $0.title == "Paste failed" } }
        XCTAssertFalse(recorder.requests.contains { $0.cmd == "clipboard.set" || $0.cmd == "key" })
    }

    func testPasteStopsBeforeStagingWhenRestoreFieldsExceedTheWireLimit() {
        assertPasteRefused(previous: String(repeating: "a", count: 1_048_576))
    }

    func testPasteStopsBeforeStagingWhenJSONEscapingExceedsTheWireLimit() {
        assertPasteRefused(previous: String(repeating: "\"", count: 524_288))
    }

    private func assertPasteRefused(previous: String) {
        let calls = RequestRecorder()
        let outcome = ViewerModel.brokeredPaste(
            text: "secret", sessionID: "agent", windowID: 41, pid: 100, transport: { request in
                calls.append(request)
                var response = Response(ok: true)
                if request.cmd == "clipboard.get" {
                    response.value = previous
                    response.validatedPasteWindow = request.window
                    response.validatedPastePID = request.pid
                }
                return response
            }, stillInControl: { true })
        XCTAssertEqual(calls.requests.map(\.cmd), ["clipboard.get"])
        guard case let .failed(error) = outcome else { return XCTFail("Expected paste refusal") }
        XCTAssertTrue(error.localizedDescription.contains("restore"))
        XCTAssertFalse(error.localizedDescription.contains("secret"))
        XCTAssertFalse(error.localizedDescription.contains(String(previous.prefix(8))))
    }

    func testAFailedRestoreIsReportedAsTextLeftInTheBroker() async throws {
        let calls = RequestRecorder()
        let pasteboard = PasteboardRecorder()
        pasteboard.readValue = "secret"
        let model = makeModel(session: try session(apps: ["Editor"]), recorder: calls,
                              pasteboard: pasteboard) { request in
            if request.cmd == "clipboard.set", request.text == "" {
                return .failure(SpaceOError.badRequest("daemon went away"))
            }
            return Response(ok: true)
        }
        try await takeControl(model)
        let before = calls.requests.count
        model.pasteConfirmedSessions.insert("agent")
        XCTAssertTrue(model.requestBrokeredPaste())
        try await waitUntil { model.actionFailure != nil }
        XCTAssertEqual(model.actionFailure?.title, "Pasted text may stay in the session clipboard")
        XCTAssertTrue(model.actionFailure?.detail.contains("daemon went away") == true)
        let commands = calls.requests.dropFirst(before).map(\.cmd)
        XCTAssertEqual(commands, ["clipboard.get", "clipboard.set", "key", "clipboard.set"])
    }

    func testInlinePasteConfirmationExpiresAndIsClearedWhenControlEnds() async throws {
        let recorder = RequestRecorder()
        let pasteboard = PasteboardRecorder()
        pasteboard.readValue = "text"
        let model = makeModel(session: try session(apps: ["Editor"]),
                              recorder: recorder, pasteboard: pasteboard)
        try await takeControl(model)
        let start = Date()
        XCTAssertTrue(model.requestBrokeredPaste(now: start))
        let first = try XCTUnwrap(model.pendingPasteConfirmation)
        // A second ⌘V after the prompt lapsed is a new request, not a confirmation.
        XCTAssertTrue(model.requestBrokeredPaste(
            now: start.addingTimeInterval(ViewerModel.pasteConfirmationLifetime + 1)))
        XCTAssertNotEqual(model.pendingPasteConfirmation?.id, first.id)
        XCTAssertFalse(recorder.requests.contains { $0.cmd == "clipboard.set" })

        model.endHumanControl()
        XCTAssertNil(model.pendingPasteConfirmation)
    }

    func testTheWindowLosingKeyDoesNotEndControlWhileThePastePromptIsUp() async throws {
        XCTAssertTrue(ViewerControlPolicy.releasesOnResignKey(pendingPrompt: false))
        XCTAssertFalse(ViewerControlPolicy.releasesOnResignKey(pendingPrompt: true))

        let recorder = RequestRecorder()
        let pasteboard = PasteboardRecorder()
        pasteboard.readValue = "text"
        let model = makeModel(session: try session(apps: ["Editor"]),
                              recorder: recorder, pasteboard: pasteboard)
        try await takeControl(model)
        XCTAssertTrue(model.requestBrokeredPaste())
        model.surfaceResignedKey()
        XCTAssertTrue(model.interactionEnabled, "the Viewer's own prompt is not leaving")

        model.cancelBrokeredPaste()
        model.surfaceResignedKey()
        XCTAssertFalse(model.interactionEnabled)
        XCTAssertNotNil(model.pendingHandoff, "an ordinary resign-key release still hands back")
    }

    func testBrokeredPasteIsRefusedWithoutControl() throws {
        let recorder = RequestRecorder()
        let pasteboard = PasteboardRecorder()
        let model = makeModel(session: try session(apps: ["Editor"]),
                              recorder: recorder, pasteboard: pasteboard)
        XCTAssertFalse(model.requestBrokeredPaste())
        XCTAssertNil(model.pendingPasteConfirmation)
    }

    func testTheModelInstallsTheInterceptForExactlyCommandV() async throws {
        let recorder = RequestRecorder()
        let pasteboard = PasteboardRecorder()
        let model = makeModel(session: try session(apps: ["Editor"]),
                              recorder: recorder, pasteboard: pasteboard)
        try await takeControl(model)
        let interceptor = try XCTUnwrap(model.input.keyInterceptor)

        XCTAssertTrue(interceptor(true, ViewerPastePolicy.pasteKeyCode, [.command]))
        try await waitUntil { model.pendingPasteConfirmation != nil }
        XCTAssertNotNil(model.pendingPasteConfirmation)
        XCTAssertTrue(interceptor(false, ViewerPastePolicy.pasteKeyCode, [.command]),
                      "the up is swallowed too, so no stray V reaches the remote app")
        XCTAssertFalse(interceptor(true, ViewerPastePolicy.pasteKeyCode, [.command, .shift]))
        XCTAssertFalse(interceptor(true, 0, [.command]))
        XCTAssertFalse(interceptor(true, ViewerPastePolicy.pasteKeyCode, []),
                       "a plain V is a keystroke for the remote app")
    }

    func testInputControllerHonoursTheInterceptBeforeDelivery() {
        let target = SpaceOKit.WindowRef(
            windowID: 41, pid: getpid() + 1, title: "Target",
            frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        let display = DisplayEntry(id: 7, bounds: CGRect(x: 0, y: 0, width: 800, height: 600),
                                   isSpaceO: true, isActive: true, name: "Stage")
        let posted = expectation(description: "the plain key is delivered")
        let lock = NSLock()
        var postedCodes: [CGKeyCode] = []
        let controller = ViewerInputController(
            keyPoster: { code, _, down, _, _ in
                lock.withLock { postedCodes.append(code) }
                if down { posted.fulfill() }
            },
            frontWindowProvider: { _ in target })
        var intercepted: [(Bool, UInt16)] = []
        controller.keyInterceptor = { down, keyCode, modifiers in
            intercepted.append((down, keyCode))
            return ViewerPastePolicy.isBrokeredPaste(keyCode: keyCode, modifiers: modifiers)
        }
        controller.display = display
        controller.interactionEnabled = true

        controller.key(down: true, keyCode: 9, modifiers: [.command], characters: "v")
        controller.key(down: false, keyCode: 9, modifiers: [.command], characters: "v")
        controller.key(down: true, keyCode: 0, modifiers: [], characters: "a")
        wait(for: [posted], timeout: 1)

        XCTAssertEqual(lock.withLock { postedCodes }, [0], "⌘V never reached the poster")
        XCTAssertEqual(intercepted.map(\.1), [9, 9, 0])
        controller.interactionEnabled = false
    }

    // MARK: - Helpers

    /// Returns as soon as the condition holds. The limit only bounds a real failure: a busy machine
    /// can hold the model's low-priority inventory refresh back for more than two seconds.
    private func waitUntil(timeout: TimeInterval = 10, _ condition: @MainActor () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("condition was not met within \(timeout)s")
    }
}
