import CoreGraphics
import XCTest
@testable import SpaceOKit

#if DISPLAY_PLACEMENT
/// Pure geometry: macOS picks a side of main for a new display and pushes whatever is there.
final class DisplayPlacementTests: XCTestCase {
    private let laptop = CGRect(x: 0, y: 0, width: 1_512, height: 982)
    private let standard = CGSize(width: 1_920, height: 1_080)

    private func placement(_ main: CGRect, _ others: CGRect..., virtual: [CGRect] = []) -> DisplayPlacement {
        DisplayPlacement(main: main, monitors: [main] + others, virtual: virtual)
    }

    private func display(_ id: UInt32, _ bounds: CGRect, active: Bool = true, main: Bool = false,
                         mirroredTo: UInt32 = 0) -> Stage.UserDisplayConfiguration.Display {
        .init(id: id, active: active, main: main, bounds: bounds, pixelWidth: Int(bounds.width),
              pixelHeight: Int(bounds.height), rotation: 0, mirroredTo: mirroredTo,
              modeWidth: Int(bounds.width), modeHeight: Int(bounds.height),
              modePixelWidth: Int(bounds.width), modePixelHeight: Int(bounds.height), refreshRate: 60)
    }

    func testReportedLayoutGetsASizeThatGoesToTheFreeSideOfMain() {
        // A MacBook with an external monitor to its right (#70).
        let layout = placement(laptop, CGRect(x: 1_512, y: -603, width: 2_048, height: 1_152))
        XCTAssertFalse(layout.movesNoMonitor(attaching: standard), "wider than main goes right, onto the monitor")
        XCTAssertEqual(layout.size(near: standard), CGSize(width: 1_504, height: 846))
        XCTAssertTrue(layout.movesNoMonitor(attaching: CGSize(width: 1_504, height: 846)))
    }

    func testAFreeLayoutKeepsTheRequestedSize() {
        XCTAssertEqual(placement(laptop).size(near: standard), standard)
        // Neither a monitor on the left nor one above is in the way of a display that goes right.
        for origin in [CGPoint(x: -2_048, y: 0), CGPoint(x: 0, y: -1_152)] {
            let monitor = CGRect(origin: origin, size: CGSize(width: 2_048, height: 1_152))
            XCTAssertEqual(placement(laptop, monitor).size(near: standard), standard)
        }
    }

    func testAnOddRequestIsKeptButAScaledHeightIsEven() {
        let odd = CGSize(width: 1_920, height: 1_081)
        XCTAssertEqual(placement(laptop).size(near: odd), odd)
        let crowded = placement(laptop, CGRect(x: 1_512, y: 0, width: 1_920, height: 1_080))
        XCTAssertEqual(crowded.size(near: odd), CGSize(width: 1_504, height: 846))
    }

    func testAMonitorLeftOfAWideMainNeedsAWiderDisplay() {
        let main = CGRect(x: 0, y: 0, width: 2_560, height: 1_440)
        let layout = placement(main, CGRect(x: -1_920, y: 0, width: 1_920, height: 1_080))
        XCTAssertFalse(layout.movesNoMonitor(attaching: standard))
        XCTAssertEqual(layout.size(near: standard), CGSize(width: 2_576, height: 1_448))
        XCTAssertNil(layout.size(near: standard, admits: { $0.width <= 2_560 }), "the budget still decides")
    }

    func testAShorterDisplayCanClearAMonitorBelowItsSide() {
        let layout = placement(laptop, CGRect(x: 1_000, y: 982, width: 2_048, height: 1_152))
        XCTAssertEqual(layout.size(near: standard), CGSize(width: 1_744, height: 980))
    }

    func testMonitorsOnBothSidesOfMainAreRefusedWithoutAskingForARearrangement() throws {
        let layout = placement(laptop, CGRect(x: 1_512, y: 0, width: 1_920, height: 1_080),
                               CGRect(x: -1_920, y: 0, width: 1_920, height: 1_080))
        XCTAssertNil(layout.size(near: standard))
        for text in [layout.noSizeRefusal, try XCTUnwrap(layout.refusal(attaching: standard))] {
            XCTAssertTrue(text.contains("Leave your monitors where they are"), text)
        }
    }

    func testADisplayAsWideAsMainGoesRight() {
        // Left and right cost the same. FINDINGS.md 4.5 measured 1920x1080 at (1920, 0) beside such a main.
        for size in [standard, CGSize(width: 2_560, height: 1_440)] {
            let main = CGRect(origin: .zero, size: size)
            let onTheLeft = placement(main, main.offsetBy(dx: -size.width, dy: 0))
            XCTAssertNil(onTheLeft.refusal(attaching: size))
            XCTAssertEqual(onTheLeft.size(near: size), size)
            XCTAssertFalse(placement(main, main.offsetBy(dx: size.width, dy: 0)).movesNoMonitor(attaching: size))
        }
    }

    func testAWideShortDisplayGoesAboveMain() {
        let strip = CGSize(width: 1_600, height: 300)
        XCTAssertTrue(placement(laptop, CGRect(x: 1_512, y: 0, width: 1_920, height: 1_080))
            .movesNoMonitor(attaching: strip))
        XCTAssertFalse(placement(laptop, CGRect(x: 0, y: -1_080, width: 1_920, height: 1_080))
            .movesNoMonitor(attaching: strip))
    }

    func testEarlierSpaceODisplaysMayMoveButNotOntoAMonitor() {
        let first = CGRect(x: 1_512, y: 0, width: 1_920, height: 1_080)
        let second = first.offsetBy(dx: 1_920, dy: 0)
        XCTAssertTrue(placement(laptop, virtual: [first, second]).movesNoMonitor(attaching: standard))
        // Two pushes along, the second display would land on this monitor.
        let far = CGRect(x: 1_512 + 2 * 1_920, y: 0, width: 1_920, height: 1_080)
        XCTAssertTrue(placement(laptop, far, virtual: [first]).movesNoMonitor(attaching: standard))
        XCTAssertFalse(placement(laptop, far, virtual: [first, second]).movesNoMonitor(attaching: standard))
    }

    func testAnUnknownMainIsRefused() throws {
        let unknown = DisplayPlacement(main: nil, monitors: [laptop])
        XCTAssertNil(unknown.size(near: standard))
        XCTAssertTrue(try XCTUnwrap(unknown.refusal(attaching: standard)).contains("no active main monitor"))
        XCTAssertFalse(placement(laptop.offsetBy(dx: 10, dy: 0)).movesNoMonitor(attaching: standard),
                       "main always sits at the origin; anything else is a misread")
    }

    func testOnlyActiveMonitorsDecidePlacementAndArrangement() {
        let external = CGRect(x: 1_512, y: 0, width: 2_048, height: 1_152)
        func configuration(_ others: Stage.UserDisplayConfiguration.Display...) -> Stage.UserDisplayConfiguration {
            .init(displays: [display(1, laptop, main: true)] + others)
        }
        let mirrored = configuration(display(2, laptop, active: false, mirroredTo: 1))
        XCTAssertTrue(DisplayPlacement(configuration: mirrored, virtual: []).movesNoMonitor(attaching: standard))
        XCTAssertNil(mirrored.arrangement, "one active monitor keeps its existing identities")

        let extended = configuration(display(2, external))
        XCTAssertFalse(DisplayPlacement(configuration: extended, virtual: []).movesNoMonitor(attaching: standard))
        XCTAssertNotNil(extended.arrangement)
        XCTAssertEqual(extended.arrangement, configuration(display(9, external)).arrangement,
                       "macOS can renumber a display that did not move")
        XCTAssertNotEqual(extended.arrangement,
                          configuration(display(2, external.offsetBy(dx: 0, dy: 40))).arrangement)
        let otherMain = Stage.UserDisplayConfiguration(displays: [display(1, laptop), display(2, external, main: true)])
        XCTAssertNotEqual(extended.arrangement, otherMain.arrangement)
    }
}
#endif
