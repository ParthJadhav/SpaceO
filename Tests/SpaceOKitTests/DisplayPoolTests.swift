import XCTest
import CoreGraphics
@testable import SpaceOKit

final class DisplayPoolTests: XCTestCase {
    private final class Backing: StageDisplayBacking, @unchecked Sendable {
        let originalID: CGDirectDisplayID
        let bounds: CGRect
        let detachesOnInvalidation: Bool
        private let lock = NSLock()
        private var currentID: CGDirectDisplayID
        private var attached = true
        private var invalidations = 0

        init(id: CGDirectDisplayID, size: CGSize, detachesOnInvalidation: Bool = true) {
            originalID = id
            currentID = id
            bounds = CGRect(origin: .zero, size: size)
            self.detachesOnInvalidation = detachesOnInvalidation
        }

        var displayID: CGDirectDisplayID { lock.withLock { currentID } }
        var valid: Bool { lock.withLock { currentID != 0 } }
        var onlineIDs: [CGDirectDisplayID] { lock.withLock { attached ? [originalID] : [] } }
        var invalidationCount: Int { lock.withLock { invalidations } }

        func invalidate() {
            lock.withLock {
                currentID = 0
                invalidations += 1
                if detachesOnInvalidation { attached = false }
            }
        }
    }

    private final class Fixture {
        var backings: [Backing] = []
        var nextDisplayDetaches = true

        lazy var pool = DisplayPool(
            sessionsPerDisplay: 2,
            stageFactory: { [unowned self] name, width, height, _ in
                let backing = Backing(
                    id: 95_000 + UInt32(self.backings.count),
                    size: CGSize(width: Int(width), height: Int(height)),
                    detachesOnInvalidation: self.nextDisplayDetaches)
                self.backings.append(backing)
                self.nextDisplayDetaches = true
                return Stage(testingBacking: backing, name: name, onlineDisplayIDs: { backing.onlineIDs })
            },
            stageRetirer: { $0.invalidate(waitingForRemoval: 0) })
    }

    private final class RetirementPass: @unchecked Sendable {
        private let lock = NSLock()
        private var value = DispatchTime.now()
        private var attempted: [CGDirectDisplayID] = []
        var advanceAfterFirst: TimeInterval = 0
        var refuseFirst = false
        var attempts: [CGDirectDisplayID] { lock.withLock { attempted } }
        func advance(_ seconds: Double) { lock.withLock { value = value + seconds } }
        func now() -> DispatchTime { lock.withLock { value } }
        func retire(_ stage: Stage) -> Bool {
            let allowed = lock.withLock { () -> Bool in
                attempted.append(stage.displayID)
                if attempted.count == 1 {
                    value = value + advanceAfterFirst
                    return !refuseFirst
                }
                return true
            }
            return allowed && stage.invalidate(waitingForRemoval: 0)
        }
    }

    private func retirementPool(_ pass: RetirementPass) -> DisplayPool {
        var nextID: CGDirectDisplayID = 96_000
        return DisplayPool(stageFactory: { name, width, height, _ in
            defer { nextID += 1 }
            let backing = Backing(id: nextID, size: CGSize(width: Int(width), height: Int(height)))
            return Stage(testingBacking: backing, name: name, onlineDisplayIDs: { backing.onlineIDs })
        }, stageRetirer: { pass.retire($0) }, retirementNow: { pass.now() })
    }

#if DISPLAY_PLACEMENT
    /// A 1512x982 main with one monitor to its right, and optionally one to its left.
    private func crowdedPool(boxedIn: Bool = false, attached: @escaping (CGSize) -> Void) -> DisplayPool {
        let main = CGRect(x: 0, y: 0, width: 1_512, height: 982)
        let right = CGRect(x: 1_512, y: 0, width: 2_048, height: 1_152)
        let left = CGRect(x: -2_048, y: 0, width: 2_048, height: 1_152)
        var nextID: CGDirectDisplayID = 97_500
        return DisplayPool(stageFactory: { name, width, height, _ in
            defer { nextID += 1 }
            let size = CGSize(width: Int(width), height: Int(height))
            attached(size)
            let backing = Backing(id: nextID, size: size)
            return Stage(testingBacking: backing, name: name, onlineDisplayIDs: { backing.onlineIDs })
        }, placement: {
            DisplayPlacement(main: main, monitors: [main, right] + (boxedIn ? [left] : []))
        }, stageRetirer: { $0.invalidate(waitingForRemoval: 0) })
    }

    func testDefaultRequestAttachesReusesAndAccountsForTheSizeThatMovesNoMonitor() throws {
        let fitting = CGSize(width: 1_504, height: 846)
        for exclusive in [false, true] {
            var attached: [CGSize] = []
            let pool = crowdedPool { attached.append($0) }
            defer { pool.releaseAll() }
            let first = try exclusive ? pool.allocateExclusive() : pool.allocate()
            XCTAssertEqual(attached, [fitting])
            XCTAssertEqual(first.frame.size, fitting)
            XCTAssertEqual(pool.usage().pixels, 1_504 * 846)
            XCTAssertTrue(pool.release(first, retainEmpty: true))
            let again = try exclusive ? pool.allocateExclusive() : pool.allocate()
            XCTAssertTrue(again.stage === first.stage, "an idle display chosen for a default request serves the next one")
            XCTAssertEqual(attached.count, 1)
        }
    }

    func testAPresetKeepsItsExactSizeOrIsRefusedBeforeAttaching() throws {
        var attached: [CGSize] = []
        let pool = crowdedPool { attached.append($0) }
        defer { pool.releaseAll() }
        let chosen = try pool.allocateExclusive()
        XCTAssertTrue(pool.release(chosen, retainEmpty: true))
        XCTAssertThrowsError(try pool.allocateExclusive(size: small)) {
            XCTAssertEqual(($0 as? SpaceOError)?.code, "display_creation_failed")
            XCTAssertTrue($0.localizedDescription.contains("1920x1080"), $0.localizedDescription)
        }
        XCTAssertEqual(attached.count, 1, "the smaller idle display is not passed off as the preset")
        XCTAssertEqual(pool.usage().creationsInLastMinute, 1, "a refusal before attaching is not a creation")
    }

    func testAPresetAsWideAsMainAttachesBesideAMonitorOnTheLeft() throws {
        for size in [small, large] {
            let main = CGRect(origin: .zero, size: size)
            let backing = Backing(id: 97_600, size: size)
            let pool = DisplayPool(stageFactory: { name, _, _, _ in
                Stage(testingBacking: backing, name: name, onlineDisplayIDs: { backing.onlineIDs })
            }, placement: {
                DisplayPlacement(main: main, monitors: [main, main.offsetBy(dx: -size.width, dy: 0)])
            }, stageRetirer: { $0.invalidate(waitingForRemoval: 0) })
            defer { pool.releaseAll() }
            XCTAssertEqual(try pool.allocateExclusive(size: size).frame.size, size)
        }
    }

    func testABoxedInMainAttachesNothing() {
        let pool = crowdedPool(boxedIn: true) { _ in XCTFail("this layout has no size that leaves monitors in place") }
        XCTAssertThrowsError(try pool.allocate())
        XCTAssertThrowsError(try pool.allocateExclusive())
        XCTAssertEqual(pool.displayCount, 0)
        XCTAssertEqual(pool.usage().creationsInLastMinute, 0)
    }
#endif

    private let small = CGSize(width: 1_920, height: 1_080)
    private let large = CGSize(width: 2_560, height: 1_440)

    func testIdleDeadlinesFollowEachDisplayAndRecheckReuse() throws {
        let clock = RetirementPass()
        let pool = retirementPool(clock)
        defer { pool.releaseAll() }
        let policy = DisplayPool.IdlePolicy(grace: 15_000_000_000, retention: 300_000_000_000)
        let first = try pool.allocate()
        let last = try pool.allocate()
        XCTAssertTrue(pool.release(first, retainEmpty: true))
        clock.advance(10)
        XCTAssertTrue(pool.release(last, retainEmpty: true))
        XCTAssertEqual(pool.nextIdleRetirement(policy), 5_000_000_000)
        clock.advance(5)
        XCTAssertEqual(pool.retireExpiredDisplays(policy), [])
        XCTAssertEqual(pool.displayCount, 1)
        XCTAssertEqual(pool.nextIdleRetirement(policy), 295_000_000_000)
        clock.advance(295)
        let reused = try pool.allocate()
        XCTAssertTrue(last.stage === reused.stage)
        XCTAssertEqual(pool.retireExpiredDisplays(policy), [])
        XCTAssertNil(pool.nextIdleRetirement(policy))
        XCTAssertTrue(reused.stage.isValid)
        XCTAssertTrue(pool.release(reused, retainEmpty: true))
        clock.advance(300)
        XCTAssertEqual(pool.retireExpiredDisplays(policy), [])
        XCTAssertEqual(pool.displayCount, 0)
    }

    func testStaleReleaseCannotFreeAnotherControllersReservation() throws {
        for exclusive in [false, true] {
            let fixture = Fixture()
            let pool = fixture.pool
            defer { pool.releaseAll() }
            let first = try exclusive ? pool.allocateExclusive() : pool.allocate()
            XCTAssertTrue(pool.release(first, retainEmpty: true))
            let current = try exclusive ? pool.allocateExclusive() : pool.allocate()
            XCTAssertTrue(first.stage === current.stage)
            XCTAssertEqual(first.index, current.index)
            XCTAssertTrue(pool.release(first))
            XCTAssertEqual(pool.sessionCount, 1)
            XCTAssertTrue(current.stage.isValid)
            XCTAssertTrue(pool.release(current))
            XCTAssertEqual(pool.displayCount, 0)
        }
    }

    func testRepeatedTasksAtNewSizeReuseMostRecentlyEmptiedDisplay() throws {
        let fixture = Fixture()
        defer { fixture.pool.releaseAll() }
        let older = try fixture.pool.allocateExclusive(size: small)
        XCTAssertTrue(fixture.pool.release(older, retainEmpty: true))
        let recent = try fixture.pool.allocateExclusive(size: large)
        XCTAssertTrue(fixture.pool.release(recent, retainEmpty: true))

        XCTAssertEqual(fixture.pool.retireEmptyDisplays(keeping: 1), [])
        XCTAssertFalse(older.stage.isValid)
        XCTAssertTrue(recent.stage.isValid)
        for _ in 0..<4 {
            let next = try fixture.pool.allocateExclusive(size: large)
            XCTAssertTrue(next.stage === recent.stage)
            XCTAssertTrue(fixture.pool.release(next, retainEmpty: true))
            XCTAssertEqual(fixture.pool.retireEmptyDisplays(keeping: 1), [])
        }
        XCTAssertEqual(fixture.backings.count, 2, "the new geometry must remain warm instead of being rebuilt")
    }

    func testReusingOlderDisplayUpdatesRecencyAndDuplicateReleaseDoesNot() throws {
        let fixture = Fixture()
        defer { fixture.pool.releaseAll() }
        let older = try fixture.pool.allocateExclusive(size: small)
        XCTAssertTrue(fixture.pool.release(older, retainEmpty: true))
        let newer = try fixture.pool.allocateExclusive(size: large)
        XCTAssertTrue(fixture.pool.release(newer, retainEmpty: true))

        let reused = try fixture.pool.allocateExclusive(size: small)
        XCTAssertTrue(reused.stage === older.stage)
        XCTAssertTrue(fixture.pool.release(reused, retainEmpty: true))
        XCTAssertTrue(fixture.pool.release(newer, retainEmpty: true), "a duplicate release is harmless")

        XCTAssertEqual(fixture.pool.retireEmptyDisplays(keeping: 1), [])
        XCTAssertTrue(older.stage.isValid, "actual reuse outranks construction order")
        XCTAssertFalse(newer.stage.isValid, "a duplicate release must not promote an already idle display")
    }

    func testOnlyFinalSharedReservationReleaseUpdatesRecencyAndActiveDisplaysSurvive() throws {
        let fixture = Fixture()
        defer { fixture.pool.releaseAll() }
        let first = try fixture.pool.allocate()
        let second = try fixture.pool.allocate()
        XCTAssertTrue(first.stage === second.stage)
        let exclusive = try fixture.pool.allocateExclusive(size: large)
        XCTAssertTrue(fixture.pool.release(exclusive, retainEmpty: true))

        XCTAssertTrue(fixture.pool.release(first, retainEmpty: true))
        XCTAssertEqual(fixture.pool.retireEmptyDisplays(keeping: 1), [])
        XCTAssertEqual(fixture.pool.sessionCount, 1)
        XCTAssertTrue(second.stage.isValid)
        XCTAssertTrue(exclusive.stage.isValid)

        XCTAssertTrue(fixture.pool.release(second, retainEmpty: true))
        XCTAssertEqual(fixture.pool.retireEmptyDisplays(keeping: 1), [])
        XCTAssertTrue(second.stage.isValid, "the final shared release makes this the newest idle display")
        XCTAssertFalse(exclusive.stage.isValid)
    }

    func testFailedRetirementRemainsOwnedWithoutDisplacingValidStandby() throws {
        let fixture = Fixture()
        defer { fixture.pool.releaseAll() }
        let healthy = try fixture.pool.allocateExclusive(size: small)
        XCTAssertTrue(fixture.pool.release(healthy, retainEmpty: true))
        fixture.nextDisplayDetaches = false
        let stuck = try fixture.pool.allocateExclusive(size: large)
        let stuckID = stuck.stage.displayID
        XCTAssertTrue(fixture.pool.release(stuck, retainEmpty: true))
        XCTAssertEqual(fixture.pool.retireDisplay(stuckID), false)
        XCTAssertFalse(stuck.stage.isValid)

        XCTAssertEqual(fixture.pool.retireEmptyDisplays(keeping: 1), [stuckID])
        XCTAssertEqual(fixture.pool.displayCount, 2, "failed retirement keeps its owner for cleanup")
        XCTAssertTrue(healthy.stage.isValid, "an invalid newer display must not consume the warm standby slot")
        XCTAssertTrue(fixture.pool.stages.contains { $0 === stuck.stage })
        let reused = try fixture.pool.allocateExclusive(size: small)
        XCTAssertTrue(reused.stage === healthy.stage)
        XCTAssertEqual(fixture.backings.count, 2)
        XCTAssertGreaterThanOrEqual(fixture.backings[1].invalidationCount, 2)
    }

    func testExplicitTrimKeepsNoStandbysAndNeverRetiresActiveDisplay() throws {
        let fixture = Fixture()
        defer { fixture.pool.releaseAll() }
        let active = try fixture.pool.allocateExclusive(size: small)
        let idle = try fixture.pool.allocateExclusive(size: large)
        XCTAssertTrue(fixture.pool.release(idle, retainEmpty: true))

        XCTAssertEqual(fixture.pool.retireEmptyDisplays(keeping: 0), [])
        XCTAssertTrue(active.stage.isValid)
        XCTAssertFalse(idle.stage.isValid)
        XCTAssertEqual(fixture.pool.displayCount, 1)
        XCTAssertEqual(fixture.pool.sessionCount, 1)
        XCTAssertTrue(fixture.pool.release(active, retainEmpty: true))
        XCTAssertEqual(fixture.pool.retireEmptyDisplays(keeping: -1), [])
        XCTAssertEqual(fixture.pool.displayCount, 0)
    }

    func testRetentionCountLargerThanIdleCountPreservesAllValidStandbys() throws {
        let fixture = Fixture()
        defer { fixture.pool.releaseAll() }
        let first = try fixture.pool.allocateExclusive(size: small)
        let second = try fixture.pool.allocateExclusive(size: large)
        XCTAssertTrue(fixture.pool.release(first, retainEmpty: true))
        XCTAssertTrue(fixture.pool.release(second, retainEmpty: true))

        XCTAssertEqual(fixture.pool.retireEmptyDisplays(keeping: Int.max), [])
        XCTAssertEqual(fixture.pool.displayCount, 2)
        XCTAssertTrue(first.stage.isValid)
        XCTAssertTrue(second.stage.isValid)
        XCTAssertEqual(fixture.backings.map(\.invalidationCount), [0, 0])
    }

    func testCleanupPassStopsAfterFirstDeferralAndReportsUnattemptedOwners() throws {
        let pass = RetirementPass()
        pass.refuseFirst = true
        let pool = retirementPool(pass)
        let slots = try (0..<3).map { _ in try pool.allocateExclusive() }
        let ids = slots.map { $0.stage.displayID }
        for slot in slots { XCTAssertTrue(pool.release(slot, retainEmpty: true)) }

        XCTAssertEqual(pool.retireEmptyDisplays(), ids)
        XCTAssertEqual(pass.attempts, [ids[0]])
        XCTAssertEqual(pool.displayCount, 3)
        XCTAssertTrue(pool.stages.allSatisfy(\.isValid))
    }

    func testReleaseAllUsesOneTwentyFiveSecondBudgetAndReportsRemainingOwners() throws {
        let pass = RetirementPass()
        // Sixteen seconds spent on the first owner leaves nine of the total 25 seconds;
        // another removal must defer before mutation rather than getting its own full budget.
        pass.advanceAfterFirst = 16
        let pool = retirementPool(pass)
        let slots = try (0..<3).map { _ in try pool.allocateExclusive() }
        let ids = slots.map { $0.stage.displayID }

        XCTAssertEqual(pool.releaseAll(), Array(ids.dropFirst()))
        XCTAssertEqual(pass.attempts, [ids[0]])
        XCTAssertEqual(pool.displayCount, 2)
        XCTAssertEqual(pool.sessionCount, 0)
        XCTAssertTrue(slots[1].stage.isValid)
        XCTAssertTrue(slots[2].stage.isValid)
    }

}
