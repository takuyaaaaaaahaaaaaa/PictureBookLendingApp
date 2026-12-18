import Foundation

/// 貸出時点の保護者枠の紐づきで集計し、現在の氏名や組で利用者を推測しない。
public struct AnnualRecap: Sendable {
    public struct Entry: Sendable {
        public let bookID: UUID
        public let days: [Int]
    }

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

    public init(childID: UUID, loans: [Loan], at date: Date = .now) {
        let calendar = Self.calendar
        let start = calendar.dateInterval(of: .year, for: date)!.start
        year = calendar.component(.year, from: date)
        let history = loans.filter { loan in
            guard start <= loan.loanDate, loan.loanDate <= date else { return false }
            switch loan.user.userType {
            case .child: return loan.user.id == childID
            case .guardian(let linkedChild): return linkedChild == childID
            }
        }.sorted { $0.loanDate < $1.loanDate }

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
