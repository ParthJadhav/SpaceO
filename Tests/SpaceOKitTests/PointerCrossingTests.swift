import XCTest
@testable import SpaceOKit

final class PointerCrossingTests: XCTestCase {
    private let user = CGRect(x: -500, y: -100, width: 500, height: 400)

    func testPartialEdgesUseLocalOffsetsAndGiveDirection() throws {
        let paths = try XCTUnwrap(PointerCrossing.measure(users: [(1, user)], virtual: [
            (2, CGRect(x: 0, y: 200, width: 900, height: 600)),
            (3, CGRect(x: -600, y: -200, width: 100, height: 300)),
            (4, CGRect(x: -250, y: -200, width: 500, height: 100)),
            (5, CGRect(x: -600, y: 300, width: 200, height: 100))
        ]))
        XCTAssertEqual(paths.map(\.edge), [.right, .left, .top, .bottom])
        XCTAssertEqual(paths.map(\.start), [300, 0, 250, 0])
        XCTAssertEqual(paths.map(\.end), [400, 200, 500, 100])
        var report = DoctorReportTests.report(daemon: .running(nil), spaceO: [2, 3, 4, 5])
        report.pointerCrossings = paths
        XCTAssertTrue(report.render().contains("display 1 right edge, 300–400 pt from top → SpaceO 2"))
        XCTAssertTrue(report.render().contains("display 1 top edge, 250–500 pt from left → SpaceO 4"))
        XCTAssertTrue(report.render().contains("spaceo pool trim --operator"))
    }

    func testFullEdgeContactVersusOnePointOfOverlap() {
        let panel = CGRect(x: 0, y: 0, width: 100, height: 100)
        let right = panel.offsetBy(dx: 100, dy: 0)
        XCTAssertEqual(PointerCrossing.measure(users: [(1, panel)], virtual: [(2, right)]), [
            PointerCrossing(userDisplayID: 1, spaceODisplayID: 2, edge: .right, start: 0, end: 100)
        ])
        XCTAssertNil(PointerCrossing.measure(users: [(1, panel)], virtual: [(2, right.offsetBy(dx: -1, dy: 0))]))
    }

    func testGapsAndCornerContactAreNotSharedEdges() {
        XCTAssertEqual(PointerCrossing.measure(users: [(1, user)], virtual: [
            (2, CGRect(x: 0, y: 300, width: 900, height: 600)),
            (3, CGRect(x: 1, y: 0, width: 900, height: 600))
        ]), [])
    }

    func testAmbiguousLayoutsAreUnknown() {
        for invalid in [user, CGRect.zero, .infinite, .null] {
            XCTAssertNil(PointerCrossing.measure(users: [(1, user)], virtual: [(2, invalid)]))
        }
        XCTAssertNil(PointerCrossing.measure(users: [], virtual: [(2, user)]))
        XCTAssertEqual(PointerCrossing.measure(users: [(1, user)], virtual: []), [])
    }
}
