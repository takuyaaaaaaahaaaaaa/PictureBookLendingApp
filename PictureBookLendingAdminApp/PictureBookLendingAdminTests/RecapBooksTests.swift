#if os(iOS)
    import PictureBookLendingDomain
    import PictureBookLendingInfrastructure
    import UIKit
    import XCTest
    @testable import PictureBookLendingAdmin

    final class RecapBooksTests: XCTestCase {
        func testRecapSettingChangesBetweenLoansWithoutRestart() throws {
            let suite = UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let december = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-15T00:00:00Z"))
            XCTAssertFalse(AnnualRecap.canDistribute(at: december, defaults: defaults))
            for enabled in [true, false, true] {
                defaults.set(enabled, forKey: AnnualRecap.preferenceKey)
                XCTAssertEqual(AnnualRecap.canDistribute(at: december, defaults: defaults), enabled)
            }
            defaults.removeObject(forKey: AnnualRecap.preferenceKey)
            XCTAssertFalse(AnnualRecap.canDistribute(at: december, defaults: defaults))
        }

        func testCompletionOffersRecapRepeatedlyForEligibleChild() throws {
            let suite = UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            defaults.set(true, forKey: AnnualRecap.preferenceKey)
            let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-15T00:00:00Z"))
            let child = User(name: "園児", classGroupId: UUID())
            let guardian = User(
                name: "保護者", classGroupId: child.classGroupId,
                userType: .guardian(relatedChildId: child.id))
            let sibling = User(name: "きょうだい", classGroupId: child.classGroupId)
            let loan = Loan(bookId: UUID(), user: guardian, loanDate: now, dueDate: now)
            func offer(_ user: User, remaining: Bool = false) -> RecapCompletion? {
                RecapCompletion.offer(
                    child: user, loans: [loan], message: "完了",
                    hasRemainingLoans: remaining, at: now, defaults: defaults)
            }
            XCTAssertNil(offer(child, remaining: true))
            XCTAssertNil(offer(sibling))
            XCTAssertNil(offer(guardian))
            for _ in 0..<4 {
                XCTAssertEqual(offer(child)?.child.id, child.id)
            }
            for count in [0, 100, 101] {
                let loans = (0..<count).map { _ in
                    Loan(bookId: UUID(), user: child, loanDate: now, dueDate: now)
                }
                let result = RecapCompletion.offer(
                    child: child, loans: loans, message: "完了", at: now, defaults: defaults)
                XCTAssertEqual(result != nil, count == 100)
            }
            defaults.set(false, forKey: AnnualRecap.preferenceKey)
            XCTAssertNil(offer(child))
        }

        func testClipAndAndroidOpenSameTicket() throws {
            let ticket = Ticket()
            for page in [Ticket.landingPage, Ticket.clipPage] {
                let link = try XCTUnwrap(URL(string: page + "#" + ticket.qr))
                XCTAssertEqual(Ticket(invocationURL: link)?.service, ticket.service)
                XCTAssertFalse(link.query?.contains(ticket.qr) ?? false)
                XCTAssertNil(Ticket(invocationURL: try XCTUnwrap(URL(string: page))))
            }
            XCTAssertNil(
                Ticket(
                    invocationURL: try XCTUnwrap(
                        URL(string: Ticket.clipPage + ".other#" + ticket.qr))))
        }

        func testEncryptedRecapWithoutISBN() async throws {
            let child = User(name: "送信テスト", classGroupId: UUID())
            let size = CGSize(width: 640, height: 480)
            let cover = UIGraphicsImageRenderer(size: size).image { context in
                UIColor.red.setFill()
                context.fill(CGRect(origin: .zero, size: size))
            }
            let file = try ImageStorageUtility.saveImage(cover)
            defer { _ = ImageStorageUtility.deleteImage(at: file) }
            let book = Book(title: "テスト絵本", localImageFileName: file)
            let now = Date()
            let loans = [UUID(), book.id, book.id].map {
                Loan(bookId: $0, user: child, loanDate: now, dueDate: now)
            }
            let summary = AnnualRecap(childID: child.id, loans: loans, at: now)
            for includeName in [false, true] {
                let items = try await RecapBooks.prepare(
                    summary, catalog: [book.id: book],
                    name: includeName ? child.name : nil)
                let ticket = Ticket()
                let wire = try ticket.seal(items)
                XCTAssertFalse(ticket.invocationString.contains(child.name))
                let restored = try ticket.open(wire)
                XCTAssertEqual(restored.count, 2)
                XCTAssertEqual(
                    restored.compactMap(\.recipientName), includeName ? [child.name] : [])
                let lead = try XCTUnwrap(BookBatch.make(restored).first?.books.first)
                XCTAssertEqual(lead.title, book.title)
                XCTAssertEqual(lead.recapYear, summary.year)
                XCTAssertEqual(lead.repeatDays?.count, 1)
                XCTAssertEqual(UIImage(data: lead.cover)?.size.width, 320)
                XCTAssertNotNil(UIImage(data: restored[0].cover))
            }
        }
    }
#endif
