import ApplicationServices
import CoreGraphics
import ObjectiveC
import XCTest
@testable import SpaceOKit

private extension SessionWindowDriver {
    /// Used only when the sources have no replaceable drag, so this file also builds against the
    /// code from before the fix and can show the bug there. The real initializer always wins.
    @_disfavoredOverload
    init(windows: @escaping @Sendable (pid_t) -> [SpaceOKit.WindowRef],
         userDisplayBounds: @escaping @Sendable () -> CGRect?,
         move: @escaping @Sendable (SpaceOKit.WindowRef, CGRect) -> Void,
         liveBounds: @escaping @Sendable (CGWindowID) -> CGRect?,
         liveOwnerPID: @escaping @Sendable (CGWindowID) -> pid_t?,
         focusedWindow: @escaping @Sendable (pid_t) -> FocusedWindowObservation?,
         drag: @escaping @Sendable (SpaceOKit.WindowRef, CGPoint, CGPoint, MouseButton, CGEventFlags, Double?) throws -> Void) {
        self.init(windows: windows, userDisplayBounds: userDisplayBounds, move: move,
                  liveBounds: liveBounds, liveOwnerPID: liveOwnerPID, focusedWindow: focusedWindow)
    }
}

/// `drag` takes its start and its end as coordinates or as an element, in any combination.
///
/// These drive `SessionManager.handle` the way a socket client does, because the argument
/// translation was already right when coordinates-to-element failed: the daemon resolved the
/// element and then lost the point before the drag. No real input, window or display is involved.
final class DragDestinationTests: XCTestCase {

    private final class DisplayBacking: StageDisplayBacking, @unchecked Sendable {
        let displayID: CGDirectDisplayID = 92_480
        let bounds = CGRect(x: 0, y: 0, width: 1280, height: 800)
        private let lock = NSLock()
        private var attached = true
        var valid: Bool { lock.withLock { attached } }
        func invalidate() { lock.withLock { attached = false } }
    }

    private struct NativeDrag: Equatable {
        var windowID: CGWindowID
        var from: CGPoint
        var to: CGPoint
    }

    private struct PageEvent: Equatable {
        var type: String
        var point: CGPoint
    }

    /// Everything either route tried to deliver, plus the bounds the fake WindowServer reports.
    private final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var native: [NativeDrag] = []
        private var page: [PageEvent] = []
        private var bounds: CGRect? = DragDestinationTests.windowFrame
        private var focused: CGWindowID?
        var nativeDrags: [NativeDrag] { lock.withLock { native } }
        var pageEvents: [PageEvent] { lock.withLock { page } }
        /// The press and the release, which are what decide where a page drag starts and ends.
        var pageEndpoints: [PageEvent] {
            pageEvents.filter { ["mousePressed", "mouseReleased"].contains($0.type) }
        }
        var windowBounds: CGRect? { lock.withLock { bounds } }
        /// The window the app says has its keyboard focus. Nil is an app that does not say.
        var focusedWindow: CGWindowID? {
            get { lock.withLock { focused } }
            set { lock.withLock { focused = newValue } }
        }
        func record(_ drag: NativeDrag) { lock.withLock { native.append(drag) } }
        func record(_ event: PageEvent) { lock.withLock { page.append(event) } }
        func loseWindowBounds() { lock.withLock { bounds = nil } }
        func moveWindowOffStage() { lock.withLock { bounds?.origin.x = -1 } }
    }

    private struct Fixture {
        let manager: SessionManager
        let session: AgentSession
        let recorder: Recorder
    }

    private static let windowID: CGWindowID = 4_242
    private static let secondWindowID: CGWindowID = 4_243
    private static let windowFrame = CGRect(x: 100, y: 50, width: 400, height: 300)
    /// Global frames; their centres are (20,20) and (230,170) inside the window.
    private static let nativeFrames = [
        CGRect(x: 110, y: 60, width: 20, height: 20),
        CGRect(x: 300, y: 200, width: 60, height: 40),
    ]
    /// Viewport centres of `w0` and `w1`.
    private static let pageCentres = [CGPoint(x: 70, y: 37), CGPoint(x: 240, y: 310)]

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

    private func makeFixture(coordinator: DisplayLifecycleCoordinator = .init(),
                             secondWindowFrame: CGRect? = nil) async throws -> Fixture {
        let recorder = Recorder()
        // The test process itself, so its identity is live without launching anything.
        let identity = try XCTUnwrap(ProcessIdentity.current(of: getpid()))
        let app = LaunchedApp(pid: identity.pid, identity: identity,
            bundleIdentifier: "dev.spaceo.drag-fixture", name: "fixture",
            url: URL(fileURLWithPath: "/fixture"), startedByUs: true,
            devToolsPort: nil, temporaryProfile: nil)
        let window = WindowRef(windowID: Self.windowID, pid: identity.pid, title: "fixture",
                               frame: Self.windowFrame)
        let second = secondWindowFrame.map {
            WindowRef(windowID: Self.secondWindowID, pid: identity.pid, title: "second", frame: $0)
        }
        let driver = SessionWindowDriver(
            windows: { _ in [window] + (second.map { [$0] } ?? []) }, userDisplayBounds: { nil }, move: { _, _ in },
            liveBounds: { $0 == second?.windowID ? second?.frame : recorder.windowBounds },
            liveOwnerPID: { _ in identity.pid },
            focusedWindow: { _ in
                recorder.focusedWindow.map { FocusedWindowObservation(windowID: $0, modal: false) }
            },
            drag: { window, from, to, _, _, _ in
                recorder.record(NativeDrag(windowID: window.windowID, from: from, to: to))
            })
        let display = DisplayBacking()
        let stage = Stage(testingBacking: display,
                          onlineDisplayIDs: { display.valid ? [display.displayID] : [] },
                          coordinator: coordinator)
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
        let session = try await manager.create(name: "drag")
        addTeardownBlock { _ = try await manager.destroyAll(quitApps: false) }
        return Fixture(manager: manager, session: session, recorder: recorder)
    }

    /// Change state that only a real launch or a real accessibility walk fills in. The type is
    /// checked first, so a renamed or retyped property fails the test instead of the process.
    private func updateStored<Value>(_ name: String, of session: AgentSession, as type: Value.Type,
                                     _ update: (inout Value) throws -> Void) throws {
        let current = Mirror(reflecting: session).children.first { $0.label == name }?.value
        _ = try XCTUnwrap(current as? Value, "AgentSession.\(name) is not a \(type)")
        let variable = try XCTUnwrap(class_getInstanceVariable(AgentSession.self, name))
        try withExtendedLifetime(session) {
            let storage = Unmanaged.passUnretained(session).toOpaque()
                .advanced(by: ivar_getOffset(variable)).assumingMemoryBound(to: Value.self)
            try update(&storage.pointee)
        }
    }

    /// Bind a DevTools bridge to the fixture's window, which makes it a browser window.
    /// `pageFrame` is the browser window DevTools reports for the page.
    private func attachPage(to fixture: Fixture, otherPages: [String] = [], visible: Bool = true,
                            pageFrame: CGRect = DragDestinationTests.windowFrame) async throws {
        let server = try XCTUnwrap(ChromiumBridgeTests.FakeDevTools(behavior: .body { port in
            ChromiumBridgeTests.listing((["A"] + otherPages).map { (id: $0, title: $0) }, port: port)
        }))
        addTeardownBlock { server.stop() }
        let recorder = fixture.recorder
        let bridge = ChromiumBridge(port: server.port, commandExecutor: { method, params in
            if method == "Runtime.evaluate" {
                let expression = params["expression"] as? String ?? ""
                if expression == "document.visibilityState" {
                    return ["result": ["value": visible ? "visible" : "hidden"]]
                }
                let index = Self.pageCentres.indices.first {
                    expression == ChromiumObservation.center(index: $0)
                }
                let value = index.map {
                    "{\"x\":\(Self.pageCentres[$0].x),\"y\":\(Self.pageCentres[$0].y)}"
                }
                return ["result": ["value": value ?? "missing"]]
            }
            if method == "Browser.getWindowForTarget" {
                return ["windowId": 1, "bounds": [
                    "left": Int(pageFrame.minX), "top": Int(pageFrame.minY),
                    "width": Int(pageFrame.width), "height": Int(pageFrame.height),
                ]]
            }
            if method == "Input.insertText" {
                XCTAssertEqual(params["text"] as? String, "fixture")
                recorder.record(PageEvent(type: method, point: .zero))
                return [:]
            }
            XCTAssertEqual(method, "Input.dispatchMouseEvent")
            recorder.record(PageEvent(
                type: params["type"] as? String ?? "",
                point: CGPoint(x: params["x"] as? Double ?? .nan, y: params["y"] as? Double ?? .nan)))
            return [:]
        })
        try await bridge.attach(toTargetID: "A")
        try updateStored("bridges", of: fixture.session, as: [pid_t: ChromiumBridge].self) {
            $0[getpid()] = bridge
        }
        XCTAssertTrue(fixture.session.webBridge(for: getpid()) === bridge)
    }

    /// Stand in for the screen read that hands an agent its element indices.
    private func readScreen(_ fixture: Fixture) throws {
        // Discovering a window expires indices read before it, so discover it first.
        _ = try fixture.session.refreshWindowsChecked()
        let identity = try XCTUnwrap(ProcessIdentity.current(of: getpid()))
        let nodes = Self.nativeFrames.enumerated().map { index, frame in
            AXNode(index: index, role: "AXButton", label: "element \(index)", frame: frame,
                   actions: ["AXPress"], depth: 1, enabled: true)
        }
        let element = AXUIElementCreateApplication(getpid())
        try updateStored("axSnapshotCache", of: fixture.session, as: AXSnapshotCache.self) {
            try $0.store(AXSnapshot(
                pid: identity.pid, windowID: Self.windowID, processIdentity: identity,
                generation: $0.generation, nodes: nodes, elements: [0: element, 1: element]))
        }
        XCTAssertEqual(fixture.session.lastSnapshot?.nodes.count, nodes.count)
    }

    private func drag(_ fixture: Fixture, _ configure: (inout Request) -> Void) async -> Response {
        var request = Request(cmd: "drag")
        request.session = fixture.session.id
        request.window = Self.windowID
        configure(&request)
        return await fixture.manager.handle(request)
    }

    private func press(_ x: Double, _ y: Double) -> PageEvent {
        PageEvent(type: "mousePressed", point: CGPoint(x: x, y: y))
    }

    private func release(_ x: Double, _ y: Double) -> PageEvent {
        PageEvent(type: "mouseReleased", point: CGPoint(x: x, y: y))
    }

    // MARK: - Coordinates to element

    func testNativeDragFromCoordinatesEndsAtTheElement() async throws {
        let fixture = try await makeFixture()
        try readScreen(fixture)
        let response = await drag(fixture) { $0.x = 10; $0.y = 20; $0.toElement = "1" }
        XCTAssertTrue(response.ok, response.error ?? "")
        XCTAssertEqual(fixture.recorder.nativeDrags, [
            NativeDrag(windowID: Self.windowID, from: CGPoint(x: 10, y: 20), to: CGPoint(x: 230, y: 170)),
        ])
        XCTAssertEqual(response.resolvedPoint,
                       ResolvedPoint(x: 10, y: 20, source: "coordinates", toX: 230, toY: 170))

        // The drag may have changed the window, so the index it used is spent.
        let repeated = await drag(fixture) { $0.x = 10; $0.y = 20; $0.toElement = "1" }
        XCTAssertFalse(repeated.ok)
        XCTAssertEqual(repeated.errorCode, "stale_snapshot")
        XCTAssertEqual(fixture.recorder.nativeDrags.count, 1)
    }

    func testBrowserDragFromCoordinatesEndsAtThePageElement() async throws {
        let fixture = try await makeFixture()
        try await attachPage(to: fixture)
        let response = await drag(fixture) {
            $0.x = 12; $0.y = 34; $0.web = true; $0.toElement = "w1"
        }
        XCTAssertTrue(response.ok, response.error ?? "")
        XCTAssertEqual(fixture.recorder.pageEndpoints, [press(12, 34), release(240, 310)])
        XCTAssertEqual(response.resolvedPoint,
                       ResolvedPoint(x: 12, y: 34, source: "coordinates", toX: 240, toY: 310))
        XCTAssertEqual(fixture.recorder.nativeDrags, [])
    }

    // MARK: - Refusals

    /// A window point and a page point are different coordinate spaces; one drag cannot mix them.
    func testMixedCoordinateSpacesAreRefusedBeforeAnyInput() async throws {
        let fixture = try await makeFixture()
        try await attachPage(to: fixture)

        try readScreen(fixture)
        let pageToNative = await drag(fixture) {
            $0.x = 12; $0.y = 34; $0.web = true; $0.toElement = "1"
        }
        XCTAssertFalse(pageToNative.ok)
        XCTAssertEqual(pageToNative.errorCode, "bad_request")
        XCTAssertTrue(pageToNative.error?.contains("to_element is a native element") == true,
                      pageToNative.error ?? "")

        let windowToPage = await drag(fixture) { $0.x = 12; $0.y = 34; $0.toElement = "w1" }
        XCTAssertFalse(windowToPage.ok)
        XCTAssertEqual(windowToPage.errorCode, "bad_request")
        XCTAssertTrue(windowToPage.error?.contains("to_element is a web reference") == true,
                      windowToPage.error ?? "")

        XCTAssertEqual(fixture.recorder.pageEvents, [])
        XCTAssertEqual(fixture.recorder.nativeDrags, [])
    }

    func testElementInAWindowWithoutBoundsIsRefusedBeforeAnyInput() async throws {
        let fixture = try await makeFixture()
        try readScreen(fixture)
        fixture.recorder.loseWindowBounds()
        let response = await drag(fixture) { $0.x = 10; $0.y = 20; $0.toElement = "1" }
        XCTAssertFalse(response.ok)
        XCTAssertTrue(response.error?.contains("no bounds for window \(Self.windowID)") == true,
                      response.error ?? "")
        XCTAssertEqual(fixture.recorder.nativeDrags, [])
    }

    // MARK: - The forms that already worked

    func testNativeDragsBetweenMatchingFormsAreUnchanged() async throws {
        let fixture = try await makeFixture()
        try readScreen(fixture)
        let elements = await drag(fixture) { $0.fromElement = "0"; $0.toElement = "1" }
        XCTAssertTrue(elements.ok, elements.error ?? "")
        XCTAssertEqual(elements.resolvedPoint,
            ResolvedPoint(x: 20, y: 20, source: "element", element: "0", toX: 230, toY: 170))
        let points = await drag(fixture) { $0.x = 10; $0.y = 20; $0.toX = 30; $0.toY = 40 }
        XCTAssertTrue(points.ok, points.error ?? "")
        XCTAssertEqual(points.resolvedPoint,
            ResolvedPoint(x: 10, y: 20, source: "coordinates", toX: 30, toY: 40))
        XCTAssertEqual(fixture.recorder.nativeDrags, [
            NativeDrag(windowID: Self.windowID, from: CGPoint(x: 20, y: 20), to: CGPoint(x: 230, y: 170)),
            NativeDrag(windowID: Self.windowID, from: CGPoint(x: 10, y: 20), to: CGPoint(x: 30, y: 40)),
        ])
    }

    func testBrowserDragsBetweenMatchingFormsAreUnchanged() async throws {
        let fixture = try await makeFixture()
        try await attachPage(to: fixture)
        let elements = await drag(fixture) { $0.fromElement = "w0"; $0.toElement = "w1" }
        XCTAssertTrue(elements.ok, elements.error ?? "")
        let points = await drag(fixture) {
            $0.x = 12; $0.y = 34; $0.web = true; $0.toX = 56; $0.toY = 78
        }
        XCTAssertTrue(points.ok, points.error ?? "")
        XCTAssertEqual(fixture.recorder.pageEndpoints,
                       [press(70, 37), release(240, 310), press(12, 34), release(56, 78)])
        XCTAssertEqual(fixture.recorder.nativeDrags, [])
    }
}

// Reuse the fake WindowServer and attached page to exercise the clipboard broker without input.
extension DragDestinationTests {
    func testPasteCannotUseCachedTileWhenDisplayQueryDefers() async throws {
        let coordinator = DisplayLifecycleCoordinator()
        let fixture = try await makeFixture(coordinator: coordinator)
        let window = try fixture.session.resolveWindow(Self.windowID)
        var request = Request(cmd: "clipboard.get")
        request.session = fixture.session.id
        request.operatorScope = true
        request.pid = window.pid
        request.window = window.windowID
        let started = expectation(description: "Another operation owns the display worker")
        let unblock = DispatchSemaphore(value: 0)
        defer { unblock.signal() }
        // Wait for it to start: on a busy machine a short deadline can pass first, and the
        // coordinator then skips the operation and leaves the worker idle.
        DispatchQueue.global().async {
            try? coordinator.perform(timeout: 30) { _ in
                started.fulfill()
                unblock.wait()
            }
        }
        await fulfillment(of: [started], timeout: 10)
        let result = await fixture.manager.handle(request)
        XCTAssertFalse(result.ok, "A cached tile cannot establish current containment")
    }

    func testAgentWebPasteUsesSelectedPageWithExplicitWindow() async throws {
        let fixture = try await makeFixture()
        try await attachPage(to: fixture)
        let window = try fixture.session.resolveWindow(Self.windowID)
        try fixture.session.clipboard.set("fixture")
        var request = Request(cmd: "key")
        request.window = window.windowID
        request.web = true
        request.session = fixture.session.id
        request.key = "cmd+v"
        let response = await fixture.manager.handle(request)
        XCTAssertTrue(response.ok, response.error ?? "")
        XCTAssertEqual(fixture.recorder.pageEvents.map(\.type), ["Input.insertText"])
    }

    func testAgentPasteAutomaticallyUsesAttachedPageWithExplicitWindow() async throws {
        let fixture = try await makeFixture()
        try await attachPage(to: fixture)
        let window = try fixture.session.resolveWindow(Self.windowID)
        try fixture.session.clipboard.set("fixture")
        var request = Request(cmd: "key")
        request.window = window.windowID
        request.session = fixture.session.id
        request.key = "cmd+v"
        let response = await fixture.manager.handle(request)
        XCTAssertTrue(response.ok, response.error ?? "")
        XCTAssertEqual(fixture.recorder.pageEvents.map(\.type), ["Input.insertText"])
    }

    func testAgentPasteStillReachesAWindowThatExtendsPastItsTile() async throws {
        let fixture = try await makeFixture()
        try await attachPage(to: fixture)
        fixture.recorder.moveWindowOffStage()
        try fixture.session.clipboard.set("fixture")
        var request = Request(cmd: "key")
        request.window = Self.windowID
        request.session = fixture.session.id
        request.key = "cmd+v"
        let response = await fixture.manager.handle(request)
        XCTAssertTrue(response.ok, response.error ?? "")
        XCTAssertEqual(fixture.recorder.pageEvents.map(\.type), ["Input.insertText"])
    }

    /// The requests Viewer sends for one paste, up to delivery. Stops at the first failure.
    private func viewerPaste(_ fixture: Fixture, into window: CGWindowID) async throws -> Response {
        try fixture.session.refreshWindowsChecked()
        var request = Request(cmd: "clipboard.get")
        request.session = fixture.session.id
        request.operatorScope = true
        request.window = window
        request.pid = getpid()
        var response = await fixture.manager.handle(request)
        guard response.ok else { return response }
        request.cmd = "clipboard.set"
        request.text = "fixture"
        response = await fixture.manager.handle(request)
        guard response.ok else { return response }
        request.cmd = "key"
        request.text = nil
        request.key = "cmd+v"
        return await fixture.manager.handle(request)
    }

    func testViewerPasteReachesTheOnlyPageInTheOnlyBrowserWindow() async throws {
        let fixture = try await makeFixture()
        try await attachPage(to: fixture, visible: false, pageFrame: .zero)
        let response = try await viewerPaste(fixture, into: Self.windowID)
        XCTAssertTrue(response.ok, response.error ?? "")
        XCTAssertEqual(response.paste?.insertedVia, "devtools")
        XCTAssertEqual(fixture.recorder.pageEvents.map(\.type), ["Input.insertText"])
    }

    func testViewerPasteReachesOnlyTheTabShowingInTheBrowserWindow() async throws {
        for visible in [true, false] {
            let fixture = try await makeFixture()
            try await attachPage(to: fixture, otherPages: ["B"], visible: visible)
            let response = try await viewerPaste(fixture, into: Self.windowID)
            XCTAssertEqual(response.ok, visible, response.error ?? "")
            XCTAssertEqual(fixture.recorder.pageEvents.count, visible ? 1 : 0)
            _ = try await fixture.manager.destroyAll(quitApps: false)
        }
    }

    func testViewerPasteFollowsTheClickedBrowserWindow() async throws {
        let fixture = try await makeFixture(secondWindowFrame: CGRect(x: 600, y: 50, width: 400, height: 300))
        try await attachPage(to: fixture, otherPages: ["B"])
        let other = try await viewerPaste(fixture, into: Self.secondWindowID)
        XCTAssertFalse(other.ok, "The attached page is in the first window")
        XCTAssertTrue(fixture.recorder.pageEvents.isEmpty)
        let clicked = try await viewerPaste(fixture, into: Self.windowID)
        XCTAssertTrue(clicked.ok, clicked.error ?? "")
        XCTAssertEqual(fixture.recorder.pageEvents.map(\.type), ["Input.insertText"])
    }

    func testViewerPasteRefusesBrowserWindowsWithTheSameFrame() async throws {
        let fixture = try await makeFixture(secondWindowFrame: Self.windowFrame)
        try await attachPage(to: fixture, otherPages: ["B"])
        let response = try await viewerPaste(fixture, into: Self.windowID)
        XCTAssertFalse(response.ok, "Two windows match the page")
        XCTAssertTrue(fixture.recorder.pageEvents.isEmpty)
    }

    /// The person pressed ⌘N after clicking: keys go to the second window, so text meant for
    /// it must not land in the first, and the daemon must not pull focus back there.
    func testViewerPasteRefusesAWindowTheAppHasMovedFocusAwayFrom() async throws {
        for browser in [true, false] {
            let fixture = try await makeFixture(secondWindowFrame: CGRect(x: 600, y: 50, width: 400, height: 300))
            if browser { try await attachPage(to: fixture) }
            fixture.recorder.focusedWindow = Self.secondWindowID
            let moved = try await viewerPaste(fixture, into: Self.windowID)
            XCTAssertFalse(moved.ok)
            XCTAssertTrue(moved.error?.contains("lost focus") == true, moved.error ?? "")
            XCTAssertTrue(fixture.recorder.pageEvents.isEmpty)
            if browser {
                fixture.recorder.focusedWindow = Self.windowID
                let returned = try await viewerPaste(fixture, into: Self.windowID)
                XCTAssertTrue(returned.ok, returned.error ?? "")
                XCTAssertEqual(fixture.recorder.pageEvents.map(\.type), ["Input.insertText"])
            }
            _ = try await fixture.manager.destroyAll(quitApps: false)
        }
    }

    func testViewerStageKeepsAgentClipboardIntactEvenWithoutRestore() async throws {
        let fixture = try await makeFixture()
        let window = try fixture.session.resolveWindow(Self.windowID)
        try fixture.session.clipboard.set("original")
        var stage = Request(cmd: "clipboard.set")
        stage.session = fixture.session.id
        stage.operatorScope = true
        stage.window = window.windowID
        stage.pid = window.pid
        stage.text = "private"
        let staged = await fixture.manager.handle(stage)
        XCTAssertTrue(staged.ok, staged.error ?? "")

        // A slow delivery can outlast both client requests. No restore reaches the daemon.
        var read = Request(cmd: "clipboard.get")
        read.session = fixture.session.id
        read.operatorScope = true
        let result = await fixture.manager.handle(read)
        XCTAssertEqual(result.value, "original")
    }

    func testWindowScopedClipboardRejectsLostBoundsBeforeStaging() async throws {
        let fixture = try await makeFixture()
        let window = try fixture.session.resolveWindow(Self.windowID)
        var request = Request(cmd: "clipboard.get")
        request.session = fixture.session.id
        request.operatorScope = true
        request.pid = window.pid
        request.window = window.windowID
        let ready = await fixture.manager.handle(request)
        XCTAssertTrue(ready.ok, ready.error ?? "")
        let wire = try XCTUnwrap(JSONSerialization.jsonObject(with: Wire.encoder.encode(ready)) as? [String: Any])
        XCTAssertEqual(wire["validatedPasteWindow"] as? UInt32, window.windowID)
        XCTAssertEqual(wire["validatedPastePID"] as? Int32, window.pid)
        fixture.recorder.moveWindowOffStage()
        let escaped = await fixture.manager.handle(request)
        XCTAssertFalse(escaped.ok, "Even a partially escaped window must fail the preflight")
        fixture.recorder.loseWindowBounds()
        request.cmd = "clipboard.set"
        request.text = "fixture"
        let staged = await fixture.manager.handle(request)
        XCTAssertFalse(staged.ok)
        XCTAssertTrue(fixture.session.clipboard.isEmpty)
    }
}
