import XCTest
import CoreGraphics
@testable import SpaceOKit

final class DisplaySafetyTests: XCTestCase {
    private final class HealthCheckCount: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        var count: Int { lock.withLock { value } }
        private var paused = true
        func resume() { lock.withLock { paused = false } }
        func checkPause() throws {
            if lock.withLock({ value += 1; return paused }) {
                throw DisplayHostHealth.ReconfigurationSettlingRefusal(
                    underlyingError: .stageCreationFailed("swap_activity"))
            }
        }
        func refuse() throws {
            lock.withLock { value += 1 }
            throw SpaceOError.stageCreationFailed("injected sticky health failure")
        }
    }

    func testRuntimeJanitorStopsAfterHealthRefusalAndRetainsIdleDisplay() async throws {
        let health = HealthCheckCount()
        let backing = DisplayBacking(displayID: 90_081)
        let stage = Stage(testingBacking: backing, onlineDisplayIDs: { [backing.displayID] })
        let pool = DisplayPool(stageFactory: { _, _, _, _ in stage })
        let slot = try pool.allocate()
        XCTAssertTrue(pool.release(slot, retainEmpty: true))
        let manager = SessionManager(pool: pool, runJanitor: true,
            hostHealthCheck: { try health.refuse() },
            sessionFactory: { AgentSession(id: $0, slot: $1) })

        // Exercise the actual runtime timer; allow scheduling slack on a loaded test runner.
        let deadline = ContinuousClock.now.advanced(by: .seconds(8))
        while health.count == 0 && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        let running = await manager.janitorIsRunning
        XCTAssertFalse(running, "a sticky refusal must stop timed admission retries")
        XCTAssertEqual(health.count, 1)
        try await Task.sleep(for: .milliseconds(3_500))
        XCTAssertEqual(health.count, 1, "no automatic retry after the first refusal")
        XCTAssertEqual(pool.displayCount, 1)
        XCTAssertEqual(backing.invalidationCount, 0, "retain the display owner on failure")
        await manager.stopJanitor()
    }

    func testPageInsBetweenAttachmentAndSlotPublicationKeepTheOwnerForCleanup() async throws {
        for preset in ["shared", "exclusive"] {
            let backing = DisplayBacking(displayID: 90_083)
            let checks = HealthCheckCount()
            let stage = Stage(testingBacking: backing,
                onlineDisplayIDs: { backing.isAttached ? [backing.displayID] : [] },
                allocationHealthCheck: { try checks.checkPause() })
            let pool = DisplayPool(stageFactory: { _, _, _, _ in stage })
            let manager = SessionManager(pool: pool, runJanitor: false,
                sessionFactory: { AgentSession(id: $0, slot: $1) })
            var request = TestController.createRequest()
            request.preset = preset
            let refused = await manager.handle(request)
            XCTAssertEqual(refused.errorCode, "display_creation_failed")
            XCTAssertEqual(pool.displayCount, 1)
            XCTAssertEqual(pool.sessionCount, 0)
            XCTAssertEqual(backing.invalidationCount, 0)
            checks.resume()
            var stop = Request(cmd: "daemon.stop")
            stop.operatorScope = true
            let stopped = await manager.handle(stop)
            XCTAssertTrue(stopped.ok, stopped.error ?? "")
            XCTAssertEqual(pool.displayCount, 0)
            XCTAssertEqual(backing.invalidationCount, 1)
        }
    }

    func testTemporaryRefusalPreservesIdleCleanupAndShutdown() async throws {
        let backing = DisplayBacking(displayID: 90_082)
        let stage = Stage(testingBacking: backing, onlineDisplayIDs: { backing.isAttached ? [backing.displayID] : [] })
        let pool = DisplayPool(stageFactory: { _, _, _, _ in stage })
        let slot = try pool.allocate()
        XCTAssertTrue(pool.release(slot, retainEmpty: true))
        let checks = HealthCheckCount()
        let manager = SessionManager(pool: pool, runJanitor: false, idleDisplayGraceNanoseconds: 0,
            retainedIdleDisplayCount: 0, hostHealthCheck: { try checks.checkPause() },
            sessionFactory: { AgentSession(id: $0, slot: $1) })
        await manager.startJanitor()
        let admitted = await manager.admitJanitorPass()
        let running = await manager.janitorIsRunning
        XCTAssertFalse(admitted)
        XCTAssertTrue(running)
        var stop = Request(cmd: "daemon.stop")
        stop.operatorScope = true
        let refused = await manager.handle(stop)
        XCTAssertFalse(refused.ok)
        XCTAssertEqual(refused.errorCode, "display_creation_failed")
        let before = checks.count
        await manager.scheduleIdleDisplayRetirement()
        let deadline = ContinuousClock.now + .seconds(2)
        while checks.count == before, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertGreaterThan(checks.count, before)
        XCTAssertEqual(backing.invalidationCount, 0)
        checks.resume()
        let eligible = await manager.admitJanitorPass()
        XCTAssertTrue(eligible)
        let timeout = ContinuousClock.now + .seconds(8)
        while pool.displayCount != 0, ContinuousClock.now < timeout {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(pool.displayCount, 0)
        XCTAssertEqual(backing.invalidationCount, 1)
        let stopped = await manager.handle(stop)
        XCTAssertTrue(stopped.ok, stopped.error ?? "")
        await manager.stopJanitor()
    }

    func testJanitorAdmissionWithoutDisplaysSkipsHealthLikeTheScan() async {
        let health = HealthCheckCount()
        let manager = SessionManager(pool: DisplayPool(stageFactory: { _, _, _, _ in
            XCTFail("admission must not create a display")
            throw SpaceOError.stageCreationFailed("inert")
        }), runJanitor: false,
            hostHealthCheck: { try health.refuse() },
            sessionFactory: { AgentSession(id: $0, slot: $1) })
        let admitted = await manager.admitJanitorPass()
        XCTAssertTrue(admitted, "detached recovery needs no display health admission")
        XCTAssertEqual(health.count, 0)
    }

    private final class HealthSwitch: @unchecked Sendable {
        private let lock = NSLock()
        private var failed = false
        func trip() { lock.withLock { failed = true } }
        func check() throws {
            if lock.withLock({ failed }) { throw SpaceOError.stageCreationFailed("injected health failure") }
        }
    }

    func testBlockedSessionInventoryRemainsAvailableWithoutRefreshingGeometry() async throws {
        let health = HealthSwitch()
        let backing = DisplayBacking(displayID: 90_080)
        let stage = Stage(testingBacking: backing, onlineDisplayIDs: { [backing.displayID] })
        let pool = DisplayPool(stageFactory: { _, _, _, _ in stage })
        let manager = SessionManager(pool: pool, runJanitor: false,
            hostHealthCheck: { try health.check() }, sessionFactory: { AgentSession(id: $0, slot: $1) })
        let created = await manager.handle(TestController.createRequest())
        XCTAssertTrue(created.ok, created.error ?? "")
        health.trip()
        let inventory = await manager.handle(TestController.request("session.list"))
        XCTAssertTrue(inventory.ok, inventory.error ?? "")
        XCTAssertEqual(inventory.sessions?.count, 1)
        XCTAssertEqual(inventory.sessions?.first?.lifecycleReason, "host_health_blocked")
        XCTAssertEqual(inventory.sessions?.first?.width, 0)
        XCTAssertEqual(inventory.sessions?.first?.spaces, [])
        let destroyed = await manager.handle(TestController.request("session.destroy"))
        XCTAssertFalse(destroyed.ok)
        XCTAssertEqual(pool.sessionCount, 1)
        XCTAssertEqual(backing.invalidationCount, 0)
    }

    func testDefaultManagerKeepsOneIdleDisplayAndOperatorCanTrimIt() async throws {
        let backing = DisplayBacking(displayID: 90_050)
        let stage = Stage(testingBacking: backing, onlineDisplayIDs: { backing.isAttached ? [backing.displayID] : [] })
        var creations = 0
        let pool = DisplayPool(stageFactory: { _, _, _, _ in creations += 1; return stage })
        let manager = SessionManager(pool: pool, runJanitor: false,
            idleDisplayGraceNanoseconds: 1_000_000,
            sessionFactory: { AgentSession(id: $0, slot: $1) })
        for _ in 0..<3 {
            let created = await manager.handle(TestController.createRequest())
            XCTAssertTrue(created.ok, created.error ?? "")
            let destroyed = await manager.handle(TestController.request("session.destroy"))
            XCTAssertTrue(destroyed.ok, destroyed.error ?? "")
            try await Task.sleep(for: .milliseconds(20))
            XCTAssertEqual(pool.displayCount, 1)
            XCTAssertEqual(backing.invalidationCount, 0)
        }
        XCTAssertEqual(creations, 1)
        let refused = await manager.handle(Request(cmd: "pool.trim"))
        XCTAssertFalse(refused.ok)
        var trim = Request(cmd: "pool.trim")
        trim.operatorScope = true
        let trimmed = await manager.handle(trim)
        XCTAssertTrue(trimmed.ok, trimmed.error ?? "")
        XCTAssertEqual(pool.displayCount, 0)
        XCTAssertEqual(backing.invalidationCount, 1)
    }

    func testLastWarmDisplayExpiresWithoutAnOperator() async throws {
        let backing = DisplayBacking(displayID: 90_059)
        let stage = Stage(testingBacking: backing, onlineDisplayIDs: { backing.isAttached ? [backing.displayID] : [] })
        let pool = DisplayPool(stageFactory: { _, _, _, _ in stage })
        let manager = SessionManager(pool: pool, runJanitor: false,
            idleDisplayGraceNanoseconds: 1_000_000, idleRetentionNanoseconds: 50_000_000,
            sessionFactory: { AgentSession(id: $0, slot: $1) })
        let created = await manager.handle(TestController.createRequest())
        XCTAssertTrue(created.ok)
        let destroyed = await manager.handle(TestController.request("session.destroy"))
        XCTAssertTrue(destroyed.ok)
        let deadline = ContinuousClock.now + .seconds(2)
        while pool.displayCount != 0, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertEqual(pool.displayCount, 0)
        XCTAssertEqual(backing.invalidationCount, 1)
        let count = await manager.count
        XCTAssertEqual(count, 0)
    }

    func testTrimPreservesActiveReservationsAndHealthFailurePreservesAllOwners() async throws {
        var nextID: UInt32 = 90_060
        let pool = DisplayPool(stageFactory: { _, _, _, _ in
            nextID += 1
            let backing = DisplayBacking(displayID: nextID)
            return Stage(testingBacking: backing, onlineDisplayIDs: { backing.isAttached ? [backing.displayID] : [] })
        })
        let active = try pool.allocate()
        let idle = try pool.allocate()
        XCTAssertTrue(pool.release(idle, retainEmpty: true))
        let manager = SessionManager(pool: pool, runJanitor: false,
            hostHealthCheck: { throw SpaceOError.stageCreationFailed("injected unhealthy host") },
            sessionFactory: { AgentSession(id: $0, slot: $1) })
        for cmd in ["session.create", "session.destroy", "pool.trim", "pool.remove", "daemon.stop", "screenshot", "click"] {
            var request = Request(cmd: cmd)
            request.operatorScope = true
            let result = await manager.handle(request)
            XCTAssertFalse(result.ok, cmd)
            XCTAssertTrue(result.error?.contains("injected unhealthy host") == true, cmd)
        }
        for cmd in ["ping", "pool", "session.list"] {
            let result = await manager.handle(Request(cmd: cmd))
            XCTAssertTrue(result.ok, result.error ?? cmd)
        }
        XCTAssertEqual(pool.displayCount, 2)
        XCTAssertTrue(active.stage.isValid)
        XCTAssertTrue(idle.stage.isValid)
        XCTAssertTrue(pool.retireEmptyDisplays().isEmpty)
        XCTAssertEqual(pool.displayCount, 1)
        XCTAssertEqual(pool.sessionCount, 1)
        XCTAssertTrue(active.stage.isValid)
        XCTAssertFalse(idle.stage.isValid)
    }

    func testExclusiveReuseRequiresDimensionsNotJustArea() throws {
        var creations = 0
        let pool = DisplayPool(stageFactory: { _, _, _, _ in
            creations += 1
            return Stage(testingBacking: DisplayBacking(displayID: 90_070 + UInt32(creations)), onlineDisplayIDs: { [] })
        })
        let first = try pool.allocateExclusive(size: CGSize(width: 1920, height: 1080))
        XCTAssertTrue(pool.release(first, retainEmpty: true))
        let second = try pool.allocateExclusive(size: CGSize(width: 1080, height: 1920))
        XCTAssertEqual(creations, 2)
        XCTAssertNotEqual(first.stage.displayID, second.stage.displayID)
    }

    private final class DisplayBacking: StageDisplayBacking, @unchecked Sendable {
        let displayID: CGDirectDisplayID
        let bounds = CGRect(x: 2_000, y: 0, width: 1_280, height: 800)
        private let lock = NSLock()
        private var attached = true
        private var invalidations = 0

        init(displayID: CGDirectDisplayID) { self.displayID = displayID }

        var valid: Bool { lock.withLock { attached } }
        var isAttached: Bool { lock.withLock { attached } }
        var invalidationCount: Int { lock.withLock { invalidations } }

        func invalidate() {
            lock.withLock {
                invalidations += 1
                attached = false
            }
        }
    }

    private func userDisplay(
        id: CGDirectDisplayID = 1,
        active: Bool = true,
        main: Bool = true,
        bounds: CGRect = CGRect(x: 0, y: 0, width: 1_920, height: 1_080),
        modeWidth: Int? = nil,
        mirroredTo: CGDirectDisplayID = 0,
        refreshRate: Double = 60,
        mode: Bool = true
    ) -> Stage.UserDisplayConfiguration.Display {
        Stage.UserDisplayConfiguration.Display(
            id: id,
            active: active,
            main: main,
            bounds: bounds,
            pixelWidth: Int(bounds.width),
            pixelHeight: Int(bounds.height),
            rotation: 0,
            mirroredTo: mirroredTo,
            modeWidth: mode ? modeWidth ?? Int(bounds.width) : 0,
            modeHeight: mode ? Int(bounds.height) : 0,
            modePixelWidth: mode ? Int(bounds.width) : 0,
            modePixelHeight: mode ? Int(bounds.height) : 0,
            refreshRate: mode ? refreshRate : 0)
    }

    private func configuration(
        _ displays: [Stage.UserDisplayConfiguration.Display]
    ) -> Stage.UserDisplayConfiguration {
        Stage.UserDisplayConfiguration(displays: displays.sorted { $0.id < $1.id })
    }

    private func publicationFailure(
        active: Bool = true,
        spaces: [UInt64] = [200],
        activeSpace: UInt64 = 100,
        bounds: CGRect = CGRect(x: 1_920, y: 0, width: 1_280, height: 800),
        otherBounds: [(CGDirectDisplayID, CGRect)] = [
            (1, CGRect(x: 0, y: 0, width: 1_920, height: 1_080)),
        ],
        before: Stage.UserDisplayConfiguration? = nil,
        after: Stage.UserDisplayConfiguration? = nil
    ) -> String? {
        let baseline = before ?? configuration([userDisplay()])
        return Stage.publicationFailure(
            displayID: 90_001,
            bounds: bounds,
            activeDisplayIDs: active ? [90_001] : [],
            spaces: spaces,
            activeSpace: activeSpace,
            otherDisplayBounds: otherBounds,
            userConfigurationBefore: baseline,
            userConfigurationAfter: after ?? baseline)
    }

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

    func testHealthyPublishedDisplayIsAccepted() {
        XCTAssertNil(publicationFailure())
        // Touching an edge is not overlap and is the normal side-by-side arrangement.
        XCTAssertNil(publicationFailure(
            bounds: CGRect(x: 1_920, y: 0, width: 1_280, height: 800)))
    }

    func testCreationAdmissionRejectsUnsafeOrUnknownUserDisplays() {
        func failure(_ displays: [Stage.UserDisplayConfiguration.Display], foreign: [UInt32] = []) -> String? {
            Stage.admissionFailure(configuration: configuration(displays), foreignDisplayIDs: foreign)
        }
        XCTAssertNil(failure([userDisplay()]))
        XCTAssertNotNil(failure([]))
        XCTAssertNotNil(failure([userDisplay(active: false)]))
        XCTAssertNotNil(failure([userDisplay()], foreign: [99_222]))
        // An active display needs finite positive bounds, and some active display needs a mode.
        XCTAssertNotNil(failure([userDisplay(), userDisplay(id: 6, main: false, bounds: .zero)]))
        XCTAssertNotNil(failure([userDisplay(main: true, mode: false)]))
        XCTAssertNotNil(failure([userDisplay(), userDisplay(id: 6, main: false, modeWidth: 0)]))
    }

    /// #71: a Sidecar iPad is an active user display that publishes no CoreGraphics mode.
    func testActiveDisplayWithoutAnyModeIsAdmittedBesideAModedDisplay() {
        let sidecar = userDisplay(id: 6, main: false,
                                  bounds: CGRect(x: 1_920, y: 0, width: 1_366, height: 1_024), mode: false)
        let withSidecar = configuration([userDisplay(), sidecar])
        XCTAssertNil(Stage.admissionFailure(configuration: withSidecar, foreignDisplayIDs: []))
        XCTAssertNotNil(Stage.admissionFailure(configuration: withSidecar, foreignDisplayIDs: [99_222]))
        // Its missing mode is still part of the preserved topology: unchanged passes, a change refuses.
        XCTAssertNil(publicationFailure(before: withSidecar, after: withSidecar))
        let moved = configuration([userDisplay(), userDisplay(
            id: 6, main: false, bounds: CGRect(x: 3_200, y: 0, width: 1_366, height: 1_024), mode: false)])
        XCTAssertTrue(publicationFailure(before: withSidecar, after: moved)?
            .contains("user display 6 changed bounds") == true)
        let moded = configuration([userDisplay(), userDisplay(
            id: 6, main: false, bounds: CGRect(x: 1_920, y: 0, width: 1_366, height: 1_024))])
        XCTAssertTrue(publicationFailure(before: withSidecar, after: moded)?
            .contains("display mode") == true)
    }

    func testOnlyExactInsertionIsEligibleForSettledRollback() throws {
        let panel = userDisplay(bounds: CGRect(x: 0, y: 0, width: 1512, height: 982))
        let frame = CGRect(x: 1512, y: 0, width: 1920, height: 1080)
        func layout(_ x: CGFloat, _ y: CGFloat = -603, rate: Double = 60) -> Stage.UserDisplayConfiguration {
            configuration([panel, userDisplay(id: 2, main: false,
                bounds: CGRect(x: x, y: y, width: 2048, height: 1152), refreshRate: rate)])
        }
        let before = layout(1512), shifted = layout(3432)
        XCTAssertNil(Stage.admissionFailure(configuration: before, foreignDisplayIDs: []))
        XCTAssertTrue(shifted.displacedByInsertion(of: frame, from: before))
        for changed in [before, layout(3431), layout(3432, -602), layout(3432, rate: 120), configuration([panel])] {
            XCTAssertFalse(changed.displacedByInsertion(of: frame, from: before))
        }
        let key = try XCTUnwrap(before.fingerprint)
        XCTAssertNotNil(Stage.admissionFailure(configuration: before, rejectedLayout: key, foreignDisplayIDs: []))
        XCTAssertNil(Stage.admissionFailure(configuration: layout(-2048), rejectedLayout: key, foreignDisplayIDs: []))
        XCTAssertTrue(publicationFailure(before: before, after: shifted)?.contains("changed bounds") == true)
    }

    func testAPushInAnySingleDirectionIsEligibleForSettledRollback() {
        let size = CGSize(width: 1280, height: 800)
        let panel = userDisplay(bounds: CGRect(x: 0, y: 0, width: 1512, height: 982))
        func layout(_ origins: [CGPoint]) -> Stage.UserDisplayConfiguration {
            configuration([panel] + origins.enumerated().map { index, origin in
                userDisplay(id: UInt32(index + 2), main: false,
                            bounds: CGRect(origin: origin, size: CGSize(width: 2048, height: 1152)))
            })
        }
        // Where the virtual display landed, the monitor it covered, and the push that follows.
        let pushes: [(frame: CGPoint, monitor: CGPoint, dx: CGFloat, dy: CGFloat)] = [
            (CGPoint(x: 1512, y: 0), CGPoint(x: 1512, y: 0), 1280, 0),
            (CGPoint(x: -1280, y: 0), CGPoint(x: -2048, y: 0), -1280, 0),
            (CGPoint(x: 0, y: 982), CGPoint(x: 0, y: 982), 0, 800),
            (CGPoint(x: 0, y: -800), CGPoint(x: 0, y: -1152), 0, -800),
        ]
        for push in pushes {
            let frame = CGRect(origin: push.frame, size: size)
            func moved(_ dx: CGFloat, _ dy: CGFloat) -> CGPoint {
                CGPoint(x: push.monitor.x + dx, y: push.monitor.y + dy)
            }
            let before = layout([push.monitor])
            XCTAssertTrue(layout([moved(push.dx, push.dy)]).displacedByInsertion(of: frame, from: before))
            // A distance that is not the display's own extent, or a diagonal, is not a push.
            for (dx, dy) in [(push.dx + 1, push.dy), (push.dx, push.dy + 1), (push.dx * 2, push.dy * 2),
                             (push.dy, push.dx), (1280, 800)] {
                XCTAssertFalse(layout([moved(dx, dy)]).displacedByInsertion(of: frame, from: before))
            }
        }
        // Two monitors that moved in different directions were not moved by one insertion.
        let frame = CGRect(origin: CGPoint(x: 1512, y: 0), size: size)
        let before = layout([CGPoint(x: 1512, y: 0), CGPoint(x: -2048, y: 0)])
        XCTAssertFalse(layout([CGPoint(x: 2792, y: 0), CGPoint(x: -3328, y: 0)])
            .displacedByInsertion(of: frame, from: before))
    }

    func testARestoredLayoutIsRefusedWithoutAskingForARearrangement() throws {
        // The reported layout (#70): a MacBook with a monitor to the right of its panel.
        let layout = configuration([
            userDisplay(bounds: CGRect(x: 0, y: 0, width: 1512, height: 982)),
            userDisplay(id: 2, main: false, bounds: CGRect(x: 1512, y: -603, width: 2048, height: 1152)),
        ])
        let refusal = try XCTUnwrap(Stage.admissionFailure(
            configuration: layout, rejectedLayout: layout.fingerprint, foreignDisplayIDs: []))
        XCTAssertFalse(refusal.contains("System Settings"), refusal)
        XCTAssertFalse(refusal.lowercased().contains("change the arrangement"), refusal)
    }

    func testCheckedInventoryDistinguishesReadableEmptyFromFailure() throws {
        XCTAssertEqual(try Stage.validatedDisplayIDs(result: .success, buffer: [0, 0], count: 0), [])
        XCTAssertEqual(try Stage.validatedDisplayIDs(result: .success, buffer: [1, 0], count: 1), [1])
        XCTAssertThrowsError(try Stage.validatedDisplayIDs(result: .failure, buffer: [0, 0], count: 0))
        XCTAssertThrowsError(try Stage.validatedDisplayIDs(result: .success, buffer: [], count: 0))
        XCTAssertThrowsError(try Stage.validatedDisplayIDs(result: .success, buffer: [1], count: 1))
        XCTAssertThrowsError(try Stage.validatedDisplayIDs(result: .success, buffer: [1], count: 2))
        XCTAssertThrowsError(try Stage.validatedDisplayIDs(result: .success, buffer: [0, 0], count: 1))
        XCTAssertThrowsError(try Stage.validatedDisplayIDs(result: .success, buffer: [1, 1, 0], count: 2))
    }

    func testMirroredAndHighRefreshDisplaysAreAdmitted() {
        let mirrored = configuration([
            userDisplay(id: 1, active: false, mirroredTo: 2, refreshRate: 0),
            userDisplay(id: 2, mirroredTo: 1, refreshRate: 240),
        ])
        XCTAssertNil(Stage.admissionFailure(configuration: mirrored, foreignDisplayIDs: []))
        XCTAssertNil(Stage.admissionFailure(
            configuration: configuration([userDisplay(refreshRate: 240)]), foreignDisplayIDs: []))
        XCTAssertNotNil(Stage.admissionFailure(configuration: mirrored, foreignDisplayIDs: [99_222]))
        XCTAssertNotNil(Stage.admissionFailure(
            configuration: configuration([userDisplay(active: false, mirroredTo: 2)]),
            foreignDisplayIDs: []))
    }

    func testInactiveOverlappingOrSpacelessDisplayIsRefused() {
        XCTAssertTrue(publicationFailure(active: false)?.contains("inactive") == true)
        XCTAssertTrue(publicationFailure(spaces: [])?.contains("no managed Space") == true)
        XCTAssertTrue(publicationFailure(spaces: [100])?.contains("active Space") == true)
        XCTAssertTrue(publicationFailure(
            bounds: CGRect(x: 1_800, y: 0, width: 1_280, height: 800))?
            .contains("overlaps display 1") == true)
    }

    func testUserDisplayTopologyOrModeChangeIsRefused() {
        let before = configuration([userDisplay()])
        let moved = configuration([userDisplay(
            bounds: CGRect(x: 50, y: 0, width: 1_920, height: 1_080))])
        XCTAssertTrue(publicationFailure(before: before, after: moved)?
            .contains("changed bounds") == true)

        let missing = configuration([])
        XCTAssertTrue(publicationFailure(before: before, after: missing)?
            .contains("went offline") == true)
    }

    func testInactiveMirrorFollowerSyntheticModeDoesNotRejectAHealthyStage() {
        let before = configuration([
            userDisplay(
                id: 1, active: false, main: false, modeWidth: 1_920, mirroredTo: 2),
            userDisplay(id: 2),
        ])
        let after = configuration([
            userDisplay(
                id: 1, active: false, main: false, modeWidth: 3_840, mirroredTo: 2),
            userDisplay(id: 2),
        ])
        XCTAssertNil(publicationFailure(before: before, after: after))

        let activeModeChange = configuration([userDisplay(id: 2, modeWidth: 3_840)])
        XCTAssertTrue(publicationFailure(
            before: configuration([userDisplay(id: 2)]),
            after: activeModeChange)?.contains("display mode") == true)
    }

    func testLastSessionRetiresEveryDisplayAfterIdleGrace() async throws {
        let backing = DisplayBacking(displayID: 90_010)
        let stage = Stage(
            testingBacking: backing,
            onlineDisplayIDs: { backing.isAttached ? [backing.displayID] : [] })
        let pool = DisplayPool(
            stageFactory: { _, _, _, _ in stage },
            stageRetirer: { $0.invalidate(waitingForRemoval: 0) })
        let manager = SessionManager(
            pool: pool,
            runJanitor: false,
            idleDisplayGraceNanoseconds: 5_000_000,
            retainedIdleDisplayCount: 0,
            sessionFactory: { AgentSession(id: $0, slot: $1) })

        let created = await manager.handle(TestController.createRequest())
        XCTAssertTrue(created.ok, created.error ?? "")
        let destroyed = await manager.handle(TestController.request("session.destroy"))
        XCTAssertTrue(destroyed.ok, destroyed.error ?? "")

        let deadline = ContinuousClock.now + .seconds(1)
        while await manager.displayCount != 0, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        let finalDisplayCount = await manager.displayCount
        XCTAssertEqual(finalDisplayCount, 0)
        XCTAssertFalse(backing.isAttached)
        XCTAssertEqual(backing.invalidationCount, 1)
    }

    func testExclusiveAllocationReusesAnIdleDisplayOfTheSameSize() throws {
        let backing = DisplayBacking(displayID: 90_020)
        let stage = Stage(
            testingBacking: backing,
            onlineDisplayIDs: { backing.isAttached ? [backing.displayID] : [] })
        var built = 0
        let pool = DisplayPool(
            stageFactory: { _, _, _, _ in built += 1; return stage },
            stageRetirer: { $0.invalidate(waitingForRemoval: 0) })
        let size = CGSize(width: 1_920, height: 1_080)

        let first = try pool.allocateExclusive(size: size)
        XCTAssertTrue(pool.release(first, retainEmpty: true))
        _ = try pool.allocateExclusive(size: size)
        XCTAssertEqual(built, 1, "the idle display is handed out again, not rebuilt")
        XCTAssertEqual(pool.displayCount, 1)

        _ = try pool.allocateExclusive(size: CGSize(width: 2_560, height: 1_440))
        XCTAssertEqual(built, 2, "a different size is a different display")
    }

    func testPoolRemoveEndsTheDisplaysSessionsAndRetiresIt() async throws {
        let backing = DisplayBacking(displayID: 90_021)
        let stage = Stage(
            testingBacking: backing,
            onlineDisplayIDs: { backing.isAttached ? [backing.displayID] : [] })
        let pool = DisplayPool(
            stageFactory: { _, _, _, _ in stage },
            stageRetirer: { $0.invalidate(waitingForRemoval: 0) })
        let manager = SessionManager(
            pool: pool,
            runJanitor: false,
            idleDisplayGraceNanoseconds: 60_000_000_000,
            retainedIdleDisplayCount: 0,
            sessionFactory: { AgentSession(id: $0, slot: $1) })
        let created = await manager.handle(TestController.createRequest())
        XCTAssertTrue(created.ok, created.error ?? "")

        var remove = Request(cmd: "pool.remove")
        remove.display = 90_021
        let refused = await manager.handle(remove)
        XCTAssertFalse(refused.ok, "removing a display ends other controllers' sessions")
        XCTAssertTrue(refused.error?.contains("--operator") == true, refused.error ?? "")

        remove.operatorScope = true
        let removed = await manager.handle(remove)
        XCTAssertTrue(removed.ok, removed.error ?? "")
        let displayCount = await manager.displayCount
        XCTAssertEqual(displayCount, 0, "retired now, not after the idle grace")
        XCTAssertFalse(backing.isAttached)
        let listed = await manager.handle(Request(cmd: "session.list"))
        XCTAssertEqual(listed.sessions?.count ?? 0, 0)

        var unknown = Request(cmd: "pool.remove")
        unknown.display = 12_345
        unknown.operatorScope = true
        let missing = await manager.handle(unknown)
        XCTAssertFalse(missing.ok)
        XCTAssertTrue(missing.error?.contains("not a SpaceO virtual display") == true,
                      missing.error ?? "")
    }

    func testIdleTimerNeverRetiresAReusedActiveDisplay() async throws {
        let backing = DisplayBacking(displayID: 90_011)
        let stage = Stage(
            testingBacking: backing,
            onlineDisplayIDs: { backing.isAttached ? [backing.displayID] : [] })
        let pool = DisplayPool(
            stageFactory: { _, _, _, _ in stage },
            stageRetirer: { $0.invalidate(waitingForRemoval: 0) })
        let manager = SessionManager(
            pool: pool,
            runJanitor: false,
            idleDisplayGraceNanoseconds: 50_000_000,
            retainedIdleDisplayCount: 0,
            sessionFactory: { AgentSession(id: $0, slot: $1) })

        let firstCreate = await manager.handle(TestController.createRequest())
        let firstDestroy = await manager.handle(TestController.request("session.destroy"))
        let secondCreate = await manager.handle(TestController.createRequest())
        XCTAssertTrue(firstCreate.ok, firstCreate.error ?? "")
        XCTAssertTrue(firstDestroy.ok, firstDestroy.error ?? "")
        XCTAssertTrue(secondCreate.ok, secondCreate.error ?? "")
        try await Task.sleep(for: .milliseconds(100))

        let activeDisplayCount = await manager.displayCount
        XCTAssertEqual(activeDisplayCount, 1)
        XCTAssertTrue(backing.isAttached)
        XCTAssertEqual(backing.invalidationCount, 0)

        let secondDestroy = await manager.handle(TestController.request("session.destroy"))
        XCTAssertTrue(secondDestroy.ok, secondDestroy.error ?? "")
        let deadline = ContinuousClock.now + .seconds(1)
        while await manager.displayCount != 0, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        let finalDisplayCount = await manager.displayCount
        XCTAssertEqual(finalDisplayCount, 0)
        XCTAssertFalse(backing.isAttached)
    }
}
