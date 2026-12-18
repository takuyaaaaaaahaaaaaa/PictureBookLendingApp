import Foundation
import PictureBookLendingDomain

extension AnnualRecap {
    static let preferenceKey = "annualRecapEnabled"

    /// 貸出確定時に、設定画面で最後に保存された値を読み取る。
    static func canDistribute(at date: Date = .now, defaults: UserDefaults = .standard) -> Bool {
        isAvailable(enabled: defaults.bool(forKey: preferenceKey), at: date)
    }
}
