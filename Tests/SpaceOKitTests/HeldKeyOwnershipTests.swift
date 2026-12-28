import CoreGraphics
import XCTest
@testable import SpaceOKit

private extension SessionWindowDriver {
    /// Used only when the sources have no replaceable key delivery, so this file also builds
    /// against the code from before the fix and can show the bug there. The real initializer
    /// always wins.
    @_disfavoredOverload
    init(windows: @escaping @Sendable (pid_t) -> [SpaceOKit.WindowRef],
         userDisplayBounds: @escaping @Sendable () -> CGRect?,
         move: @escaping @Sendable (SpaceOKit.WindowRef, CGRect) -> Void,
         liveBounds: @escaping @Sendable (CGWindowID) -> CGRect?,
         liveOwnerPID: @escaping @Sendable (CGWindowID) -> pid_t?,
         prepareForKeys: @escaping @Sendable (SpaceOKit.WindowRef) throws -> Void,
         keyEvent: @escaping @Sendable (KeyCombo, Bool, pid_t) throws -> Void) {
        self.init(windows: windows, userDisplayBounds: userDisplayBounds, move: move,
                  liveBounds: liveBounds, liveOwnerPID: liveOwnerPID)
    }
}

/// A held key belongs to the app that received the press. Only a release sent to that app ends it;
/// anything else must leave the record for the watchdog and teardown.
///
/// These drive `SessionManager.handle` the way a socket client does. Key delivery is a recorder, so
/// no input event is created or posted. The two apps are idle `/bin/sleep` children, because a held
/// key is tied to a live process and one test needs that process to exit.
final class HeldKeyOwnershipTests: XCTestCase {

    private final class DisplayBacking: StageDisplayBacking, @unchecked Sendable {
        let displayID: CGDirectDisplayID = 92_482
        let bounds = CGRect(x: 0, y: 0, width: 1280, height: 800)
        private let lock = NSLock()
        private var attached = true
        var valid: Bool { lock.withLock { attached } }
        func invalidate() { lock.withLock { attached = false } }
    }

    private struct KeyEvent: Equatable {
        let keyCode: CGKeyCode
        let down: Bool
        let pid: pid_t
    }

    /// Every key event SpaceO tried to deliver, and where.
    private final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var recorded: [KeyEvent] = []
        var events: [KeyEvent] { lock.withLock { recorded } }
        func record(_ event: KeyEvent) { lock.withLock { recorded.append(event) } }
    }

    private struct App {
        let process: Process
        let window: SpaceOKit.WindowRef
        var pid: pid_t { process.processIdentifier }
    }

    private struct Fixture {
        let manager: SessionManager
        let session: AgentSession
        let first: App
        let second: App
        let recorder: Recorder
    }

    private static let watchdog = AgentSession.heldKeyWatchdogSeconds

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

    private func launchApp(windowID: CGWindowID, x: CGFloat) throws -> App {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sleep")
        process.arguments = ["120"]
        try process.run()
        addTeardownBlock { Self.stop(process) }
        return App(process: process, window: SpaceOKit.WindowRef(
            windowID: windowID, pid: process.processIdentifier, title: "fixture",
            frame: CGRect(x: x, y: 50, width: 400, height: 300)))
    }

    private static func stop(_ process: Process) {
        if process.isRunning { process.terminate() }
        process.waitUntilExit()
    }

    private func makeFixture() async throws -> Fixture {
        let first = try launchApp(windowID: 4_000_000_101, x: 100)
        let second = try launchApp(windowID: 4_000_000_102, x: 600)
        let windows = [first.window, second.window]
        let apps = try windows.map { window in
            LaunchedApp(pid: window.pid, identity: try XCTUnwrap(ProcessIdentity.current(of: window.pid)),
                bundleIdentifier: "dev.spaceo.held-key-fixture", name: "fixture",
                url: URL(fileURLWithPath: "/fixture"), startedByUs: true,
                devToolsPort: nil, temporaryProfile: nil)
        }
        let recorder = Recorder()
        let driver = SessionWindowDriver(
            windows: { pid in windows.filter { $0.pid == pid } },
            userDisplayBounds: { nil }, move: { _, _ in },
            liveBounds: { id in windows.first { $0.windowID == id }?.frame },
            liveOwnerPID: { id in windows.first { $0.windowID == id }?.pid },
            prepareForKeys: { _ in },
            keyEvent: { combo, down, pid in
                recorder.record(KeyEvent(keyCode: combo.keyCode, down: down, pid: pid))
            })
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
                initialApps: apps)
        })
        let session = try await manager.create(name: "held-keys")
        addTeardownBlock { _ = try await manager.destroyAll(quitApps: false) }
        return Fixture(manager: manager, session: session, first: first, second: second,
                       recorder: recorder)
    }

    @discardableResult
    private func send(_ key: String, _ action: String, to app: App, in fixture: Fixture,
                      file: StaticString = #filePath, line: UInt = #line) async -> Response {
        var request = Request(cmd: "key")
        request.session = fixture.session.id
        request.window = app.window.windowID
        request.key = key
        request.keyAction = action
        let response = await fixture.manager.handle(request)
        XCTAssertTrue(response.ok, "\(key) \(action): \(response.error ?? "")", file: file, line: line)
        return response
    }

    /// `a` going down or up in `app`.
    private func a(_ down: Bool, _ app: App) -> KeyEvent {
        KeyEvent(keyCode: 0, down: down, pid: app.pid)
    }

    // MARK: - A release sent elsewhere

    func testReleasingInAnotherAppKeepsTheKeyHeldForTheWatchdog() async throws {
        let fixture = try await makeFixture()
        await send("a", "down", to: fixture.first, in: fixture)
        let misdirected = await send("a", "up", to: fixture.second, in: fixture)

        XCTAssertEqual(misdirected.message, "key a up; held: a")
        XCTAssertEqual(fixture.session.heldKeyNames, ["a"])
        XCTAssertEqual(fixture.session.releaseStaleHeldKeys(), [], "not stale yet")
        XCTAssertEqual(fixture.session.releaseStaleHeldKeys(now: Date() + Self.watchdog + 1), ["a"])
        XCTAssertEqual(fixture.session.heldKeyNames, [])
        XCTAssertEqual(fixture.recorder.events,
                       [a(true, fixture.first), a(false, fixture.second), a(false, fixture.first)])
    }

    func testTeardownReleasesAKeyWhoseReleaseWentElsewhere() async throws {
        let fixture = try await makeFixture()
        await send("a", "down", to: fixture.first, in: fixture)
        await send("a", "up", to: fixture.second, in: fixture)
        XCTAssertEqual(fixture.session.heldKeyNames, ["a"])

        var destroy = Request(cmd: "session.destroy")
        destroy.session = fixture.session.id
        destroy.quitApps = false
        // The fake windows never leave the display, so the destroy itself reports as incomplete.
        _ = await fixture.manager.handle(destroy)
        XCTAssertEqual(fixture.session.heldKeyNames, [])
        XCTAssertEqual(fixture.recorder.events,
                       [a(true, fixture.first), a(false, fixture.second), a(false, fixture.first)])
    }

    func testTheOriginalAppCanStillReleaseItsKey() async throws {
        let fixture = try await makeFixture()
        await send("a", "down", to: fixture.first, in: fixture)
        await send("a", "up", to: fixture.second, in: fixture)
        XCTAssertEqual(fixture.session.heldKeyNames, ["a"])
        await send("a", "up", to: fixture.first, in: fixture)
        XCTAssertEqual(fixture.session.heldKeyNames, [])
    }

    // MARK: - The same key in both apps

    func testBothAppsCanHoldTheSameKey() async throws {
        let fixture = try await makeFixture()
        await send("a", "down", to: fixture.first, in: fixture)
        await send("a", "down", to: fixture.second, in: fixture)
        XCTAssertEqual(fixture.session.heldKeyNames, ["a", "a"])

        await send("a", "up", to: fixture.second, in: fixture)
        XCTAssertEqual(fixture.session.heldKeyNames, ["a"])
        await send("a", "up", to: fixture.first, in: fixture)
        XCTAssertEqual(fixture.session.heldKeyNames, [])
    }

    func testTheWatchdogReleasesOnlyTheStalePress() async throws {
        let fixture = try await makeFixture()
        fixture.session.noteKeyDown(try KeyCombo.parse("a"), name: "a", pid: fixture.first.pid,
                                    at: Date() - Self.watchdog - 1)
        // The command that finds the stale press is itself a press of the same key elsewhere.
        fixture.session.noteKeyDown(try KeyCombo.parse("a"), name: "a", pid: fixture.second.pid)
        let response = await send("b", "up", to: fixture.second, in: fixture)

        XCTAssertEqual(response.releasedHeldKeys, ["a"])
        XCTAssertEqual(fixture.session.heldKeyNames, ["a"])
        XCTAssertEqual(fixture.recorder.events.first, a(false, fixture.first))
        await send("a", "up", to: fixture.second, in: fixture)
        XCTAssertEqual(fixture.session.heldKeyNames, [])
    }

    // MARK: - Key identity

    func testAnotherNameForTheSameKeyReleasesIt() async throws {
        let fixture = try await makeFixture()
        for (down, up) in [("enter", "return"), ("esc", "Escape"), ("shift+cmd+k", "command+shift+K")] {
            await send(down, "down", to: fixture.first, in: fixture)
            XCTAssertEqual(fixture.session.heldKeyNames, [down])
            await send(up, "up", to: fixture.first, in: fixture)
            XCTAssertEqual(fixture.session.heldKeyNames, [], "\(down) released as \(up)")
        }
    }

    func testOrdinaryHoldsAreUnchanged() async throws {
        let fixture = try await makeFixture()
        await send("a", "up", to: fixture.first, in: fixture)
        XCTAssertEqual(fixture.session.heldKeyNames, [], "an unmatched release still succeeds")

        await send("a", "down", to: fixture.first, in: fixture)
        await send("a", "down", to: fixture.first, in: fixture)
        XCTAssertEqual(fixture.session.heldKeyNames, ["a"], "a repeated press is one held key")

        await send("shift+a", "up", to: fixture.first, in: fixture)
        XCTAssertEqual(fixture.session.heldKeyNames, ["a"], "other modifiers are another key")
        await send("a", "up", to: fixture.first, in: fixture)
        XCTAssertEqual(fixture.session.heldKeyNames, [])
    }

    // MARK: - An app that has exited

    func testAKeyHeldInAnExitedAppIsForgottenWithoutARelease() async throws {
        let fixture = try await makeFixture()
        await send("a", "down", to: fixture.first, in: fixture)
        await send("b", "down", to: fixture.second, in: fixture)
        Self.stop(fixture.first.process)

        XCTAssertEqual(fixture.session.releaseStaleHeldKeys(force: true), ["b"])
        XCTAssertEqual(fixture.session.heldKeyNames, [])
        XCTAssertEqual(fixture.recorder.events.filter { !$0.down }.map(\.pid), [fixture.second.pid])
    }
}
