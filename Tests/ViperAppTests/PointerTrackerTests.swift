import Combine
import Foundation
import XCTest
@testable import Viper

final class PointerTrackerTests: XCTestCase {
    func testStationaryPointerDoesNotRequestMoreRedraws() {
        let tracker = PointerTracker()
        var redraws = 0
        let observation = tracker.objectWillChange.sink { redraws += 1 }

        tracker.updateLocation(nil)
        let point = CGPoint(x: 120, y: 45)
        tracker.updateLocation(point)
        for _ in 0..<10_000 { tracker.updateLocation(point) }
        XCTAssertEqual(redraws, 1)
        XCTAssertEqual(tracker.location, point)

        tracker.updateLocation(CGPoint(x: 121, y: 45))
        XCTAssertEqual(redraws, 2)
        XCTAssertEqual(tracker.location, CGPoint(x: 121, y: 45))
        withExtendedLifetime(observation) {}
    }

    func testLeavingAndReenteringPublishesEachChangeOnce() {
        let tracker = PointerTracker()
        var positions: [CGPoint?] = []
        let observation = tracker.$location.sink { positions.append($0) }
        let point = CGPoint(x: 60, y: 90)

        tracker.updateLocation(point)
        tracker.updateLocation(nil)
        for _ in 0..<100 { tracker.updateLocation(nil) }
        tracker.updateLocation(point)

        XCTAssertEqual(positions, [nil, point, nil, point])
        withExtendedLifetime(observation) {}
    }
}
