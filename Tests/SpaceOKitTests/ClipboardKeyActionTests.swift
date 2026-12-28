import CoreGraphics
import ObjectiveC
import XCTest
@testable import SpaceOKit

/// cmd+c, cmd+x and cmd+v run a whole copy, cut or paste through the session clipboard, so they
/// have no half to send: only a tap means anything.
///
/// These drive `SessionManager.handle` the way a socket client does. The page is a fake DevTools
/// bridge that records everything sent to it; no real input, window, display or pasteboard is used.
final class ClipboardKeyActionTests: XCTestCase {

    private final class DisplayBacking: StageDisplayBacking, @unchecked Sendable {
        let displayID: CGDirectDisplayID = 92_481
        let bounds = CGRect(x: 0, y: 0, width: 1280, height: 800)
        private let lock = NSLock()
        private var attached = true
        var valid: Bool { lock.withLock { attached } }
        func invalidate() { lock.withLock { attached = false } }
    }

    private enum PageEvent: Equatable {
        case insertText(String)
        case readSelection
        case key(String)
        case other(String)
    }

    private final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var recorded: [PageEvent] = []
        var events: [PageEvent] { lock.withLock { recorded } }
        func record(_ event: PageEvent) { lock.withLock { recorded.append(event) } }
    }

    private struct Fixture {
        let manager: SessionManager
        let session: AgentSession
        let recorder: Recorder
    }

    private static let windowID: CGWindowID = 4_243
    private static let clipboardText = "word"
    private static let selectedText = "selected"

    /// Every way to ask for something other than a plain tap.
    private static let unsupported: [(name: String, action: String?, holdMs: Int?)] = [
        ("down", "down", nil), ("up", "up", nil), ("hold", nil, 200), ("held tap", "tap", 1),
    ]

    override func setUp() {
        super.setUp()
        ProcessOwnership.reset()
        AgentActivity.reset()
    }

    override func tearDown() {
        ProcessOwnership.reset()
        AgentActivity.reset()
        super.tearDown()
    }

    private func makeFixture(page: Bool = true) async throws -> Fixture {
        // The test process itself, so its identity is live without launching anything.
        let identity = try XCTUnwrap(ProcessIdentity.current(of: getpid()))
        let app = LaunchedApp(pid: identity.pid, identity: identity,
            bundleIdentifier: "dev.spaceo.clipboard-fixture", name: "fixture",
            url: URL(fileURLWithPath: "/fixture"), startedByUs: true,
            devToolsPort: nil, temporaryProfile: nil)
        let frame = CGRect(x: 100, y: 50, width: 400, height: 300)
        let window = WindowRef(windowID: Self.windowID, pid: identity.pid, title: "fixture", frame: frame)
        let driver = SessionWindowDriver(
            windows: { _ in [window] }, userDisplayBounds: { nil }, move: { _, _ in },
            liveBounds: { _ in frame }, liveOwnerPID: { _ in identity.pid })
        let display = DisplayBacking()
        let stage = Stage(testingBacking: display,
                          onlineDisplayIDs: { display.valid ? [display.displayID] : [] })
        let pool = DisplayPool(sessionsPerDisplay: 1, displaySize: display.bounds.size,
            stageFactory: { _, _, _, _ in stage },
            stageRetirer: { $0.invalidate(waitingForRemoval: 0) })
        let manager = SessionManager(pool: pool, runJanitor: false, sessionFactory: { id, slot in
            try AgentSession(id: id, slot: slot,
                teardownDriver: SessionAppTeardownDriver(isAlive: { _ in false }, quit: { _, _ in },
                    waitForExit: { _, _ in [] }, cleanupTemporaryProfile: { _ in }),
                windowDriver: driver, watcherFactory: { _, _ in throw CancellationError() },
                initialApps: [app])
        })
        let session = try await manager.create(name: "clipboard-keys")
        addTeardownBlock { _ = try await manager.destroyAll(quitApps: false) }
        let fixture = Fixture(manager: manager, session: session, recorder: Recorder())
        if page {
            try await attachPage(to: fixture)
            try session.clipboard.set(Self.clipboardText)
        }
        return fixture
    }

    /// Bind a recording DevTools bridge to the fixture's window, which makes it a browser window.
    private func attachPage(to fixture: Fixture) async throws {
        let server = try XCTUnwrap(ChromiumBridgeTests.FakeDevTools(behavior: .body { port in
            ChromiumBridgeTests.listing([(id: "A", title: "one")], port: port)
        }))
        addTeardownBlock { server.stop() }
        let recorder = fixture.recorder
        let selection = ChromiumObservation.selection(
            maximumBytes: SessionClipboard.maximumBytes, requireComplete: true)
        let bridge = ChromiumBridge(port: server.port, commandExecutor: { method, params in
            switch method {
            case "Runtime.evaluate" where params["expression"] as? String == selection:
                recorder.record(.readSelection)
                return ["result": ["value": "{\"text\":\"\(Self.selectedText)\",\"truncated\":false}"]]
            case "Input.insertText":
                recorder.record(.insertText(params["text"] as? String ?? ""))
            case "Input.dispatchKeyEvent":
                recorder.record(.key("\(params["type"] ?? "") \(params["key"] ?? "")"))
            default:
                recorder.record(.other(method))
            }
            return [:]
        })
        try await bridge.attach(toTargetID: "A")
        try storeBridge(bridge, in: fixture.session)
        XCTAssertTrue(fixture.session.webBridge(for: getpid()) === bridge)
    }

    /// Only a real launch fills in a session's bridges. The type is checked first, so a renamed or
    /// retyped property fails the test instead of the process.
    private func storeBridge(_ bridge: ChromiumBridge, in session: AgentSession) throws {
        typealias Bridges = [pid_t: ChromiumBridge]
        let current = Mirror(reflecting: session).children.first { $0.label == "bridges" }?.value
        _ = try XCTUnwrap(current as? Bridges, "AgentSession.bridges is not a \(Bridges.self)")
        let variable = try XCTUnwrap(class_getInstanceVariable(AgentSession.self, "bridges"))
        withExtendedLifetime(session) {
            let storage = Unmanaged.passUnretained(session).toOpaque()
                .advanced(by: ivar_getOffset(variable)).assumingMemoryBound(to: Bridges.self)
            storage.pointee[getpid()] = bridge
        }
    }

    private func keyRequest(_ fixture: Fixture, _ key: String, action: String? = nil,
                            holdMs: Int? = nil) -> Request {
        var request = Request(cmd: "key")
        request.session = fixture.session.id
        request.window = Self.windowID
        request.key = key
        request.keyAction = action
        request.holdMs = holdMs
        return request
    }

    private func assertRefused(_ response: Response, _ label: String,
                               file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(response.ok, label, file: file, line: line)
        XCTAssertEqual(response.errorCode, "bad_request", label, file: file, line: line)
        XCTAssertTrue(response.error?.contains("only work as a tap") == true,
                      "\(label): \(response.error ?? "no error")", file: file, line: line)
        XCTAssertNil(response.paste, label, file: file, line: line)
    }

    // MARK: - Refusals

    func testSplitAndHeldClipboardShortcutsDoNothing() async throws {
        let fixture = try await makeFixture()
        for key in ["cmd+c", "cmd+x", "cmd+v", "Command+V"] {
            for form in Self.unsupported {
                let response = await fixture.manager.handle(
                    keyRequest(fixture, key, action: form.action, holdMs: form.holdMs))
                assertRefused(response, "\(key) \(form.name)")
            }
        }
        XCTAssertEqual(fixture.recorder.events, [])
        XCTAssertEqual(fixture.session.clipboard.get(), Self.clipboardText)
        XCTAssertEqual(fixture.session.heldKeyNames, [])

        // The refusal leaves the session usable: the tap it asks for works straight away.
        let retry = await fixture.manager.handle(keyRequest(fixture, "cmd+v"))
        XCTAssertTrue(retry.ok, retry.error ?? "")
        XCTAssertEqual(fixture.recorder.events, [.insertText(Self.clipboardText)])
    }

    func testOperatorAndBatchedHalvesDoNothing() async throws {
        let fixture = try await makeFixture()
        var pressed = keyRequest(fixture, "cmd+v", action: "down")
        pressed.operatorScope = true
        assertRefused(await fixture.manager.handle(pressed), "operator down")

        var batch = Request(cmd: "steps.run")
        batch.session = fixture.session.id
        batch.stopOnFailure = false
        batch.steps = [keyRequest(fixture, "cmd+v", action: "down"),
                       keyRequest(fixture, "cmd+v", action: "up")]
        let response = await fixture.manager.handle(batch)
        XCTAssertFalse(response.ok)
        XCTAssertEqual(response.steps?.map(\.errorCode), ["bad_request", "bad_request"])
        XCTAssertEqual(fixture.recorder.events, [])
    }

    /// Without a page the paste would be typed. The clipboard is empty, so even code that gets as
    /// far as pasting stops before any real input.
    func testNativeHalvesAreRefusedBeforeTheClipboardIsRead() async throws {
        let fixture = try await makeFixture(page: false)
        for form in Self.unsupported {
            let response = await fixture.manager.handle(
                keyRequest(fixture, "cmd+v", action: form.action, holdMs: form.holdMs))
            assertRefused(response, "native cmd+v \(form.name)")
        }
    }

    // MARK: - What still works

    func testATapStillRunsTheClipboardActionOnce() async throws {
        let fixture = try await makeFixture()
        var expected: [PageEvent] = []
        for (action, holdMs) in [(nil, nil), ("tap", nil), (nil, 0), ("tap", 0)] as [(String?, Int?)] {
            let paste = await fixture.manager.handle(
                keyRequest(fixture, "cmd+v", action: action, holdMs: holdMs))
            XCTAssertTrue(paste.ok, paste.error ?? "")
            XCTAssertEqual(paste.paste?.insertedVia, "devtools")
            expected.append(.insertText(Self.clipboardText))
            XCTAssertEqual(fixture.recorder.events, expected)
            XCTAssertEqual(fixture.session.clipboard.get(), Self.clipboardText)
        }
    }

    func testTappedCopyAndCutStillFillTheClipboard() async throws {
        let fixture = try await makeFixture()
        let copy = await fixture.manager.handle(keyRequest(fixture, "cmd+c"))
        XCTAssertTrue(copy.ok, copy.error ?? "")
        XCTAssertEqual(fixture.recorder.events, [.readSelection])
        XCTAssertEqual(fixture.session.clipboard.get(), Self.selectedText)

        try fixture.session.clipboard.set(Self.clipboardText)
        let cut = await fixture.manager.handle(keyRequest(fixture, "cmd+x"))
        XCTAssertTrue(cut.ok, cut.error ?? "")
        XCTAssertEqual(fixture.recorder.events, [
            .readSelection,
            .readSelection, .key("rawKeyDown Backspace"), .key("keyUp Backspace"), .readSelection,
        ])
        XCTAssertEqual(fixture.session.clipboard.get(), Self.selectedText)
    }

    /// Neighbouring refusals keep their own reasons.
    func testOtherKeysKeepTheirExistingAnswers() async throws {
        let fixture = try await makeFixture()
        var half = keyRequest(fixture, "a", action: "down")
        half.web = true
        let ordinary = await fixture.manager.handle(half)
        XCTAssertEqual(ordinary.errorCode, "unsupported_target", ordinary.error ?? "")

        var shifted = keyRequest(fixture, "cmd+shift+v")
        shifted.web = true
        let variant = await fixture.manager.handle(shifted)
        XCTAssertEqual(variant.errorCode, "unsupported_target", variant.error ?? "")

        let mixed = await fixture.manager.handle(
            keyRequest(fixture, "cmd+v", action: "down", holdMs: 200))
        XCTAssertEqual(mixed.errorCode, "bad_request")
        XCTAssertTrue(mixed.error?.contains("hold_ms applies to a tap") == true, mixed.error ?? "")
        XCTAssertEqual(fixture.recorder.events, [])
    }
}
