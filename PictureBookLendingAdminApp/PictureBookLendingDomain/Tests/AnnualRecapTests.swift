import Foundation
import XCTest

@testable import PictureBookLendingDomain

final class AnnualRecapTests: XCTestCase {
    private func date(_ value: String) throws -> Date {
        try XCTUnwrap(ISO8601DateFormatter().date(from: value + "+09:00"))
    }

    func testDistributionWindow() throws {
        for (time, allowed) in [
            ("2026-11-30T23:59:59", false), ("2026-12-01T00:00:00", true),
            ("2026-12-31T23:59:59", true), ("2027-01-01T00:00:00", false),
        ] {
            let now = try date(time)
            XCTAssertEqual(AnnualRecap.isAvailable(enabled: true, at: now), allowed)
            XCTAssertFalse(AnnualRecap.isAvailable(enabled: false, at: now))
        }
    }

    func testChronologicalFamilyHistoryAndReissue() throws {
        let a = User(name: "さくら", classGroupId: UUID())
        let b = User(name: a.name, classGroupId: a.classGroupId)
        let parent = User(
            name: "保護者", classGroupId: a.classGroupId, userType: .guardian(relatedChildId: a.id))
        let first = UUID()
        let second = UUID()
        let third = UUID()
        let start = try date("2024-01-01T00:00:00")
        let now = try date("2024-12-31T23:59:58")
        func loan(_ user: User, _ id: UUID, _ day: Date, returned: Bool = false) -> Loan {
            Loan(
                bookId: id, user: user, loanDate: day, dueDate: day,
                returnedDate: returned ? day : nil)
        }
        let loans = [
            loan(a, first, now.addingTimeInterval(1)), loan(a, first, start.addingTimeInterval(-1)),
            loan(b, UUID(), now), loan(parent, second, now), loan(a, third, now),
            loan(a, first, start, returned: true),
        ]
        let recap = AnnualRecap(childID: a.id, loans: loans, at: now)
        XCTAssertEqual(recap.entries.map(\.bookID), [first, second, third])
        XCTAssertEqual(recap.entries.map(\.days), [[1], [366], [366]])
        let reissued = AnnualRecap(childID: a.id, loans: loans, at: now.addingTimeInterval(1))
        XCTAssertEqual(reissued.entries.flatMap(\.days).count, 4)
        XCTAssertEqual(reissued.entries.first?.days, [1, 366])
        XCTAssertTrue(AnnualRecap(childID: UUID(), loans: loans, at: now).entries.isEmpty)
    }
}
