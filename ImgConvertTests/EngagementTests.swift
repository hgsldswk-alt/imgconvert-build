import Foundation
import XCTest

final class EngagementTests: XCTestCase {
    func testMilestonesFireOnceAndRepeatedExportsNeverDoubleCount() {
        var engagement = Engagement()
        let batch = UUID()
        let items = (0..<100).map { _ in UUID() }
        engagement.exported(batch: batch, items: items)
        XCTAssertEqual(engagement.visibleMilestones, [100])
        engagement.dismissed.insert(100)
        engagement.exported(batch: batch, items: items)
        XCTAssertEqual(engagement.total, 100)
        for _ in 0..<9 {
            engagement.exported(batch: UUID(), items: (0..<100).map { _ in UUID() })
        }
        XCTAssertEqual(engagement.visibleMilestones, [1000])
        XCTAssertEqual(engagement.milestones, Set([100, 1000]))
    }

    func testReviewAfterFirstSuccessfulExportOncePerVersion() throws {
        let calendar = Calendar(identifier: .gregorian)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var engagement = Engagement()
        engagement.converted(UUID(), date: now, calendar: calendar)
        XCTAssertFalse(engagement.takeRating(version: "1.0", now: now, calendar: calendar))
        engagement.exported(batch: UUID(), items: [UUID()])
        XCTAssertTrue(engagement.takeRating(version: "1.0", now: now, calendar: calendar))
        engagement.exported(batch: UUID(), items: [UUID()])
        XCTAssertFalse(engagement.takeRating(version: "1.0", now: now, calendar: calendar))
        XCTAssertTrue(engagement.takeRating(version: "1.1", now: now, calendar: calendar))
    }
}
