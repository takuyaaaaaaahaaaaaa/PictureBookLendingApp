import PictureBookLendingDomain
import PictureBookLendingInfrastructure
import PictureBookLendingModel
import SwiftUI

/// 絵本貸出管理アプリのメインコンテンツビュー
///
/// タブベースのナビゲーション構造を提供し、以下の主要機能へのアクセスを提供します：
/// - 貸出 - 図書一覧から貸出操作を行う（既定タブ）
/// - 今年の絵本まとめ - 12月の配布期間中に園児を選んで受け取る（iOS）
/// - 返却 - 貸出中の利用者一覧から返却操作を行う
struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(BookModel.self) private var bookModel
    @Environment(UserModel.self) private var userModel
    @Environment(LoanModel.self) private var loanModel
    @Environment(ClassGroupModel.self) private var classGroupModel

    // 選択中のタブを管理（DEBUG/リリースとも貸出タブを初期表示）
    @State private var selectedTab = 0

    #if os(iOS)
        @AppStorage(AnnualRecap.preferenceKey) private var recapEnabled = false
        @State private var recapDate = Date.now
        private var showsRecap: Bool {
            AnnualRecap.isAvailable(enabled: recapEnabled, at: recapDate)
        }
    #endif

    var body: some View {
        TabView(selection: $selectedTab) {
            // 貸出タブ（左＝旧アプリで図書一覧が左だった並びに合わせる・オーナー決定。
            // タブ状態は自動リセットされないため既定タブの実害は小さく、並びを優先）
            Tab("貸出", systemImage: "book.circle", value: 0) {
                BorrowListContainerView()
            }
            Tab("返却", systemImage: "arrow.uturn.backward.circle", value: 1) {
                ReturnListContainerView()
            }
            #if os(iOS)
                if showsRecap {
                    Tab("今年の絵本まとめ", systemImage: "gift.fill", value: 3) {
                        RecapListContainerView()
                    }
                }
            #endif
            #if DEBUG
                Tab("カタログ", systemImage: "square.grid.2x2", value: 2) {
                    NavigationStack {
                        UICatalogContainerView()
                    }
                }
            #endif
        }
        #if os(iOS)
            .onChange(of: showsRecap) {
                if !showsRecap && selectedTab == 3 { selectedTab = 0 }
            }
            .task(id: recapDate) {
                let boundary = AnnualRecap.nextMonth(after: recapDate)
                try? await Task.sleep(for: .seconds(max(0, boundary.timeIntervalSinceNow)))
                if !Task.isCancelled { recapDate = .now }
            }
        #endif
        // 各Modelは配列をキャッシュするため、他画面での変更に自動では気づかない。
        // 画面ごとに個別のrefreshを当て続けると付け忘れによる古いデータ表示バグが起きやすいので、
        // タブルートで全Modelを一括リフレッシュする（500冊/200ユーザ規模では全refreshも一瞬）。
        .onAppear {
            refreshAllModels()
        }
        .onChange(of: selectedTab) {
            refreshAllModels()
        }
        .onChange(of: scenePhase) { _, newPhase in
            // フォアグラウンド復帰時に最新化する
            if newPhase == .active {
                refreshAllModels()
            }
        }
        .task(
            id: CoverPreparationSnapshot(
                books: bookModel.books, isComplete: bookModel.hasLoadedBooks)
        ) {
            await CoverRecognitionService.shared.prepare(
                books: bookModel.books, isComplete: bookModel.hasLoadedBooks)
        }
    }

    private func refreshAllModels() {
        #if os(iOS)
            recapDate = .now
        #endif
        bookModel.refreshBooks()
        userModel.refreshUsers()
        loanModel.refreshLoans()
        classGroupModel.refreshClassGroups()
    }
}

#Preview {
    // デモ用のモックモデル
    let mockFactory = MockRepositoryFactory()
    let bookModel = BookModel(
        repository: mockFactory.bookRepository,
        imageStorageRepository: mockFactory.imageStorageRepository)
    let userModel = UserModel(repository: mockFactory.userRepository)
    let loanModel = LoanModel(
        repository: mockFactory.loanRepository,
        bookRepository: mockFactory.bookRepository,
        userRepository: mockFactory.userRepository,
        loanSettingsRepository: mockFactory.loanSettingsRepository
    )
    let classGroupModel = ClassGroupModel(repository: mockFactory.classGroupRepository)

    ContentView()
        .environment(bookModel)
        .environment(userModel)
        .environment(loanModel)
        .environment(classGroupModel)
}

private struct CoverPreparationSnapshot: Hashable {
    let books: [Book]
    let isComplete: Bool
}
