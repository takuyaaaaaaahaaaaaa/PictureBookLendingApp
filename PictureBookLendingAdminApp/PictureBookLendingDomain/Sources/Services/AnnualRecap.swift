import Foundation

/// 貸出時点の保護者枠の紐づきで集計し、現在の氏名や組で利用者を推測しない。
public struct AnnualRecap: Sendable {
    public struct Entry: Sendable {
        public let bookID: UUID
        public let days: [Int]
    }

    public struct PopularBook: Sendable {
        public let bookID: UUID
        public let rank: Int
    }

    public let latestBookID: UUID?
    public let popularBooks: [PopularBook]
    public let year: Int
    public let entries: [Entry]

    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        return calendar
    }

    public static func isAvailable(enabled: Bool, at date: Date = .now) -> Bool {
        enabled && calendar.component(.month, from: date) == 12
    }

    public static func nextMonth(after date: Date) -> Date {
        calendar.dateInterval(of: .month, for: date)!.end
    }

    private static func childID(for loan: Loan, in period: ClosedRange<Date>) -> UUID? {
        guard period.contains(loan.loanDate) else { return nil }
        switch loan.user.userType {
        case .child: return loan.user.id
        case .guardian(let linkedChild): return linkedChild
        }
    }

    // 一覧では園児ごとに全履歴を並べ替えず、一度の走査で種類数を集計する。
    public static func eligibleChildIDs(
        loans: [Loan], maxBooks: Int, at date: Date = .now
    ) -> Set<UUID> {
        let period = calendar.dateInterval(of: .year, for: date)!.start...date
        var books: [UUID: Set<UUID>] = [:]
        for loan in loans {
            if let id = childID(for: loan, in: period) {
                books[id, default: []].insert(loan.bookId)
            }
        }
        return Set(books.compactMap { $0.value.count <= maxBooks ? $0.key : nil })
    }

    // 同人数なら同順位。20冊を超える場合も再発行で並びが変わらないようにする。
    private static func ranking(
        loans: [Loan], period: ClosedRange<Date>, catalog: Set<UUID>
    ) -> [PopularBook] {
        guard !catalog.isEmpty else { return [] }
        var readers: [UUID: Set<UUID>] = [:]
        for loan in loans where catalog.contains(loan.bookId) {
            if let child = childID(for: loan, in: period) {
                readers[loan.bookId, default: []].insert(child)
            }
        }
        let top = readers.filter { $0.value.count >= 2 }.sorted {
            if $0.value.count == $1.value.count { return $0.key.uuidString < $1.key.uuidString }
            return $0.value.count > $1.value.count
        }.prefix(20)
        var rank = 0
        var previousCount = 0
        return top.enumerated().map { index, book in
            if book.value.count != previousCount { rank = index + 1 }
            previousCount = book.value.count
            return PopularBook(bookID: book.key, rank: rank)
        }
    }

    public init(
        childID: UUID, loans: [Loan], at date: Date = .now, catalog: Set<UUID> = []
    ) {
        let calendar = Self.calendar
        let period = calendar.dateInterval(of: .year, for: date)!.start...date
        year = calendar.component(.year, from: date)
        let history = loans.filter { Self.childID(for: $0, in: period) == childID }
            .sorted { $0.loanDate < $1.loanDate }

        latestBookID = history.last?.bookId
        popularBooks = Self.ranking(loans: loans, period: period, catalog: catalog)
        var order: [UUID] = []
        var days: [UUID: [Int]] = [:]
        for loan in history {
            if days[loan.bookId] == nil { order.append(loan.bookId) }
            days[loan.bookId, default: []].append(
                calendar.ordinality(of: .day, in: .year, for: loan.loanDate)!)
        }
        entries = order.map { Entry(bookID: $0, days: days[$0]!) }
    }
}
