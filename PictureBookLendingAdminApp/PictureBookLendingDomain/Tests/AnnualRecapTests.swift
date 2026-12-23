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

    func testEligibleChildrenCountDistinctBooksWithinTokyoYear() throws {
        let now = try date("2026-12-01T00:00:00")
        XCTAssertEqual(AnnualRecap.nextMonth(after: now), try date("2027-01-01T00:00:00"))
        let child = User(name: "園児", classGroupId: UUID())
        func loan(_ day: Date) -> Loan {
            Loan(bookId: UUID(), user: child, loanDate: day, dueDate: day)
        }
        let excluded = [loan(try date("2025-12-31T23:59:59")), loan(now.addingTimeInterval(1))]
        let first = loan(try date("2026-01-01T00:00:00"))
        let history = excluded + [first, first]
        XCTAssertTrue(AnnualRecap.eligibleChildIDs(loans: excluded, maxBooks: 1, at: now).isEmpty)
        XCTAssertEqual(
            AnnualRecap.eligibleChildIDs(loans: history, maxBooks: 1, at: now), [child.id])
        XCTAssertTrue(
            AnnualRecap.eligibleChildIDs(
                loans: history + [loan(now)], maxBooks: 1, at: now
            ).isEmpty)
    }

    func testRankingCountsDistinctChildrenAndKeepsTies() throws {
        let now = try date("2026-12-10T12:00:00")
        let children = (1...3).map { User(name: "園児\($0)", classGroupId: UUID()) }
        let parent = User(
            name: "保護者", classGroupId: UUID(), userType: .guardian(relatedChildId: children[0].id))
        let (a, b, c, single, deleted) = (UUID(), UUID(), UUID(), UUID(), UUID())
        func loan(_ id: UUID, _ user: User, _ offset: Double = 0) -> Loan {
            Loan(bookId: id, user: user, loanDate: now.addingTimeInterval(offset), dueDate: now)
        }
        let loans =
            children.flatMap { [loan(a, $0), loan(deleted, $0)] } + [
                loan(b, children[0]), loan(b, parent), loan(b, children[1]),
                loan(c, children[1]), loan(c, children[2]), loan(single, parent),
                loan(single, children[0]), loan(single, children[1], 1),
                loan(single, children[2], -366 * 86400), loan(a, parent),
            ]
        let recap = AnnualRecap(
            childID: children[0].id, loans: loans, at: now, catalog: [a, b, c, single])
        XCTAssertEqual(recap.popularBooks.map(\.rank), [1, 2, 2])
        XCTAssertEqual(recap.popularBooks.first?.bookID, a)
        XCTAssertEqual(Set(recap.popularBooks.map(\.bookID)), [a, b, c])
        XCTAssertEqual(recap.latestBookID, a)
    }

    func testRankingLimitsTiedBooksToTwentyInStableOrder() throws {
        let now = try date("2026-12-10T12:00:00")
        let children = (1...3).map { User(name: "園児\($0)", classGroupId: UUID()) }
        let ids = (1...23).map { _ in UUID() }
        let loans = ids.enumerated().flatMap { index, id in
            children.prefix(index < 3 ? 3 : 2).map {
                Loan(bookId: id, user: $0, loanDate: now, dueDate: now)
            }
        }
        func ranking(_ history: [Loan]) -> [AnnualRecap.PopularBook] {
            AnnualRecap(
                childID: children[0].id, loans: history, at: now, catalog: Set(ids)
            ).popularBooks
        }
        let result = ranking(loans)
        XCTAssertEqual(result.map(\.rank), [1, 1, 1] + Array(repeating: 4, count: 17))
        XCTAssertEqual(result.map(\.bookID), ranking(loans.reversed()).map(\.bookID))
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
